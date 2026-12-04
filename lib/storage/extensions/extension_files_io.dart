import 'dart:convert';
import 'dart:io';

import 'package:extrt/extrt.dart' show ExtensionPackageStore;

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

  late final _packages = ExtensionPackageStore(
    format: musaicFormat,
    directoryForPackages: _directory,
    trustedKey: _trustedKey,
  );

  Future<ExtensionArtifact> readInstalled(String id) async =>
      ExtensionArtifact(await _packages.readInstalled(id));
  Future<List<InstalledExtension>> load() => _packages.load();
  Future<InstalledExtension> install(String name, String path) =>
      _packages.install(name, path);
}

Future<SimplePublicKey> _trustedKey() async => SimplePublicKey(
  base64Decode(
    (await rootBundle.loadString('assets/extension_lab/trust.pub')).trim(),
  ),
  type: KeyPairType.ed25519,
);
