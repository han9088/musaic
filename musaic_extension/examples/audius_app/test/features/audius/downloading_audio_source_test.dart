import 'dart:async';
import 'dart:io';

import 'package:audius_example/features/audius/downloading_audio_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';

class ControlledNetwork extends Fake implements ExtensionNetwork {
  final end = Completer<void>();
  late void Function(int?, String) headers;
  late Future<void> Function(List<int>) write;
  @override
  ({Future<void> done, void Function() cancel}) downloadAudio(
    String url, {
    required void Function(int?, String) onHeaders,
    required Future<void> Function(List<int>) onChunk,
  }) {
    headers = onHeaders;
    write = onChunk;
    return (
      done: end.future,
      cancel: () {
        if (!end.isCompleted) end.completeError(StateError('revoked'));
      },
    );
  }
}

void main() {
  late Directory dir;
  late File file;
  late ControlledNetwork network;
  late DownloadingAudioSource source;
  late HttpClient client;
  Future<HttpClientResponse> read({
    String? range,
    Uri? uri,
    String method = 'GET',
  }) async {
    final request = await client.openUrl(method, uri ?? source.uri);
    if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
    return request.close();
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('audio-segments-');
    file = File.fromUri(dir.uri.resolve('track.mp3'));
    client = HttpClient()..findProxy = (_) => 'DIRECT';
    network = ControlledNetwork();
    source = await DownloadingAudioSource.open(
      file,
      network,
      'https://audio.example/track',
    );
  });
  tearDown(() async {
    client.close(force: true);
    await source.close();
    expect(await file.exists(), isFalse);
    await dir.delete(recursive: true);
  });
  test(
    'stopping an active decoder read interrupts a partial HTTP body',
    () async {
      network.headers(8, 'audio/mpeg');
      await network.write([1]);
      final decoder = StreamIterator(await read(range: 'bytes=0-7'));
      expect(await decoder.moveNext(), isTrue);
      expect(decoder.current, [1]);
      final ended = expectLater(
        decoder.moveNext(),
        throwsA(isA<IOException>()),
      );
      await source.close();
      await ended.timeout(const Duration(seconds: 2));
      await decoder.cancel();
    },
  );
  test('the decoder can consume the prefix before the rest arrives, then seek independently', () async {
    network.headers(8, 'audio/mpeg');
    final prefix = read(range: 'bytes=0-3')
        .then((r) => r.expand((chunk) => chunk).toList());
    final tail = read(range: 'bytes=5-20')
        .then((r) => r.expand((chunk) => chunk).toList());
    await network.write([0, 1, 2, 3]);
    expect(await prefix.timeout(const Duration(seconds: 1)), [0, 1, 2, 3]);
    expect(network.end.isCompleted, false);
    expect(source.downloadedBytes, 4);
    await network.write([4, 5, 6, 7]);
    expect(await tail, [5, 6, 7]);
    network.end.complete();
    await source.done;
    final replay = await read(range: 'bytes=2-5');
    expect(replay.contentLength, 4);
    expect(replay.headers.value(HttpHeaders.contentRangeHeader), 'bytes 2-5/8');
    expect(await replay.expand((c) => c).toList(), [2, 3, 4, 5]);
    expect((await read(range: 'bytes=8-9')).statusCode, 416);
    expect(await (await read(range: 'bytes=-2')).expand((c) => c).toList(), [
      6,
      7,
    ]);
  });
  test(
    'closing aborts blocked reads and makes cached ranges inaccessible',
    () async {
      network.headers(8, 'audio/mpeg');
      await network.write([1]);
      final pending = read(range: 'bytes=4-5').then((r) => r.drain<void>());
      final fails = expectLater(pending, throwsA(isA<IOException>()));
      await Future.wait([source.close(), source.close(), fails]);
      await expectLater(read(range: 'bytes=0-0'), throwsA(isA<IOException>()));
    },
  );
  test('chunked responses stream sequentially and resolve range lengths on completion', () async {
    network.headers(null, 'audio/mpeg');
    final first = read().then((r) {
      expect(r.contentLength, -1);
      return r.first;
    });
    final range = read(range: 'bytes=2-3');
    await network.write([4, 5]);
    expect(await first.timeout(const Duration(seconds: 2)), [4, 5]);
    await network.write([6, 7]);
    network.end.complete();
    final r = await range;
    expect(r.contentLength, 2);
    expect(await r.expand((c) => c).toList(), [6, 7]);
  });
  test('failed transfers wake readers before headers arrive', () async {
    final rejected = expectLater(read(), throwsA(isA<IOException>()));
    network.end.completeError(StateError('transfer interrupted'));
    await rejected.timeout(const Duration(seconds: 2));
    await expectLater(source.done, throwsStateError);
  });
  test(
    'local decoder endpoint only serves its own track and read methods',
    () async {
      expect(source.uri.host, '127.0.0.1');
      expect(
        (await read(uri: source.uri.replace(path: '/missing'))).statusCode,
        404,
      );
      expect((await read(method: 'POST')).statusCode, 405);
    },
  );
}
