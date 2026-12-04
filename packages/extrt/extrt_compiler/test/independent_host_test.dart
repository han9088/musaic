import 'dart:async';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:extrt/extrt.dart';
import 'package:extrt_compiler/extrt_compiler.dart';
import 'package:extrt_dart_eval/compiler.dart';
import 'package:extrt_dart_eval/extrt_dart_eval.dart';
import 'package:test/test.dart';

void main() {
  test(
    'build, install, authorize, replace and reload a standalone extension',
    () async {
      final directory = await Directory.systemTemp.createTemp('extrt-host-');
      addTearDown(() => directory.delete(recursive: true));
      final builder = await Ed25519().newKeyPair();
      final packages = ExtensionPackageStore(
        format: defaultExtensionFormat,
        directoryForPackages: () async =>
            Directory.fromUri(directory.uri.resolve('installed/')),
        trustedKey: builder.extractPublicKey,
      );
      final source = Directory.fromUri(directory.uri.resolve('source/'));
      await source.create();
      for (final name in ['config.dart', 'extension.dart']) {
        await File(
          'example/hello/$name',
        ).copy(source.uri.resolve(name).toFilePath());
      }
      final file = File.fromUri(directory.uri.resolve('hello.extrt'));
      Future<void> buildAndInstall() async {
        final sources = await analyzeExtension(source);
        final signed = await defaultExtensionFormat.sign(
          sources.config,
          xvcDescriptor,
          compileXvc(sources.packages),
          builder,
        );
        await file.writeAsBytes(signed);
        await packages.install('hello.extrt', file.path);
      }

      await buildAndInstall();
      // A shared builder key does not make another host's signing domain trusted.
      const otherHost = ExtensionFormat<Never>(
        suffix: '.extrt',
        magic: 'EXTRT',
        signatureDomain: 'Other App v1',
        capabilities: [],
      );
      final bytes = await file.readAsBytes();
      final key = await builder.extractPublicKey();
      await expectLater(otherHost.verify(bytes, key), throwsFormatException);
      final first = await packages.readInstalled('hello');
      final delayed = Completer<NetworkReply>();
      final started = Completer<void>();
      const url = 'https://example.com/hello';
      var calls = 0;
      final host = ExtensionHost(
        first,
        logger: (_, _) {},
        transport: (_, uri, _) async {
          calls++;
          if (calls == 2)
            return const NetworkReply(302, '', location: '/other');
          if (calls == 3) {
            started.complete();
            return delayed.future;
          }
          return const NetworkReply(200, 'hello');
        },
      );
      final runtime = DartEvalRuntime<Never>();
      addTearDown(runtime.dispose);
      await runtime.initialize();
      final instance = await runtime.load(first, host);
      expect(await instance.invoke('count'), 1);
      expect(await instance.invoke('count'), 2);
      final denied = throwsA(isA<ExtensionRuntimeException>());
      await expectLater(instance.invoke('fetch', url), denied);
      expect(calls, 0);
      host.network.grant(0);
      expect(await instance.invoke('fetch', url), 'hello');
      await expectLater(
        instance.invoke('fetch', 'https://example.com/other'),
        denied,
      );
      expect(calls, 1);
      await expectLater(instance.invoke('fetch', url), denied);
      expect(calls, 2);
      final pending = expectLater(instance.invoke('fetch', url), denied);
      await started.future;
      host.network.revoke(0);
      host.network.grant(0);
      delayed.complete(const NetworkReply(200, 'obsolete'));
      await pending;
      await runtime.unload(instance);

      await file.writeAsString('damaged');
      await expectLater(
        packages.install('hello.extrt', file.path),
        throwsFormatException,
      );
      expect((await packages.readInstalled('hello')).config.version, '1.0.0');
      final config = File.fromUri(source.uri.resolve('config.dart'));
      await config.writeAsString(
        (await config.readAsString()).replaceFirst('1.0.0', '1.0.1'),
      );
      await buildAndInstall();
      expect((await packages.load()).single.version, '1.0.1');
      final update = await packages.readInstalled('hello');
      final fresh = ExtensionHost(update, logger: (_, _) {});
      final reloaded = await runtime.load(update, fresh);
      expect(await reloaded.invoke('count'), 1);
      expect(fresh.network.isGranted(0), isFalse);
      await expectLater(reloaded.invoke('fetch', url), denied);
    },
  );
}
