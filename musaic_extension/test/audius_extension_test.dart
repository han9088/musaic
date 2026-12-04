import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/compiler.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';
import 'package:test/test.dart';
import '../bin/lab_compiler.dart';

void main() {
  final track = {
    'id': 'A1',
    'title': '曲目',
    'is_streamable': true,
    'duration': 72,
    'user': {'id': 'U2', 'name': '演奏者'},
  };
  late ExtensionArtifact artifact;
  late ExtensionRuntime runtime;
  late ExtensionInstance instance;
  late ExtensionHost host;
  late List<Uri> calls;
  late NetworkReply Function(Uri) reply;
  final ref = ResourceId('audius', MusicResourceKind.track, 'A1');
  NetworkReply data(Object? value) =>
      NetworkReply(200, jsonEncode({'data': value}));
  setUpAll(() async {
    final src = await labSources(Directory('examples/audius_extension'));
    final key = await Ed25519().newKeyPair();
    final bytes = await signExtension(
      src.config,
      xvcDescriptor,
      compileXvc(src.packages),
      key,
      iconBytes: src.iconBytes,
    );
    artifact = await ExtensionArtifact.verify(
      bytes,
      await key.extractPublicKey(),
    );
  });
  setUp(() async {
    calls = [];
    reply = (uri) => throw StateError('Unexpected request: ${uri.path}');
    host = ExtensionHost(
      artifact,
      logger: (_, _) {},
      transport: (method, uri, _) async {
        expect(method, 'GET');
        calls.add(uri);
        return reply(uri);
      },
    );
    runtime = FlutterEvalRuntime();
    await runtime.initialize();
    instance = await runtime.load(artifact, host);
  });
  tearDown(() => runtime.dispose());
  test(
    'anonymous public trending requires an explicit grant and returns typed track details',
    () async {
      reply = (_) => data([track]);
      await expectLater(
        instance.searchMusicPage(SearchPageRequest('')),
        throwsA(isA<ExtensionRuntimeException>()),
      );
      expect(calls, isEmpty);
      host.network.grant(0);
      final result = await instance.searchMusicPage(SearchPageRequest('  '));
      expect(calls.single.path, '/v1/tracks/trending');
      expect(calls.single.queryParameters['time'], 'week');
      final item = result.tracks.items.single;
      expect(item.title, '曲目');
      expect(item.ref.id, 'A1');
      expect(item.extra, {
        'artist': '演奏者',
        'durationSeconds': 72,
        'playable': true,
      });
      expect(result.tracks.nextCursor, isNull);
    },
  );
  test(
    'cursor is scoped to a normalized Unicode query and an empty final page ends pagination',
    () async {
      host.network.grant(0);
      reply = (uri) =>
          data(uri.queryParameters['offset'] == '0' ? [track] : []);
      final first = await instance.searchMusicPage(
        SearchPageRequest(' 夜 & 海 ', limit: 1),
      );
      final cursor = first.tracks.nextCursor!;
      expect(calls.single.queryParameters['query'], '夜 & 海');
      await expectLater(
        instance.searchMusicPage(
          SearchPageRequest('other', limit: 1, cursor: cursor),
        ),
        throwsA(isA<ExtensionRuntimeException>()),
      );
      expect(calls.length, 1);
      final last = await instance.searchMusicPage(
        SearchPageRequest('夜 & 海', limit: 1, cursor: cursor),
      );
      expect(calls.last.queryParameters['offset'], '1');
      expect(last.tracks.items, isEmpty);
      expect(last.tracks.nextCursor, isNull);
    },
  );
  test(
    'unavailable and gated tracks are visible but never resolved to media',
    () async {
      host.network.grant(0);
      for (final blocked in [
        {'is_stream_gated': true},
        {
          'access': {'stream': false},
        },
        {'is_available': false},
        {'is_streamable': false},
      ]) {
        final row = {...track, ...blocked};
        reply = (u) => data(u.path.endsWith('/search') ? [row] : row);
        final page = await instance.searchMusicPage(SearchPageRequest('x'));
        expect(page.tracks.items.single.extra['playable'], false);
        await expectLater(
          instance.resolveTrack(ref),
          throwsA(isA<ExtensionRuntimeException>()),
        );
      }
      expect(calls.any((u) => u.path.endsWith('/stream')), false);
    },
  );
  test(
    'playback checks the resource identity before resolving a public stream',
    () async {
      host.network.grant(0);
      await expectLater(
        instance.resolveTrack(
          ResourceId('elsewhere', MusicResourceKind.track, 'A1'),
        ),
        throwsFormatException,
      );
      expect(calls, isEmpty);
      reply = (u) => data(
        u.path.endsWith('/stream')
            ? 'https://creatornode.audius.co/tracks/cidstream/media'
            : track,
      );
      final stream = await instance.resolveTrack(ref);
      expect(calls.map((u) => u.path), [
        '/v1/tracks/A1',
        '/v1/tracks/A1/stream',
      ]);
      expect(calls.last.queryParameters['no_redirect'], 'true');
      await expectLater(
        host.network.loadAudio(stream.url).bytes,
        throwsStateError,
      );
      expect(calls.length, 2);
      host.network.grant(1);
      reply = (_) => NetworkReply(200, '', media: Uint8List.fromList([31, 28]));
      expect(await host.network.loadAudio(stream.url).bytes, [31, 28]);
    },
  );
  test(
    'checked redirects preserve signed query values and reject unapproved destinations',
    () async {
      host.network
        ..grant(1)
        ..grant(2);
      final cdn = artifact.config.permissions[2].origin;
      final address = 'https://creatornode.audius.co/tracks/cidstream/media';
      reply = (u) => u.host == 'creatornode.audius.co'
          ? NetworkReply(307, '', location: '$cdn/track?key=x%2Fy%3D')
          : NetworkReply(200, '', media: Uint8List.fromList([12]));
      expect(await host.network.loadAudio(address).bytes, [12]);
      expect(calls.last.queryParameters['key'], 'x/y=');
      reply = (_) =>
          NetworkReply(302, '', location: 'https://elsewhere.example/track');
      await expectLater(
        host.network.loadAudio(address).bytes,
        throwsStateError,
      );
      expect(calls.length, 3);
    },
  );
  test(
    'HTTP and malformed API responses fail the call and a later healthy request recovers',
    () async {
      host.network.grant(0);
      for (final invalid in [
        const NetworkReply(429, ''),
        const NetworkReply(404, ''),
        const NetworkReply(200, 'not json'),
        data(17),
      ]) {
        reply = (_) => invalid;
        await expectLater(
          instance.searchMusicPage(SearchPageRequest('x')),
          throwsA(isA<ExtensionRuntimeException>()),
        );
      }
      reply = (_) => data([
        track,
        {'id': '', 'title': 'incomplete'},
      ]);
      expect(
        (await instance.searchMusicPage(
          SearchPageRequest('x'),
        )).tracks.items.length,
        1,
      );
    },
  );
  test(
    'playback response validates version, ID, source, scheme and expiry',
    () {
      final ok = PlayableResource(ref, 'https://example.com/track').toWire();
      expect(PlayableResource.fromWire(ref, ok).ref.id, 'A1');
      for (final edit in [
        {'version': 2},
        {'url': 'http://example.com/t'},
        {'url': 'https://name@example.com/t'},
        {
          'ref': {...ref.toWire(), 'id': 'A2'},
        },
        {'expiresAt': 'invalid'},
      ]) {
        expect(
          () => PlayableResource.fromWire(ref, {...ok, ...edit}),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'disposing a runtime during an instance handshake can be retried',
    () async {
      await runtime.dispose();
      await runtime.initialize();
      final loading = runtime.load(
        artifact,
        ExtensionHost(artifact, logger: (_, _) {}),
      );
      final cancelled = expectLater(
        loading,
        throwsA(isA<ExtensionRuntimeException>()),
      );
      await runtime.dispose();
      await cancelled;
      await runtime.initialize();
      final fresh = await runtime.load(
        artifact,
        ExtensionHost(artifact, logger: (_, _) {}),
      );
      expect(fresh.config.id, 'audius');
      await Future.wait([fresh.dispose(), fresh.dispose()]);
    },
  );
}
