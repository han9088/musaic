import 'dart:async';
import 'dart:typed_data';
import 'package:musaic_extension_api/configuration.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:test/test.dart';

void main() {
  const root = 'https://example.com';
  NetworkPermission rule(String path) =>
      NetworkPermission(origin: root, methods: [HttpMethod.get], paths: [path]);
  test(
    'revoking then granting again cannot revive an in-flight response',
    () async {
      final first = Completer<NetworkReply>();
      var calls = 0;
      final network = ExtensionNetwork(
        [rule('/music')],
        transport: (_, _, _) async =>
            ++calls == 1 ? await first.future : const NetworkReply(200, 'new'),
      );
      network.grant(0);
      final old = expectLater(
        network.request('GET', '$root/music'),
        throwsStateError,
      );
      network.revoke(0);
      network.grant(0);
      first.complete(const NetworkReply(200, 'old'));
      await old;
      expect((await network.request('GET', '$root/music')).body, 'new');
    },
  );
  test('revoking an unrelated rule leaves a pending request usable', () async {
    final reply = Completer<NetworkReply>();
    final network = ExtensionNetwork([
      rule('/a'),
      rule('/b'),
    ], transport: (_, _, _) => reply.future);
    network
      ..grant(0)
      ..grant(1);
    final pending = network.request('GET', '$root/b');
    network.revoke(0);
    reply.complete(const NetworkReply(200, 'b'));
    expect((await pending).body, 'b');
  });
  test('revocation settles blocked transport before it returns', () async {
    final lateReply = Completer<NetworkReply>();
    final network = ExtensionNetwork([
      rule('/a'),
    ], transport: (_, _, _) => lateReply.future);
    network.grant(0);
    final denied = expectLater(
      network.request('GET', '$root/a'),
      throwsStateError,
    );
    network.revoke(0);
    try {
      await denied.timeout(const Duration(milliseconds: 500));
    } finally {
      lateReply.completeError(StateError('closed transport'));
    }
  });
  test(
    'redirects reauthorize the actual method and destination per hop',
    () async {
      final seen = <String>[];
      final network = ExtensionNetwork(
        [
          NetworkPermission(
            origin: root,
            methods: [HttpMethod.post],
            paths: ['/start'],
          ),
          rule('/end'),
        ],
        transport: (m, u, _) async {
          seen.add('$m ${u.path}');
          return u.path == '/start'
              ? const NetworkReply(303, '', location: '/end')
              : const NetworkReply(200, 'ok');
        },
      );
      network
        ..grant(0)
        ..grant(1);
      expect((await network.request('POST', '$root/start')).status, 200);
      expect(seen, ['POST /start', 'GET /end']);
    },
  );
  test('redirect cycles stop at the bound', () async {
    var count = 0;
    final network = ExtensionNetwork(
      [rule('/a')],
      transport: (_, _, _) async {
        count++;
        return const NetworkReply(307, '', location: '/a');
      },
    )..grant(0);
    await expectLater(network.request('GET', '$root/a'), throwsStateError);
    expect(count, 5);
  });
  test(
    'switching tracks cancels one transfer and preserves grants for the next',
    () async {
      final stalled = Completer<NetworkReply>();
      final network = ExtensionNetwork(
        [rule('/audio/**')],
        transport: (_, uri, _) async {
          if (uri.path.endsWith('first')) return stalled.future;
          return NetworkReply(200, '', media: Uint8List.fromList([2]));
        },
      )..grant(0);
      final first = network.loadAudio('$root/audio/first');
      final rejected = expectLater(first.bytes, throwsStateError);
      first.cancel();
      final next = network.loadAudio('$root/audio/second');
      await rejected;
      expect(await next.bytes, [2]);
      stalled.complete(NetworkReply(200, '', media: Uint8List.fromList([1])));
      network.close();
    },
  );
  test(
    'revoking in the audio headers callback prevents delivery of bytes',
    () async {
      final network = ExtensionNetwork(
        [rule('/song')],
        transport: (_, _, _) async =>
            NetworkReply(200, '', media: Uint8List.fromList([1, 2, 3])),
      )..grant(0);
      var writes = 0;
      final audio = network.downloadAudio(
        '$root/song',
        onHeaders: (length, type) {
          expect(length, 3);
          network.revoke(0);
        },
        onChunk: (_) async {
          writes++;
        },
      );
      await expectLater(audio.done, throwsStateError);
      expect(writes, 0);
    },
  );
  test(
    'audio download awaits the consumer and propagates a failed write',
    () async {
      final network = ExtensionNetwork(
        [rule('/song')],
        transport: (_, _, _) async =>
            NetworkReply(200, '', media: Uint8List.fromList([1])),
      )..grant(0);
      final started = Completer<void>(), written = Completer<void>();
      final audio = network.downloadAudio(
        '$root/song',
        onHeaders: (_, _) {},
        onChunk: (data) {
          started.complete();
          return written.future;
        },
      );
      var delivered = false;
      final done = expectLater(
        audio.done.then((_) => delivered = true),
        throwsStateError,
      );
      await started.future;
      await Future<void>.delayed(Duration.zero);
      expect(delivered, isFalse);
      written.completeError(StateError('disk unavailable'));
      await done;
    },
  );
}
