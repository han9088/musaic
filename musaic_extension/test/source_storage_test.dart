import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:musaic_extension_api/musaic_extension_api.dart';

import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_api/storage_scope.dart';
import 'package:musaic_extension_compiler/musaic_extension_compiler.dart';
import 'package:musaic_extension_runtime/file_music_source_storage.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/compiler.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  FileMusicSourceStorage open(MusicSourceStorageScope scope) =>
      FileMusicSourceStorage(() async => root, scope);
  setUp(
    () async =>
        root = await Directory.systemTemp.createTemp('music-source-data-'),
  );
  tearDown(() => root.delete(recursive: true));

  test(
    'native records separate built-ins, extensions, configurations, accounts and guest',
    () async {
      const a = MusicSourceStorageScope.extension('audius');
      const builtin = MusicSourceStorageScope.builtIn('audius');
      final scopes = [
        builtin,
        a,
        a.account(null),
        a.account('guest'),
        a.account('A'),
        a.account('A', configuration: 'different issuer'),
        const MusicSourceStorageScope.extension('other'),
      ];
      const key = '../播放列表';
      await Future.wait([
        for (final (i, scope) in scopes.indexed)
          open(scope).write(key, {
            'songs': [i],
          }),
      ]);
      for (final (i, scope) in scopes.indexed) {
        expect(await open(scope).keys(), [key]);
        expect(await open(scope).read(key), {
          'songs': [i],
        });
      }
      final store = open(a);
      await store.write('Key', true);
      await store.write('key', null);
      expect(await store.keys(), containsAll(['Key', 'key']));
      await store.remove(key);
      await store.remove(key);
      expect(await store.read(key), isNull);
      expect(await open(builtin).read(key), isNotNull);
      await expectLater(store.write('', 'invalid'), throwsArgumentError);
      await store.write('unchanged', 'old');
      await expectLater(
        store.write('unchanged', double.nan),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
      expect(await store.read('unchanged'), 'old');
    },
  );

  test(
    'signed guest uses its public SDK to store arbitrary JSON across fresh runtimes',
    () async {
      final source = await root.createTemp('extension-');
      await File.fromUri(source.uri.resolve('config.dart')).writeAsString("""
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';
const config = ExtensionConfig(id: 'library', name: 'Library', version: '1.0.0', author: 'Test', entrypoint: 'Source', permissions: [
  NetworkPermission(origin: 'https://covers.example.org', methods: [HttpMethod.get], paths: ['/images/**']),
]);
""");
      await File.fromUri(source.uri.resolve('extension.dart')).writeAsString("""
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';
class Source implements MusicSourceExtension {
  late ExtensionContext context;
  Future<void> initialize(ExtensionContext value) async { context = value; }
  Future<void> dispose() async {}
  Future<void> save() async {
    await context.storage.write('mix', {'title': '夜', 'tracks': ['a', 'b']});
    await context.accountStorage.write('mix', [2, true]);
  }
  Future<Object?> load() async => await context.storage.read('mix');
  Future<Object?> personal() async => await context.accountStorage.read('mix');
  Future<void> project() async {
    final row = await context.storage.read('mix') as Map;
    await context.playlist.publish(PlaylistItem(
      ResourceId('library', MusicResourceKind.playlist, 'mix'), row['title'] as String), artworkBase64: 'AQID');
  }
  Future<void> publishWithLegacySdkNames() async {
    final MusicSourceCanvas canvas = context.canvas;
    await canvas.publish(const CanvasItem(
      ResourceId('library', MusicResourceKind.album, 'old'), 'Existing album'), artworkBase64: 'AQID');
  }
  Future<void> retract() async {
    await context.playlist.remove(ResourceId('library', MusicResourceKind.playlist, 'mix'));
  }
  Future<List<String>> names() async => await context.storage.keys();
  Future<void> erase() async { await context.storage.remove('mix'); }
}
""");
      final src = await analyzeExtension(source);
      final key = await Ed25519().newKeyPair();
      final bytes = await signExtension(
        src.config,
        xvcDescriptor,
        compileXvc(src.packages),
        key,
      );
      final artifact = await ExtensionArtifact.verify(
        bytes,
        await key.extractPublicKey(),
      );
      final first = FlutterEvalRuntime();
      await first.initialize();
      final instance = await first.load(
        artifact,
        ExtensionHost(artifact, logger: (_, _) {}, openStorage: open),
      );
      try {
        await instance.invoke('save');
      } finally {
        await first.dispose();
      }
      final second = FlutterEvalRuntime();
      await second.initialize();
      addTearDown(second.dispose);
      PlaylistItem? published;
      ResourceId? removed;
      final host = ExtensionHost(
        artifact,
        logger: (_, _) {},
        openStorage: open,
        transport: (_, _, _) async =>
            NetworkReply(200, '', media: Uint8List.fromList([1, 2, 3])),
        publishCanvas: (item, bytes) async {
          expect(bytes, [1, 2, 3]);
          published = item;
        },
        removeCanvas: (ref) async {
          removed = ref;
        },
      );
      final restored = await second.load(artifact, host);
      await restored.invoke('publishWithLegacySdkNames');
      expect(published?.ref.id, 'old');
      await restored.invoke('project');
      expect(published?.ref.kind, MusicResourceKind.playlist);
      expect(published?.title, '夜');
      await restored.invoke('retract');
      expect(removed?.id, 'mix');
      await expectLater(
        host.call(
          'canvasRemove',
          jsonEncode({'kind': 'track', 'id': 'mix', 'sourceId': 'different'}),
        ),
        throwsFormatException,
      );
      await expectLater(
        host.call(
          'canvasPublish',
          jsonEncode({
            ...published!.toWire(),
            'artworkUrl': 'https://ungranted.example/cover',
          }),
        ),
        throwsStateError,
      );
      host.network.grant(0);
      await host.call(
        'canvasPublish',
        jsonEncode({
          ...published!.toWire(),
          'artworkUrl': 'https://covers.example.org/images/one',
        }),
      );
      expect(await restored.invoke('load'), {
        'title': '夜',
        'tracks': ['a', 'b'],
      });
      expect(await restored.invoke('names'), ['mix']);
      expect(await restored.invoke('personal'), [2, true]);
      await restored.invoke('erase');
      expect(await restored.invoke('load'), isNull);
      expect(await restored.invoke('personal'), [2, true]);
    },
  );
}
