import 'dart:typed_data';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:musaic_extension_api/configuration.dart';
import 'package:musaic_extension_api/playlist.dart';

final _domain = RegExp(
  r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,62}$',
);
final _path = RegExp(r'^/(?:[a-zA-Z0-9._~-]+(?:/[a-zA-Z0-9._~-]+)*/?)?$');
bool _safePath(String s) =>
    _path.hasMatch(s) && !s.split('/').any((v) => v == '.' || v == '..');
void validatePermission(NetworkPermission rule) {
  final uri = Uri.parse(rule.origin);
  if (uri.scheme != 'https' ||
      !_domain.hasMatch(uri.host) ||
      uri.host.endsWith('.localhost') ||
      uri.host.endsWith('.local') ||
      rule.origin != 'https://${uri.host}' ||
      rule.methods.isEmpty ||
      rule.paths.isEmpty) {
    throw const FormatException(
      'Expected an exact HTTPS DNS origin and nonempty methods/paths',
    );
  }
  for (final pattern in rule.paths) {
    final prefix = pattern.endsWith('/**')
        ? pattern.substring(0, pattern.length - 2)
        : pattern;
    if (!_safePath(prefix)) throw const FormatException('Invalid path pattern');
  }
}

class NetworkReply {
  const NetworkReply(
    this.status,
    this.body, {
    this.location,
    this.media,
    this.setCookies = const [],
  });
  final List<String> setCookies; // Visible only inside the trusted host.
  final Uint8List? media;
  final int status;
  final String body;
  final String? location;
}

typedef NetworkTransport =
    Future<NetworkReply> Function(
      String method,
      Uri uri,
      void Function() recheck,
    );

/// Host-only transport. Credentials and request bodies never cross into the guest.
typedef AccountTransport =
    Future<NetworkReply> Function(
      String method,
      Uri uri,
      Map<String, String> headers,
      String? body,
      void Function() recheck,
    );

class _PrivateRequest {
  const _PrivateRequest(this.origin, this.headers, this.body, this.recheck);
  final String origin;
  final Map<String, String> headers;
  final String? body;
  final void Function() recheck;
}

/// 授权只属于本次安装读出的声明；每次跳转与建连都重新检查。
class ExtensionNetwork {
  ExtensionNetwork(
    this.rules, {
    NetworkTransport? transport,
    this.accountTransport,
  }) : _transport = transport;
  final List<NetworkPermission> rules;
  final NetworkTransport? _transport;
  final AccountTransport? accountTransport;
  final _grants = <int>{};
  final _active = <_NetworkRequest>{};
  bool _closed = false;
  bool isGranted(int index) => !_closed && _grants.contains(index);
  void grant(int index) {
    RangeError.checkValidIndex(index, rules);
    if (_closed) throw StateError('Unloaded');
    _grants.add(index);
  }

  void revoke(int index) {
    if (!_grants.remove(index)) return;
    // 关闭原生连接可能同步完成请求，并从 _active 移除它。
    for (final request
        in _active
            .where((r) => r.usedRules.contains(index))
            .toList(growable: false)) {
      request.cancel();
    }
  }

  void close() {
    _closed = true;
    _grants.clear();
    for (final request in _active.toList(growable: false)) {
      request.cancel();
    }
  }

  int _check(String method, String target) {
    final match = RegExp(
      r'^https://([^/?#]+)(/[^?#]*)?(?:\?[^#]*)?$',
    ).firstMatch(target);
    if (_closed ||
        match == null ||
        !_domain.hasMatch(match[1]!) ||
        !_safePath(match[2] ?? '/'))
      throw StateError('Network denied');
    final path = match[2] ?? '/';
    for (final i in _grants) {
      final p = rules[i];
      if ('https://${match[1]}' == p.origin &&
          p.methods.any((m) => m.name.toUpperCase() == method) &&
          p.paths.any(
            (s) => s.endsWith('/**')
                ? path.startsWith(s.substring(0, s.length - 2))
                : path == s,
          ))
        return i;
    }
    throw StateError('Network denied');
  }

  bool permits(String method, String target) {
    try {
      _check(method, target);
      return true;
    } on StateError {
      return false;
    }
  }

  void requireGrant(String method, String target) {
    _check(method, target);
  }

  Future<NetworkReply> request(String method, String target) =>
      _request(method, target, null);

  Future<NetworkReply> accountRequest(
    String method,
    String target, {
    required String origin,
    required Map<String, String> headers,
    String? body,
    required void Function() recheck,
  }) => _request(
    method,
    target,
    null,
    null,
    _PrivateRequest(origin, headers, body, recheck),
  );

