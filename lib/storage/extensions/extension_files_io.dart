import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:path_provider/path_provider.dart';

import 'installed_extension.dart';

class ExtensionFiles {
  ExtensionFiles({this.supportDirectory = getApplicationSupportDirectory});

  final Future<Directory> Function() supportDirectory;

  Future<Directory> _directory() async => Directory.fromUri(
    (await supportDirectory()).uri.resolve('source_extensions/'),
  );

  Future<ExtensionArtifact> readInstalled(String id) async {
    if (!RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(id)) {
      throw const FormatException('Invalid source ID');
    }
    final path = (await _directory()).uri
        .resolve('$id$extensionPackageSuffix')
        .toFilePath();
    final key = await _trustedKey();
    final artifact = await Isolate.run(
      () => ExtensionArtifact.read(File(path), key),
    );
    if (artifact.config.id != id) {
      throw const FormatException('Unexpected source ID');
    }
    return artifact;
  }

  Future<List<InstalledExtension>> load() async {
    final directory = await _directory();
    if (!await directory.exists()) return const [];
    final paths = await directory
        .list(followLinks: false)
        .where(
          (item) => item is File && item.path.endsWith(extensionPackageSuffix),
        )
        .map((item) => item.path)
        .toList();
    if (paths.isEmpty) return const [];
    final key = await _trustedKey();
    return Isolate.run(() => _loadPackages(paths, key));
  }

  Future<InstalledExtension> install(String name, String path) async {
    if (!name.toLowerCase().endsWith(extensionPackageSuffix)) {
      throw const FormatException('Expected a .musaic package');
    }
    final key = await _trustedKey();
    final directory = await _directory();
    await directory.create(recursive: true);
    final temp = await directory.createTemp('install-');
    try {
      final staged = File.fromUri(temp.uri.resolve('package'));
      final stagedPath = staged.path;
      final entry = await Isolate.run(
        () => _verifyAndStage(path, stagedPath, key),
      );
      await staged.rename(
        directory.uri
            .resolve('${entry.id}$extensionPackageSuffix')
            .toFilePath(),
      );
      return entry;
    } finally {
      await temp.delete(recursive: true);
    }
  }
}

Future<SimplePublicKey> _trustedKey() async => SimplePublicKey(
  base64Decode(
    (await rootBundle.loadString('assets/extension_lab/trust.pub')).trim(),
  ),
  type: KeyPairType.ed25519,
);

Future<InstalledExtension> _verify(String path, SimplePublicKey key) async {
  final artifact = await ExtensionArtifact.read(File(path), key);
  return _installedEntry(artifact);
}

InstalledExtension _installedEntry(ExtensionArtifact artifact) {
  final config = artifact.config;
  return (
    id: config.id,
    name: config.name,
    version: config.version,
    iconBytes: artifact.iconBytes,
  );
}

Future<InstalledExtension> _verifyAndStage(
  String sourcePath,
  String stagedPath,
  SimplePublicKey key,
) async {
  final source = await File(sourcePath).open();
  try {
    final length = await source.length();
    if (length > maxExtensionPackageBytes) {
      throw const FormatException('Package too large');
    }
    final bytes = await source.read(length);
    if (bytes.length != length || await source.readByte() != -1) {
      throw const FormatException('Package changed during import');
    }
    final artifact = await ExtensionArtifact.verify(bytes, key);
    await File(stagedPath).writeAsBytes(bytes, flush: true);
    return _installedEntry(artifact);
  } finally {
    await source.close();
  }
}

Future<List<InstalledExtension>> _loadPackages(
  List<String> paths,
  SimplePublicKey key,
) async {
  final entries = <InstalledExtension>[];
  for (final path in paths) {
    try {
      final entry = await _verify(path, key);
      if (File(path).uri.pathSegments.last ==
          '${entry.id}$extensionPackageSuffix') {
        entries.add(entry);
      }
    } on Exception {
      // One unreadable or damaged package must not hide the other sources.
      continue;
    } on ArgumentError {
      // Unknown manifest enum values from an incompatible package.
      continue;
    }
  }
  return entries;
}
