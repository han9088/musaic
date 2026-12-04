import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_api/music.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime/file_music_source_storage.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';

Future<void> runScenario(
  Directory inbox,
  String publicKey,
  void Function(String) pass,
) async {
  final runtime = FlutterEvalRuntime();
  final key = SimplePublicKey(
    base64Decode(publicKey.trim()),
    type: KeyPairType.ed25519,
  );
  final logs = <String>[];
  Future<ExtensionArtifact> read(String name) async {
    final f = File.fromUri(inbox.uri.resolve('$name$extensionPackageSuffix'));
    return ExtensionArtifact.read(f, key);
  }

  void check(bool result, String label) {
    if (!result) throw StateError(label);
    pass(label);
  }

  Future<void> denied(
    Future<Object?> Function() action,
    String reason,
    String label,
  ) async {
    try {
      await action();
    } catch (e) {
      if (!e.toString().contains(reason)) rethrow;
      pass(label);
      return;
    }
    throw StateError('Expected failure: $label');
  }

  ExtensionHost host(ExtensionArtifact a) => ExtensionHost(
    a,
    logger: (id, m) => logs.add('$id $m'),
    openStorage: (scope) => FileMusicSourceStorage(() async => inbox, scope),
  );
  await runtime.initialize();
  try {
    final hello = await read('hello');
    final helloHost = host(hello);
    final a = await runtime.load(hello, helloHost);
    await denied(
      () => helloHost.network.request('GET', 'https://example.com/'),
      'Network denied',
      'undeclared network',
    );
    check(
      logs.contains('hello_music initialized'),
      'instance and identity-bound logger',
    );
    check(
      await a.invoke('greeting') == 'Hello from MUSAIC Extension',
      'synchronous guest method',
    );
    check(
      await a.invoke('hello') == 'Hello from MUSAIC Extension',
      'asynchronous guest method',
    );
    check(
      await a.invoke('platform') == Platform.operatingSystem,
      'asynchronous host platform',
    );
    await denied(
      () => a.invoke('fail'),
      'expected extension error',
      'guest exception',
    );
    final twin = await runtime.load(hello, host(hello));
    final counts = await Future.wait([
      a.invoke('count'),
      a.invoke('count'),
      twin.invoke('count'),
    ]);
    check(
      counts.join(',') == '1,2,1',
      'concurrent calls and independent instances',
    );
    await runtime.unload(a);
    await denied(() => a.invoke('hello'), 'unloaded', 'unload');
    await twin.dispose();
    final update = await read('update');
    final newer = await runtime.load(update, host(update));
    check(
      update.config.id == hello.config.id &&
          update.config.version != hello.config.version &&
          await newer.invoke('hello') == 'Updated MUSAIC Extension',
      'updated package loaded from disk',
    );
    await newer.dispose();

    final catalog = await read('catalog');
    var transportCalls = 0;
    var redirect = false;
    final api = ExtensionHost(
      catalog,
      openStorage: (scope) => FileMusicSourceStorage(() async => inbox, scope),
      logger: (id, m) => logs.add('$id $m'),
      transport: (method, uri, check) async {
        check();
        transportCalls++;
        if (redirect)
          return const NetworkReply(
            302,
            '',
            location: 'https://other.example/',
          );
        return const NetworkReply(200, 'lab transport');
      },
    );
    final music = await runtime.load(catalog, api);
    final result = SearchResult.fromWire(
      catalog.config.id,
      await music.invoke('search', 'Musaic'),
    );
    final track = result.tracks.items.single;
    check(
      track.ref.sourceId == catalog.config.id &&
          track.title == 'Musaic' &&
          track.album == null,
      'music search and source identity',
    );
    await denied(
      () => music.invoke('fetch', 'https://example.com/'),
      'Network denied',
      'ungranted network',
    );
    final grants = catalog.config.permissions;
    check(
      grants.length == 1 &&
          grants.single.origin == 'https://example.com' &&
          grants.single.methods.single.name == 'get' &&
          grants.single.paths.single == '/',
      'reviewed fixture permission',
    );
    api.network.grant(0);
    check(
      await music.invoke('fetch', 'https://example.com/') == 'lab transport',
      'granted network through bridge',
    );
    await denied(
      () => music.invoke('fetch', 'https://example.com/private'),
      'Network denied',
      'path denied',
    );
    await denied(
      () => music.invoke('fetch', 'https://other.example/'),
      'Network denied',
      'origin denied',
    );
    await denied(
      () => api.network.request('POST', 'https://example.com/'),
      'Network denied',
      'method denied',
    );
    redirect = true;
    await denied(
      () => music.invoke('fetch', 'https://example.com/'),
      'Network denied',
      'redirect denied',
    );
    api.network.revoke(0);
    await denied(
      () => music.invoke('fetch', 'https://example.com/'),
      'Network denied',
      'revoked network',
    );
    check(transportCalls == 2, 'denied requests never reached transport');
    await music.dispose();
  } finally {
    await runtime.dispose();
  }
}