  /// 宿主按到达顺序接收通过校验的音频块。等待写入完成再继续读取。
  ({Future<void> done, void Function() cancel}) downloadAudio(
    String url, {
    required void Function(int? contentLength, String mimeType) onHeaders,
    required Future<void> Function(List<int>) onChunk,
  }) {
    final flight = _NetworkRequest();
    final sink = _MediaSink(onHeaders, onChunk);
    final done = _request('GET', url, sink, flight).then<void>((reply) {
      if (reply.status != 200 || sink.received == 0)
        throw StateError('Audio unavailable (HTTP ${reply.status})');
    });
    return (done: done, cancel: flight.cancel);
  }

  ({Future<Uint8List> bytes, void Function() cancel}) loadAudio(String url) {
    final bytes = BytesBuilder(copy: false);
    final transfer = downloadAudio(
      url,
      onHeaders: (_, _) {},
      onChunk: (chunk) async {
        bytes.add(chunk);
      },
    );
    return (
      bytes: transfer.done.then((_) => bytes.takeBytes()),
      cancel: transfer.cancel,
    );
  }

  Future<Uint8List> loadArtwork(String url) async {
    final bytes = BytesBuilder(copy: false);
    final sink = _MediaSink(
      (_, _) {},
      (chunk) async => bytes.add(chunk),
      artwork: true,
    );
    final reply = await _request('GET', url, sink);
    if (reply.status != 200 || sink.received == 0) {
      throw StateError('Artwork unavailable (HTTP ${reply.status})');
    }
    return bytes.takeBytes();
  }

  Future<NetworkReply> _request(
    String method,
    String target,
    _MediaSink? media, [
    _NetworkRequest? request,
    _PrivateRequest? private,
  ]) async {
    final flight = request ?? _NetworkRequest();
    _active.add(flight);
    try {
      return await Future.any([
        flight.cancelled.future,
        _follow(method, target, flight, media, private),
      ]);
    } finally {
      _active.remove(flight);
      flight.closeSocket();
    }
  }

  Future<NetworkReply> _follow(
    String method,
    String target,
    _NetworkRequest flight,
    _MediaSink? media,
    _PrivateRequest? private,
  ) async {
    for (var hop = 0; hop <= 4; hop++) {
      final current = target;
      flight.ensureActive();
      flight.usedRules.add(_check(method, current));
      final uri = Uri.parse(current);
      void recheck() {
        private?.recheck();
        if (private != null && uri.origin != private.origin)
          throw StateError('Credential origin mismatch');
        flight.ensureActive();
        _check(method, current);
      }

      recheck();
      final send = _transport;
      final privilegedSend = accountTransport;
      final response = private != null && privilegedSend != null
          ? await privilegedSend(
              method,
              uri,
              private.headers,
              private.body,
              recheck,
            )
          : private == null && send != null
          ? await send(method, uri, recheck)
          : await _send(method, uri, recheck, flight, media, private);
      recheck();
      if (![301, 302, 303, 307, 308].contains(response.status)) {
        if (send != null &&
            media != null &&
            response.status == 200 &&
            response.media != null) {
          final data = response.media!;
          media.start(data.length, media.artwork ? 'image/png' : 'audio/mpeg');
          recheck();
          await media.add(data);
          recheck();
        }
        return response;
      }
      if (private != null)
        throw StateError('Account redirects are not supported');
      final location = response.location;
      if (location == null ||
          location.contains('\\') ||
          location.split('?').first.contains('%') ||
          location.contains('#') ||
          location
              .split('?')
              .first
              .split('/')
              .any((s) => s == '.' || s == '..')) {
        throw StateError('Invalid redirect');
      }
      target = uri.resolve(location).toString();
      if (response.status == 303 && method != 'HEAD') method = 'GET';
    }
    throw StateError('Redirect limit');
  }

