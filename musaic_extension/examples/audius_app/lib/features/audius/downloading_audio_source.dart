import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';

/// 一次授权下载写入一份临时文件。各播放器读取游标可以独立等待尚未到达的区间。
class DownloadingAudioSource {
  DownloadingAudioSource._(this._file, this._server) {
    final random = math.Random.secure();
    final token = base64UrlEncode(
      List.generate(18, (_) => random.nextInt(256)),
    );
    uri = Uri.http('127.0.0.1:${_server.port}', '/audio/$token');
  }
  final HttpServer _server;
  late final Uri uri;

  final File _file;
  int _written = 0;
  int? _length;
  String? _type;
  bool _complete = false, _closed = false, _failed = false;
  Completer<void>? _changed;
  void Function()? _cancel;
  late final Future<void> done;
  Future<void>? _disposal;

  int get downloadedBytes => _written;
  int? get contentLength => _length;

  static Future<DownloadingAudioSource> open(
    File file,
    ExtensionNetwork network,
    String url,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    late final RandomAccessFile writer;
    try {
      writer = await file.open(mode: FileMode.write);
    } catch (_) {
      await server.close(force: true);
      rethrow;
    }
    final source = DownloadingAudioSource._(file, server);
    server.listen(source._serve);
    source.done = source._download(writer, network, url);
    source.done.ignore();
    return source;
  }

  Future<void> _download(
    RandomAccessFile writer,
    ExtensionNetwork network,
    String url,
  ) async {
    Future<void>? pendingWrite;
    try {
      final transfer = network.downloadAudio(
        url,
        onHeaders: (size, type) {
          _length = size;
          _type = type == 'application/octet-stream' ? 'audio/mpeg' : type;
          _wakeReaders();
        },
        onChunk: (chunk) {
          if (_closed) throw StateError('Audio closed');
          final write = writer.writeFrom(chunk).then<void>((_) {
            _written += chunk.length;
            _wakeReaders();
          });
          pendingWrite = write;
          return write;
        },
      );
      _cancel = transfer.cancel;
      await transfer.done;
      _complete = true;
    } catch (_) {
      _failed = true;
      rethrow;
    } finally {
      _cancel = null;
      _wakeReaders();
      try {
        await pendingWrite;
      } finally {
        await writer.close();
      }
    }
  }

  Future<void> _waitForData() => (_changed ??= Completer<void>()).future;
  void _wakeReaders() {
    final waiting = _changed;
    _changed = null;
    waiting?.complete();
  }

  void _checkOpen() {
    if (_closed || _failed) throw StateError('Audio source ended');
  }

  /// 播放器只能读取当前文件。断连或撤权直接结束该连接，避免提交不完整的区间响应。
  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    response.done.ignore();
    try {
      if (request.uri.path != uri.path || request.uri.hasQuery || _closed) {
        response.statusCode = HttpStatus.notFound;
      } else if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
      } else {
        await _serveAudio(request);
      }
      await response.close();
    } catch (_) {
      try {
        final socket = await response.detachSocket(writeHeaders: false);
        socket.destroy();
      } catch (_) {
        try {
          await response.close();
        } catch (_) {
          /* 播放器已经断开。 */
        }
      }
    }
  }

  static final _range = RegExp(r'^bytes=(\d{0,16})-(\d{0,16})$');
  Future<void> _serveAudio(HttpRequest request) async {
    final response = request.response;
    final range = request.headers.value(HttpHeaders.rangeHeader);
    while (_type == null ||
        (_length == null &&
            range != null &&
            range != 'bytes=0-' &&
            !_complete)) {
      _checkOpen();
      await _waitForData();
    }
    _checkOpen();
    final length = _length ?? (_complete ? _written : null);
    var from = 0;
    int? to = length;
    response.bufferOutput = false;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set(HttpHeaders.contentTypeHeader, _type!);
    if (length != null) {
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (range != null) {
        final match = _range.firstMatch(range);
        final start = int.tryParse(match?.group(1) ?? '');
        final last = int.tryParse(match?.group(2) ?? '');
        if (match == null ||
            start == null && (last == null || last == 0) ||
            start != null &&
                (start >= length || last != null && last < start)) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes */$length',
          );
          return;
        }
        from = start ?? math.max(0, length - last!);
        to = start != null && last != null
            ? math.min(last + 1, length)
            : length;
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $from-${to - 1}/$length',
        );
      }
    }
    if (to != null) response.contentLength = to - from;
    if (request.method == 'GET') {
      await for (final chunk in _read(from, to)) {
        response.add(chunk);
        await response.flush();
      }
      _checkOpen();
    }
  }

  Stream<List<int>> _read(int offset, int? end) async* {
    if (_closed || _failed) return;
    final reader = await _file.open();
    try {
      await reader.setPosition(offset);
      while (end == null || offset < end) {
        if (_closed || _failed) return;
        final available = math.min(_written, end ?? _written) - offset;
        if (available <= 0) {
          if (_complete) break;
          await _waitForData();
          continue;
        }
        final chunk = await reader.read(math.min(available, 64 * 1024));
        if (_closed || _failed) return;
        if (chunk.isEmpty) throw StateError('Truncated audio file');
        offset += chunk.length;
        yield chunk;
      }
    } finally {
      await reader.close();
    }
  }

  Future<void> close() => _disposal ??= _close();
  Future<void> _close() async {
    _closed = true;
    _cancel?.call();
    _wakeReaders();
    await _server.close(force: true);
    try {
      await done;
    } catch (_) {
      /* 本次传输可能已被取消。 */
    }
    await _file.delete();
  }
}
