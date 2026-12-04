import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'package:musaic_extension_compiler/musaic_extension_compiler.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/compiler.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';
import 'package:test/test.dart';
import '../test_host/lib/scenario.dart';
import '../bin/prepare.dart' show buildFixtures;

void main() {
  final folder = Directory('examples/music_source_extension');
  late SimpleKeyPair keys;
  late SimplePublicKey public;
  late ExtensionArtifact catalog;
  late Uint8List packed;
  setUpAll(() async {
    keys = await Ed25519().newKeyPair();
    public = await keys.extractPublicKey();
    final sources = await analyzeExtension(folder);
    packed = await signExtension(
      sources.config,
      xvcDescriptor,
      compileXvc(sources.packages),
      keys,
    );
    catalog = await ExtensionArtifact.verify(packed, public);
  });
  test('model versions and source ownership survive the wire boundary', () {
    final page = SearchResult(
      Page<Track>([
        const Track(
          ResourceId('sample', MusicResourceKind.track, '1'),
          'Track',
          extra: {'catalog': 'test'},
        ),
      ], nextCursor: 'second'),
    );
    final data = page.toWire();
    final decoded = SearchResult.fromWire('sample', data);
    expect(decoded.tracks.nextCursor, 'second');
    expect(decoded.tracks.items.single.extra['catalog'], 'test');
    expect(() => SearchResult.fromWire('other', data), throwsFormatException);
    expect(
      () => SearchResult.fromWire('sample', {...data, 'version': 2}),
      throwsFormatException,
    );
  });
  test(
    'runtime rejects unsupported artifacts and reused host identities',
    () async {
      final runtime = FlutterEvalRuntime();
      final host = ExtensionHost(catalog, logger: (_, _) {});
      await expectLater(
        runtime.load(catalog, host),
        throwsA(isA<ExtensionRuntimeException>()),
      );
      await runtime.initialize();
      addTearDown(runtime.dispose);
      final wrong = await signExtension(
        catalog.config,
        const ArtifactDescriptor('other', 1, 'test'),
        catalog.code,
        keys,
      );
      final other = await ExtensionArtifact.verify(wrong, public);
      await expectLater(
        runtime.load(other, ExtensionHost(other, logger: (_, _) {})),
        throwsA(isA<ExtensionRuntimeException>()),
      );
      await runtime.load(catalog, host);
      await expectLater(runtime.load(catalog, host), throwsStateError);
      expect(runtime.capabilities.streams, isFalse);
      expect(runtime.capabilities.cancellation, isFalse);
    },
  );
  test('host timeout can terminate CPU-bound work and reload', () async {
    final src = await analyzeExtension(Directory('examples/hello_extension'));
    final guest = src.packages['guest']!;
    guest['extension.dart'] = guest['extension.dart']!.replaceFirst(
      "String greeting() => 'Hello from MUSAIC Extension';",
      "String greeting() { while(true) {} }",
    );
    final bytes = await signExtension(
      src.config,
      xvcDescriptor,
      compileXvc(src.packages),
      keys,
    );
    final artifact = await ExtensionArtifact.verify(bytes, public);
    final runtime = FlutterEvalRuntime(timeout: const Duration(seconds: 1));
    await runtime.initialize();
    addTearDown(runtime.dispose);
    final instance = await runtime.load(
      artifact,
      ExtensionHost(artifact, logger: (_, _) {}),
    );
    await expectLater(
      instance.invoke('greeting'),
      throwsA(predicate((e) => e.toString().contains('timed out'))),
    );
    final healthy = await runtime.load(
      catalog,
      ExtensionHost(catalog, logger: (_, _) {}),
    );
    expect(await healthy.invoke('search', 'recovered'), isA<Map>());
  });
  test(
    'signed packages, independent updates and actual interpreter bridge',
    () async {
      final checks = <String>[];
      final dir = await Directory.systemTemp.createTemp(
        'musaic-extension-fixtures-',
      );
      addTearDown(() => dir.delete(recursive: true));
      await buildFixtures(dir, keys);
      await runScenario(dir, base64Encode(public.bytes), checks.add);
      expect(checks, contains('updated package loaded from disk'));
    },
  );
  test(
    'static config declines dynamic values, substitution, imports and unknown fields',
    () async {
      final source = await File.fromUri(
        folder.uri.resolve('config.dart'),
      ).readAsString();
      expect(
        readConfig(source).permissions.single.origin,
        'https://example.com',
      );
      for (final invalid in [
        source.replaceFirst("'catalog_music'", "readId()"),
        source.replaceFirst('MusicCapability.search', 'getCapability()'),
        source.replaceFirst('NetworkPermission(', 'getRules('),
        source.replaceFirst('author:', 'other:'),
        source + "\nString readId() => 'catalog_music';",
      ]) {
        expect(() => readConfig(invalid), throwsFormatException);
      }
    },
  );
  test('declared source icons are bounded local PNG files', () async {
    final dir = await Directory.systemTemp.createTemp('musaic-icon-');
    addTearDown(() => dir.delete(recursive: true));
    final source = await File.fromUri(
      folder.uri.resolve('config.dart'),
    ).readAsString();
    String declaration(String icon) =>
        source.replaceFirst('entrypoint:', "icon: '$icon', entrypoint:");
    expect(() => readConfig(declaration('../icon.png')), throwsFormatException);
    await File.fromUri(
      dir.uri.resolve('config.dart'),
    ).writeAsString(declaration('icon.png'));
    final file = File.fromUri(dir.uri.resolve('icon.png'));
    await expectLater(analyzeExtension(dir), throwsFormatException);
    final png = await File('examples/audius_extension/icon.png').readAsBytes();
    final tooWide = Uint8List.fromList(png);
    ByteData.sublistView(tooWide).setUint32(16, 513);
    for (final invalid in [
      Uint8List(1),
      tooWide,
      Uint8List(maxSourceIconBytes + 1),
    ]) {
      await file.writeAsBytes(invalid);
      await expectLater(analyzeExtension(dir), throwsFormatException);
    }
  });

  test('compiler admits only the public source imports', () async {
    final dir = await Directory.systemTemp.createTemp('musaic-config-');
    try {
      await File.fromUri(
        folder.uri.resolve('config.dart'),
      ).copy(dir.uri.resolve('config.dart').toFilePath());
      final file = File.fromUri(dir.uri.resolve('extension.dart'));
      for (final directive in [
        "import 'dart:io';",
        "import 'dart:isolate';",
        "import 'dart:ffi';",
        "import 'package:dio/dio.dart';",
        "part 'extra.dart';",
        "import 'dart:math' if (dart.library.io) 'dart:io';",
      ]) {
        await file.writeAsString('$directive\nclass CatalogExtension {}');
        await expectLater(analyzeExtension(dir), throwsFormatException);
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test(
    'signature, metadata, bytecode and trailing data verified independently',
    () async {
      final other = await (await Ed25519().newKeyPair()).extractPublicKey();
      await expectLater(
        ExtensionArtifact.verify(packed, other),
        throwsFormatException,
      );
      for (final index in [18, 155, packed.length - 1]) {
        final copy = Uint8List.fromList(packed);
        copy[index] ^= 1;
        await expectLater(
          ExtensionArtifact.verify(copy, public),
          throwsFormatException,
        );
      }
      await expectLater(
        ExtensionArtifact.verify(Uint8List.fromList([...packed, 0]), public),
        throwsFormatException,
      );
      expect(() => catalog.code[0] = 0, throwsUnsupportedError);
      expect(() => catalog.config.permissions.clear(), throwsUnsupportedError);
    },
  );
  test(
    'network checks each request, redirect, permission and destination',
    () async {
      const origin = 'https://example.com';
      const rule = NetworkPermission(
        origin: origin,
        methods: [HttpMethod.get],
        paths: ['/v1/**'],
      );
      var calls = 0;
      var redirect = false;
      Future<NetworkReply> send(
        String m,
        Uri url,
        void Function() recheck,
      ) async {
        calls++;
        return redirect
            ? const NetworkReply(
                302,
                '',
                location: 'https://other.example/test',
              )
            : const NetworkReply(200, 'yes');
      }

      final none = ExtensionNetwork([], transport: send);
      await expectLater(none.request('GET', '$origin/v1/a'), throwsStateError);
      final api = ExtensionNetwork([rule], transport: send);
      await expectLater(api.request('GET', '$origin/v1/a'), throwsStateError);
      api.grant(0);
      for (final target in [
        'https://example.com.invalid/v1/a',
        'http://example.com/v1/a',
        '$origin/private',
        '$origin/v10/a',
        '$origin/v1/../private',
        '$origin/v1/%2Fa',
        '$origin:443/v1/a',
        'https://127.0.0.1/v1/a',
        'https://localhost/v1/a',
      ]) {
        await expectLater(api.request('GET', target), throwsStateError);
      }
      await expectLater(api.request('POST', '$origin/v1/a'), throwsStateError);
      expect(calls, 0);
      expect((await api.request('GET', '$origin/v1/a?q=x')).body, 'yes');
      redirect = true;
      await expectLater(api.request('GET', '$origin/v1/a'), throwsStateError);
      api.revoke(0);
      await expectLater(api.request('GET', '$origin/v1/a'), throwsStateError);
      expect(calls, 2);
      for (final ip in [
        '0.0.0.0',
        '127.0.0.1',
        '10.0.0.1',
        '100.64.1.1',
        '169.254.0.1',
        '172.16.1.1',
        '192.168.1.1',
        '::1',
        '192.0.2.1',
      ]) {
        expect(isPublicIpv4(InternetAddress(ip)), isFalse, reason: ip);
      }
      expect(isPublicIpv4(InternetAddress('1.1.1.1')), isTrue);
    },
  );
  test(
    'unload cancels pending calls, runtime can restart, timeout terminates an instance',
    () async {
      final runtime = FlutterEvalRuntime(timeout: const Duration(seconds: 2));
      for (final expire in [false, true]) {
        await runtime.initialize();
        final entered = Completer<void>(), response = Completer<NetworkReply>();
        final host = ExtensionHost(
          catalog,
          logger: (_, _) {},
          transport: (_, _, _) async {
            entered.complete();
            return response.future;
          },
        );
        host.network.grant(0);
        final instance = await runtime.load(catalog, host);
        final pending = expectLater(
          instance.invoke('fetch', 'https://example.com/'),
          throwsA(isA<ExtensionRuntimeException>()),
        );
        await entered.future.timeout(const Duration(seconds: 2));
        if (!expire) await instance.dispose();
        await pending;
        await expectLater(host.call('platform', ''), throwsStateError);
        response.complete(const NetworkReply(200, 'late'));
        await runtime.dispose();
      }
    },
  );
}
