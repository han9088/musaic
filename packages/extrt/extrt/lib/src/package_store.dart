import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'artifact.dart';

typedef InstalledExtension = ({
  String id,
  String name,
  String version,
  Uint8List? iconBytes,
});

class ExtensionPackageStore<C extends Enum> {
  ExtensionPackageStore({
    required this.format,
    required this.directoryForPackages,
    required this.trustedKey,
  });
  final ExtensionFormat<C> format;
  final Future<Directory> Function() directoryForPackages;
  final Future<SimplePublicKey> Function() trustedKey;

  Future<ExtensionArtifact<C>> readInstalled(String id) async {
    if (!RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(id)) {
      throw const FormatException('Invalid extension ID');
    }
    final path = (await directoryForPackages()).uri
        .resolve('$id${format.suffix}')
        .toFilePath();
    final key = await trustedKey();
    final artifact = await _readInIsolate(path, key, format);
    if (artifact.config.id != id) {
      throw const FormatException('Unexpected extension ID');
    }
    return artifact;
  }

  Future<List<InstalledExtension>> load() async {
    final directory = await directoryForPackages();
    if (!await directory.exists()) return const [];
    final paths = await directory
        .list(followLinks: false)
        .where((item) => item is File && item.path.endsWith(format.suffix))
        .map((item) => item.path)
        .toList();
    if (paths.isEmpty) return const [];
    final key = await trustedKey();
    return _scanInIsolate(paths, key, format);
  }

  Future<InstalledExtension> install(String name, String path) async {
    if (!name.toLowerCase().endsWith(format.suffix)) {
      throw FormatException('Expected a ${format.suffix} package');
    }
    final key = await trustedKey();
    final directory = await directoryForPackages();
    await directory.create(recursive: true);
    final temp = await directory.createTemp('install-');
    try {
      final staged = File.fromUri(temp.uri.resolve('package'));
      final stagedPath = staged.path;
      final entry = await _stageInIsolate(path, stagedPath, key, format);
      await staged.rename(
        directory.uri.resolve('${entry.id}${format.suffix}').toFilePath(),
      );
      return entry;
    } finally {
      await temp.delete(recursive: true);
    }
  }
}

// Keep isolate entry closures outside the store. Its platform directory and key
// callbacks can capture UI objects and pending futures that cannot be sent.
Future<ExtensionArtifact<C>> _readInIsolate<C extends Enum>(
  String path,
  SimplePublicKey key,
  ExtensionFormat<C> format,
) => Isolate.run(() => format.read(File(path), key));

Future<InstalledExtension> _stageInIsolate<C extends Enum>(
  String path,
  String stagedPath,
  SimplePublicKey key,
  ExtensionFormat<C> format,
) => Isolate.run(() => _verifyAndStage(path, stagedPath, key, format));

InstalledExtension _installedEntry<C extends Enum>(
  ExtensionArtifact<C> artifact,
) {
  final config = artifact.config;
  return (
    id: config.id,
    name: config.name,
    version: config.version,
    iconBytes: artifact.iconBytes,
  );
}

Future<InstalledExtension> _verifyAndStage<C extends Enum>(
  String sourcePath,
  String stagedPath,
  SimplePublicKey key,
  ExtensionFormat<C> format,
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
    final artifact = await format.verify(bytes, key);
    await File(stagedPath).writeAsBytes(bytes, flush: true);
    return _installedEntry(artifact);
  } finally {
    await source.close();
  }
}

Future<List<InstalledExtension>> _scanInIsolate<C extends Enum>(
  List<String> paths,
  SimplePublicKey key,
  ExtensionFormat<C> format,
) => Isolate.run(() => _loadPackages(paths, key, format));

Future<List<InstalledExtension>> _loadPackages<C extends Enum>(
  List<String> paths,
  SimplePublicKey key,
  ExtensionFormat<C> format,
) async {
  final entries = <InstalledExtension>[];
  for (final path in paths) {
    try {
      final entry = _installedEntry(await format.read(File(path), key));
      if (File(path).uri.pathSegments.last == '${entry.id}${format.suffix}') {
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
