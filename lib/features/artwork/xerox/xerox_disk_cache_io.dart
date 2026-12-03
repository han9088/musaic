// 文件职责：专辑封面来源解析、图片解码、缓存及 Xerox 处理。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:path_provider/path_provider.dart';

import '../cache/artwork_memory_policy.dart';
import 'xerox_disk_cache.dart';
import 'xerox_raster_request.dart';

/// 创建并组装所需对象或界面结构，用于专辑封面来源解析、图片解码、缓存及 Xerox 处理。
XeroxDiskCacheStore createXeroxDiskCacheStore() => _IoXeroxDiskCacheStore();

class _IoXeroxDiskCacheStore implements XeroxDiskCacheStore {
  static const _maxBytes = 32 * ArtworkMemoryPolicy.mebibyte;
  static const _maxEntries = 300;
  static const _sha256 = DartSha256();

  final _entries = <String, int>{};
  int _bytes = 0;
  Directory? _directory;
  Future<void> _pending = Future.value();

  Future<T> _serialize<T>(Future<T> Function(Directory) operation) {
    final task = _pending.then((_) async {
      final directory = _directory ??= await _open();
      return operation(directory);
    });
    _pending = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  Future<Directory> _open() async {
    final root = await getTemporaryDirectory();
    final legacy = Directory('${root.path}/musaic_xerox_rasters_v2');
    if (await legacy.exists()) await legacy.delete(recursive: true);

    final directory = Directory('${root.path}/musaic_xerox_rasters_v3');
    if (!await directory.exists()) return directory;
    final entries = <(String, FileStat)>[];
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File) continue;
      if (entry.path.endsWith('.tmp')) {
        await entry.delete();
      } else if (entry.path.endsWith('.raster')) {
        final stat = await entry.stat();
        if (stat.type == FileSystemEntityType.file) {
          entries.add((entry.path, stat));
        }
      }
    }
    entries.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    _entries.clear();
    _bytes = 0;
    for (final (path, stat) in entries) {
      _entries[path] = stat.size;
      _bytes += stat.size;
    }
    await _trim();
    return directory;
  }

  // One file per logical artwork, with the exact raster signature before the PNG.
  File _file(Directory directory, XeroxRasterKey key) {
    final name = base64Url.encode(
      _sha256.hashSync(utf8.encode(key.identity)).bytes,
    );
    return File('${directory.path}/$name.raster');
  }

  List<int> _signature(XeroxRasterKey key) =>
      _sha256.hashSync(utf8.encode(key.diskCacheKey)).bytes;

  Future<void> _remove(String path) async {
    try {
      await File(path).delete();
    } on PathNotFoundException {
      // The OS can reclaim temporary files independently.
    }
    _bytes -= _entries.remove(path) ?? 0;
  }

  Future<void> _trim() async {
    while (_bytes > _maxBytes || _entries.length > _maxEntries) {
      await _remove(_entries.keys.first);
    }
  }

  @override
  Future<void> clear() => _serialize((directory) async {
    if (await directory.exists()) await directory.delete(recursive: true);
    _entries.clear();
    _bytes = 0;
  });

  @override
  Future<ui.Image?> read(XeroxRasterKey key) async {
    final signature = _signature(key);
    final bytes = await _serialize((directory) async {
      final file = _file(directory, key);
      final length = _entries[file.path];
      if (length == null || length <= signature.length) return null;
      try {
        final input = await file.open();
        late final Uint8List bytes;
        try {
          if (!listEquals(await input.read(signature.length), signature)) {
            return null;
          }
          bytes = await input.read(length - signature.length);
        } finally {
          await input.close();
        }
        await file.setLastModified(DateTime.now());
        _entries.remove(file.path);
        _entries[file.path] = length;
        return bytes;
      } on PathNotFoundException {
        await _remove(file.path);
        return null;
      }
    });
    if (bytes == null) return null;
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  @override
  Future<void> write(XeroxRasterKey key, Uint8List bytes) =>
      _serialize((directory) async {
        final signature = _signature(key);
        final length = signature.length + bytes.length;
        if (length > _maxBytes) return;

        final file = _file(directory, key);
        await directory.create(recursive: true);
        final temporary = File('${file.path}.tmp');
        try {
          final output = await temporary.open(mode: FileMode.write);
          try {
            await output.writeFrom(signature);
            await output.writeFrom(bytes);
          } finally {
            await output.close();
          }
          await temporary.rename(file.path);
        } finally {
          if (await temporary.exists()) await temporary.delete();
        }
        _bytes += length - (_entries.remove(file.path) ?? 0);
        _entries[file.path] = length;
        await _trim();
      });

  @override
  Future<void> remove(XeroxRasterKey key) => _serialize((directory) async {
    final file = _file(directory, key);
    if (!_entries.containsKey(file.path)) return;
    final signature = _signature(key);
    try {
      final input = await file.open();
      final saved = await input
          .read(signature.length)
          .whenComplete(input.close);
      if (listEquals(saved, signature)) await _remove(file.path);
    } on PathNotFoundException {
      await _remove(file.path);
    }
  });
}