  Future<NetworkReply> _send(
    String method,
    Uri uri,
    void Function() recheck,
    _NetworkRequest flight,
    _MediaSink? media,
    _PrivateRequest? private,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..autoUncompress = false
      ..findProxy = (_) => 'DIRECT';
    flight.client = client;
    void stillActive() {
      if (flight.client != client) throw StateError('Request ended');
      recheck();
    }

    client.connectionFactory = (url, proxyHost, proxyPort) async {
      final ips = await InternetAddress.lookup(
        url.host,
        type: InternetAddressType.IPv4,
      );
      if (ips.isEmpty || !ips.every(isPublicIpv4))
        throw StateError('Address denied');
      stillActive();
      final tcp = await Socket.startConnect(ips.first, url.port);
      Socket? connected;
      var cancelled = false;
      final secure = tcp.socket.then((socket) async {
        connected = socket;
        try {
          stillActive();
          if (cancelled) throw StateError('Connection cancelled');
          final tls = await SecureSocket.secure(socket, host: url.host);
          connected = tls;
          stillActive();
          if (cancelled) throw StateError('Connection cancelled');
          return tls;
        } catch (_) {
          connected?.destroy();
          rethrow;
        }
      });
      return ConnectionTask.fromSocket(secure, () {
        cancelled = true;
        tcp.cancel();
        connected?.destroy();
      });
    };
    try {
      return await (() async {
        final req = await client.openUrl(method, uri);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        stillActive();
        if (private != null) {
          private.headers.forEach(
            (name, value) => req.headers.set(name, value),
          );
          if (private.body != null) {
            final bytes = utf8.encode(private.body!);
            req.contentLength = bytes.length;
            req.add(bytes);
          }
        }
        final res = await req.close();
        if ([301, 302, 303, 307, 308].contains(res.statusCode)) {
          return NetworkReply(
            res.statusCode,
            '',
            location: res.headers.value('location'),
          );
        }
        if (media != null) {
          if (res.statusCode != 200) return NetworkReply(res.statusCode, '');
          final type = res.headers.contentType?.mimeType;
          if (type == null ||
              !(type == 'application/octet-stream' ||
                  (media.artwork
                      ? type.startsWith('image/')
                      : type.startsWith('audio/')))) {
            throw StateError('Unsupported media content type');
          }
          final length = res.contentLength;
          media.start(length < 0 ? null : length, type);
          await for (final chunk in res) {
            if (flight.client != client) throw StateError('Request ended');
            flight.ensureActive();
            await media.add(chunk);
          }
          if (length >= 0 && media.received != length)
            throw StateError('Truncated media');
          return NetworkReply(res.statusCode, '');
        }
        const limit = 256 * 1024;
        if (res.contentLength > limit) throw StateError('Response too large');
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in res) {
          if (bytes.length + chunk.length > limit)
            throw StateError('Response too large');
          bytes.add(chunk);
        }
        return NetworkReply(
          res.statusCode,
          utf8.decode(bytes.takeBytes(), allowMalformed: true),
          setCookies: private == null
              ? const []
              : res.headers[HttpHeaders.setCookieHeader] ?? const [],
        );
      })().timeout(Duration(seconds: media == null ? 10 : 60));
    } finally {
      flight.client = null;
      client.close(force: true);
    }
  }
}

class _MediaSink {
  _MediaSink(this.onHeaders, this.onChunk, {this.artwork = false});
  final bool artwork;
  final void Function(int?, String) onHeaders;
  final Future<void> Function(List<int>) onChunk;
  int get limit => artwork ? PlaylistItem.maxArtworkBytes : 32 * 1024 * 1024;
  int received = 0;
  void start(int? length, String type) {
    if (length != null && length > limit)
      throw StateError('Response too large');
    onHeaders(length, type);
  }

  Future<void> add(List<int> bytes) {
    received += bytes.length;
    if (received > limit) throw StateError('Response too large');
    return onChunk(bytes);
  }
}

class _NetworkRequest {
  final usedRules = <int>{};
  final cancelled = Completer<NetworkReply>();
  HttpClient? client;
  void ensureActive() {
    if (cancelled.isCompleted) throw StateError('Network permission revoked');
  }

  void closeSocket() {
    client?.close(force: true);
    client = null;
  }

  void cancel() {
    if (cancelled.isCompleted) return;
    cancelled.completeError(StateError('Network permission revoked'));
    closeSocket();
  }
}

bool isPublicIpv4(InternetAddress ip) {
  if (ip.type != InternetAddressType.IPv4) return false;
  return switch (ip.rawAddress) {
    [0 || 10 || 127 || >= 224, _, _, _] => false,
    [100, >= 64 && <= 127, _, _] => false,
    [169, 254, _, _] ||
    [172, >= 16 && <= 31, _, _] ||
    [192, 168, _, _] => false,
    [198, 18 || 19, _, _] => false,
    [192, 0, 0 || 2, _] ||
    [192, 31, 196, _] ||
    [192, 52, 193, _] ||
    [192, 88, 99, _] ||
    [192, 175, 48, _] ||
    [198, 51, 100, _] ||
    [203, 0, 113, _] => false,
    _ => true,
  };
}
