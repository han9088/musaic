import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'lab_compiler.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/compiler.dart';
import 'extension.dart' as cli;

Future<void> main() async {
  if (!File('.lab/builder.key').existsSync())
    await cli.main(['keygen', '.lab']);
  final seed = base64Decode(await File('.lab/builder.key').readAsString());
  final key = await Ed25519().newKeyPairFromSeed(seed);
  final fixtures = Directory('.lab/inbox')..createSync(recursive: true);
  await buildFixtures(fixtures, key);
  Directory('test_host/assets').createSync(recursive: true);
  await File('.lab/trust.pub').copy('test_host/assets/trust.pub');
  final assets = Directory('examples/audius_app/assets')
    ..createSync(recursive: true);
  for (final file in [
    File('.lab/trust.pub'),
    File('.lab/inbox/audius.musaic'),
  ]) {
    await file.copy(
      assets.uri.resolve(file.uri.pathSegments.last).toFilePath(),
    );
  }
  stdout.writeln('Prepared signed packages in ${fixtures.path}');
}

Future<void> buildFixtures(Directory fixtures, KeyPair key) async {
  Future<void> build(String name, Directory folder) async {
    final sources = await labSources(folder);
    final package = await signExtension(
      sources.config,
      xvcDescriptor,
      compileXvc(sources.packages),
      key,
      iconBytes: sources.iconBytes,
    );
    await File.fromUri(
      fixtures.uri.resolve('$name$extensionPackageSuffix'),
    ).writeAsBytes(package);
  }

  final hello = Directory('examples/hello_extension');
  await build('hello', hello);
  await build('catalog', Directory('examples/music_source_extension'));
  await build('audius', Directory('examples/audius_extension'));
  final update = await Directory.systemTemp.createTemp(
    'musaic-extension-update-',
  );
  try {
    for (final file in ['config.dart', 'extension.dart']) {
      final source = await File.fromUri(hello.uri.resolve(file)).readAsString();
      await File.fromUri(update.uri.resolve(file)).writeAsString(
        source
            .replaceAll('1.0.0', '1.0.1')
            .replaceAll(
              'Hello from MUSAIC Extension',
              'Updated MUSAIC Extension',
            ),
      );
    }
    await build('update', update);
  } finally {
    await update.delete(recursive: true);
  }
}
