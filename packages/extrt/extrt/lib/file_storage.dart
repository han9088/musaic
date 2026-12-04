import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:extrt_sdk/storage.dart';
import 'package:extrt_sdk/storage_scope.dart';

/// One JSON file per key. A rename publishes a complete value to all readers.
class FileExtensionStorage implements ExtensionStorage {
  FileExtensionStorage(
    this._root,
    ExtensionStorageScope scope, {
    this.directoryName = 'extension_data',
  }) : _directoryName = sha256
           .convert(utf8.encode(scope.identifier))
           .toString();
  final Future<Directory> Function() _root;
  final String _directoryName;
  final String directoryName;
  Future<Directory> _directory() async => Directory.fromUri(
    (await _root()).uri.resolve('$directoryName/v1/$_directoryName/'),
  );

  // Lowercase hex keeps distinct keys distinct on case-insensitive filesystems.
  String _name(String key) {
    final bytes = utf8.encode(key);
    if (bytes.isEmpty || bytes.length > 120) {
      throw ArgumentError('Storage keys must contain 1 to 120 UTF-8 bytes');
    }
    return '${bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}.json';
  }

  @override
  Future<Object?> read(String key) async {
    final name = _name(key);
    final file = File.fromUri((await _directory()).uri.resolve(name));
    try {
      return jsonDecode(await file.readAsString());
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> write(String key, Object? value) async {
    final name = _name(key);
    final json = jsonEncode(value);
    final directory = await _directory();
    await directory.create(recursive: true);
    final staging = await directory.createTemp('write-');
    try {
      final file = File.fromUri(staging.uri.resolve('value'));
      await file.writeAsString(json, flush: true);
      await file.rename(directory.uri.resolve(name).toFilePath());
    } finally {
      await staging.delete(recursive: true);
    }
  }

  @override
  Future<void> remove(String key) async {
    final name = _name(key);
    final file = File.fromUri((await _directory()).uri.resolve(name));
    try {
      await file.delete();
    } on PathNotFoundException {
      // Removing a missing value succeeds.
    }
  }

  @override
  Future<List<String>> keys() async {
    final directory = await _directory();
    if (!await directory.exists()) return [];
    final result = <String>[];
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      if (!name.endsWith('.json')) continue;
      final hex = name.substring(0, name.length - 5);
      result.add(
        utf8.decode([
          for (var i = 0; i < hex.length; i += 2)
            int.parse(hex.substring(i, i + 2), radix: 16),
        ]),
      );
    }
    return result..sort();
  }
}
