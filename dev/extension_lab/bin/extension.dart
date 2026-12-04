import 'package:musaic_extension_api/configuration.dart'
    show CookieAccountConfig;
import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'lab_compiler.dart';
import 'package:musaic_extension_runtime/file_music_source_storage.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/compiler.dart';

Future<void> main(List<String> args) async {
  try {
    switch (args) {
      case ['keygen', final directory]:
        final folder = Directory(directory);
        await folder.create(recursive: true);
        final key = await Ed25519().newKeyPair();
        final privateFile = File.fromUri(folder.uri.resolve('builder.key'));
        await privateFile.create(exclusive: true);
        if (!Platform.isWindows) {
          final chmod = await Process.run('chmod', ['600', privateFile.path]);
          if (chmod.exitCode != 0)
            throw StateError('Could not protect builder key');
        }
        await privateFile.writeAsString(
          base64Encode(await key.extractPrivateKeyBytes()),
        );
        await File.fromUri(
          folder.uri.resolve('trust.pub'),
        ).writeAsString(base64Encode((await key.extractPublicKey()).bytes));
      case ['analyze', final directory]:
        final sources = await labSources(Directory(directory));
        compileXvc(sources.packages);
        stdout.writeln(
          'Validated ${sources.config.id} ${sources.config.version}',
        );
      case ['build', final directory, final output, final keyPath]:
        if (!output.endsWith(extensionPackageSuffix))
          throw const FormatException(
            'Expected an output file ending in .musaic',
          );
        final sources = await labSources(Directory(directory));
        final code = compileXvc(sources.packages);
        final seed = base64Decode((await File(keyPath).readAsString()).trim());
        final key = await Ed25519().newKeyPairFromSeed(seed);
        final bytes = await signExtension(
          sources.config,
          xvcDescriptor,
          code,
          key,
          iconBytes: sources.iconBytes,
        );
        final target = File(output).absolute;
        final staging = await target.parent.createTemp('.musaic-build-');
        try {
          final ready = File.fromUri(staging.uri.resolve('package'));
          await ready.writeAsBytes(bytes, flush: true);
          await ready.rename(target.path);
        } finally {
          await staging.delete(recursive: true);
        }
        stdout.writeln(
          '${sources.config.id} ${sources.config.version} -> $output (${bytes.length} bytes)',
        );
      case ['inspect', final input, final trust]:
        final artifact = await _read(input, trust);
        final c = artifact.config;
        stdout.writeln(
          '${c.name} (${c.id}) ${c.version}, API ${c.apiVersion}, ${artifact.descriptor.format}/${artifact.descriptor.formatVersion}',
        );
        stdout.writeln(
          'Capabilities: ${c.capabilities.map((c) => c.name).join(", ")}',
        );
        if (artifact.iconBytes case final bytes?) {
          stdout.writeln('Icon: ${c.icon} (${bytes.length} bytes)');
        }
        if (c.account case final CookieAccountConfig account) {
          stdout.writeln(
            'Cookie login: ${account.loginOrigin}${account.loginPath}',
          );
          stdout.writeln(
            'Session check: GET ${account.apiOrigin}${account.sessionPath}',
          );
          stdout.writeln('Cookie names: ${account.cookieNames.join(", ")}');
        }
        for (final (index, p) in c.permissions.indexed) {
          stdout.writeln(
            '[${index}] ${p.methods.map((m) => m.name.toUpperCase()).join(",")} ${p.origin} ${p.paths.join(",")}',
          );
        }
      case ['call', final input, final trust, final method, ...final options]:
        final artifact = await _read(input, trust);
        final host = ExtensionHost(
          artifact,
          logger: (id, msg) => stderr.writeln('[$id] $msg'),
          openStorage: (scope) => FileMusicSourceStorage(() async => Directory('.lab'), scope),
        );
        final runtime = FlutterEvalRuntime(
          timeout: const Duration(seconds: 20),
        );
        try {
          Object? value;
          var hasValue = false;
          for (final option in options) {
            if (option.startsWith('--grant=')) {
              final index = int.parse(option.substring(8));
              host.network.grant(index);
            } else if (!hasValue) {
              value = jsonDecode(option);
              hasValue = true;
            } else {
              throw const FormatException('Expected one JSON argument');
            }
          }
          await runtime.initialize();
          final instance = await runtime.load(artifact, host);
          stdout.writeln(jsonEncode(await instance.invoke(method, value)));
        } finally {
          await runtime.dispose();
          host.close();
        }
      default:
        throw const FormatException(
          'keygen DIR | analyze SOURCE | build SOURCE OUTPUT BUILDER_KEY | inspect PACKAGE TRUST_PUBLIC_KEY | call PACKAGE TRUST_PUBLIC_KEY METHOD [JSON] [--grant=N]',
        );
    }
  } catch (e) {
    stderr.writeln(e);
    exitCode = 1;
  }
}

Future<ExtensionArtifact> _read(String path, String trust) async {
  final key = SimplePublicKey(
    base64Decode((await File(trust).readAsString()).trim()),
    type: KeyPairType.ed25519,
  );
  return ExtensionArtifact.read(File(path), key);
}
