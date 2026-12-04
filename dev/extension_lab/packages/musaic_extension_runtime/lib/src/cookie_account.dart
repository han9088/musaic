import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:musaic_extension_api/configuration.dart';
import 'account.dart';
import 'network.dart';

/// Trusted UI opens a fresh, private WebView. Only the signed service cookies
/// matching the API host can be returned. This interface is absent from the SDK.
typedef CookieLogin =
    Future<List<String>?> Function(String sourceId, CookieAccountConfig config);

class _Jar {
  Future<void> pending = Future.value();
  List<Cookie> cookies = [];
  int revision = 0;
  int handles = 0;
  Future<void>? restore;
  String? persisted;
  String? userId;
  Future<void> change(Future<void> Function() action) {
    final next = pending.then((_) => action());
    pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }
}

class CookieExtensionAccount implements ExtensionAccount {
  CookieExtensionAccount._(
    this.sourceId,
    this.config,
    this._store,
    this._login,
  );
  @override
  final String sourceId;
  @override
  final CookieAccountConfig config;
  final ExtensionSessionStore _store;
  final CookieLogin? _login;
  static final _stores = Expando<Map<String, _Jar>>();
  late final _key = _sessionKey();
  String _sessionKey() {
    final scope = [
      config.apiOrigin,
      config.loginOrigin,
      config.loginPath,
      config.sessionPath,
      ...config.cookieNames,
    ];
    final digest = sha256.convert(utf8.encode(jsonEncode(scope)));
    return 'extension.cookie.$sourceId.$digest';
  }

  late final _registry = _stores[_store] ??= {};
  late final _jar = _registry.putIfAbsent(_key, _Jar.new);
  late final _origin = Uri.parse(config.apiOrigin);
  bool _closed = false;

  static Future<CookieExtensionAccount> open(
    String id,
    CookieAccountConfig config,
    ExtensionSessionStore store,
    CookieLogin? login,
  ) async {
    final account = CookieExtensionAccount._(id, config, store, login);
    account._jar.handles++;
    try {
      await (account._jar.restore ??= account._restore());
      return account;
    } catch (_) {
      account.close();
      rethrow;
    }
  }

  Future<void> _restore() async {
    final raw = await _store.read(_key);
    if (raw == null) return;
    _jar.persisted = raw;
    final data = jsonDecode(raw);
    // Older sessions stored the cookie list directly.
    final entries = List<String>.from(
      (data is Map ? data['cookies'] : data) as List,
    );
    await _save(
      _merge([], entries, '/'),
      userId: data is Map ? data['userId'] as String? : null,
    );
  }

  bool _alive(Cookie c) =>
      c.expires == null || c.expires!.isAfter(DateTime.now());
  @override
  bool get signedIn =>
      !_closed && _jar.cookies.any((c) => _matches(c, config.sessionPath));
  @override
  String get storageKey => _key;
  @override
  int get revision => _jar.revision;
  @override
  String? get userId => signedIn ? _jar.userId : null;
  @override
  Future<void> bindUser(String id, int revision) => _jar.change(() async {
    _check(revision);
    if (!signedIn || id.isEmpty) throw StateError('Account unavailable');
    await _save(_jar.cookies, userId: id);
  });

  void _check(int revision) {
    if (_closed || revision != _jar.revision)
      throw StateError('Cookie session changed');
  }

  List<Cookie> _merge(
    List<Cookie> existing,
    List<String> updates,
    String path,
  ) {
    final result = existing.where(_alive).toList();
    for (final line in updates) {
      if (line.length > 4096 || line.contains('\r') || line.contains('\n'))
        continue;
      final equal = line.indexOf('=');
      if (equal <= 0 ||
          !config.cookieNames.contains(line.substring(0, equal).trim()))
        continue;
      final Cookie c;
      try {
        c = Cookie.fromSetCookieValue(line);
      } on FormatException {
        continue;
      } on HttpException {
        continue;
      } on ArgumentError {
        continue;
      }

      final domain = (c.domain ?? _origin.host).toLowerCase().replaceFirst(
        RegExp(r'^\.'),
        '',
      );
      if (domain != _origin.host && !_origin.host.endsWith('.$domain'))
        continue;
      // The account may send to exactly one HTTPS origin. Even a Domain cookie
      // is narrowed to that host; its original path and expiry still apply.
      c.domain = domain;
      if (c.path == null || !c.path!.startsWith('/')) {
        final i = path.lastIndexOf('/');
        c.path = i <= 0 ? '/' : path.substring(0, i);
      }
      if (c.maxAge != null) {
        final age = c.maxAge!;
        c.expires = DateTime.now().toUtc().add(
          Duration(seconds: age.clamp(-1, 34560000)),
        );
        c.maxAge = null;
      }
      result.removeWhere(
        (e) => e.name == c.name && e.domain == domain && e.path == c.path,
      );
      if (_alive(c)) result.add(c);
      if (result.length > 64) throw StateError('Too many service cookies');
    }
    return result;
  }

  bool _matches(Cookie cookie, String targetPath) {
    final path = cookie.path ?? '/';
    return _alive(cookie) &&
        (targetPath == path ||
            targetPath.startsWith(path.endsWith('/') ? path : '$path/'));
  }

  String _header(List<Cookie> cookies, Uri target) {
    final match = cookies.where((c) => _matches(c, target.path)).toList()
      ..sort((a, b) => (b.path?.length ?? 0).compareTo(a.path?.length ?? 0));
    return match.map((c) => '${c.name}=${c.value}').join('; ');
  }

  Future<void> _save(List<Cookie> next, {String? userId}) async {
    final persistent = next
        .where((c) => c.expires != null && _alive(c))
        .map((c) => c.toString())
        .toList();
    final encoded = persistent.isEmpty
        ? null
        : jsonEncode({
            'cookies': persistent,
            if (next.any(
              (c) => c.expires != null && _matches(c, config.sessionPath),
            ))
              'userId': ?userId,
          });
    if (_jar.persisted != encoded) {
      await _store.write(_key, encoded);
      _jar.persisted = encoded;
    }
    _jar.cookies = next;
    _jar.userId = signedIn ? userId : null;
  }

  @override
  Future<void> signIn({ExtensionNetwork? network}) async {
    final login = _login;
    if (login == null || network == null)
      throw StateError('Isolated browser unavailable');
    _check(_jar.revision);
    final target = config.apiOrigin + config.sessionPath;
    network.requireGrant('GET', target);
    final generation = ++_jar.revision;
    final cookies = await login(sourceId, config);
    _check(generation);
    if (cookies == null) return;
    final candidate = _merge([], cookies, config.sessionPath);
    final header = _header(candidate, Uri.parse(target));
    if (header.isEmpty) throw StateError('Website did not establish a session');
    final result = await network.accountRequest(
      'GET',
      target,
      origin: config.apiOrigin,
      headers: {'Cookie': header},
      recheck: () => _check(generation),
    );
    if (result.status < 200 || result.status >= 300)
      throw StateError('Website rejected the session');
    await _jar.change(() async {
      _check(generation);
      final confirmed = _merge(
        candidate,
        result.setCookies,
        config.sessionPath,
      );
      if (_header(confirmed, Uri.parse(target)).isEmpty)
        throw StateError('Website expired the session');
      await _save(confirmed);
    });
  }

  @override
  Future<void> signInWithToken(String token) async =>
      throw UnsupportedError('Website login required');
  @override
  Future<NetworkReply> request(
    ExtensionNetwork network,
    String method,
    String target,
  ) async {
    final revision = _jar.revision;
    // A logout or rotation may be waiting on the system keychain.
    await _jar.pending;
    _check(revision);
    final uri = Uri.parse(target);
    if (uri.origin != config.apiOrigin || !signedIn)
      throw StateError('Cookie session unavailable');
    network.requireGrant(method, target);
    final sent = _header(_jar.cookies, uri);
    if (sent.isEmpty) throw StateError('No session for this path');
    final reply = await network.accountRequest(
      method,
      target,
      origin: config.apiOrigin,
      headers: {'Cookie': sent},
      recheck: () => _check(revision),
    );
    if (reply.status == 401 || reply.setCookies.isNotEmpty) {
      await _jar.change(() async {
        _check(revision);
        if (sent != _header(_jar.cookies, uri)) return;
        if (reply.status == 401) {
          await _save([]);
          _jar.revision++;
        } else {
          await _save(
            _merge(_jar.cookies, reply.setCookies, uri.path),
            userId: _jar.userId,
          );
        }
      });
    }
    if (reply.status != 401) _check(revision);
    network.requireGrant(method, target);
    return NetworkReply(reply.status, reply.body);
  }

  @override
  Future<void> signOut() {
    _check(_jar.revision);
    final revision = ++_jar.revision;
    final previous = _jar.cookies;
    _jar.cookies = [];
    return _jar.change(() async {
      try {
        await _save([]);
      } catch (_) {
        if (revision == _jar.revision) _jar.cookies = previous;
        rethrow;
      }
    });
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _jar.handles--;
    _jar.pending.then((_) {
      if (_jar.handles == 0 &&
          !_jar.cookies.any((c) => _alive(c) && c.expires == null) &&
          identical(_registry[_key], _jar)) {
        _registry.remove(_key);
      }
    });
  }
}
