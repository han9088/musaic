// 文件职责：管理网络原始封面的持久化文件缓存。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../model/artwork_identity.dart';

/// 只缓存网络原图，不保存 Xerox 处理结果。
///
/// 缓存过期、HTTP 校验、下载和文件清理交给 flutter_cache_manager；
/// 上层只通过 getArtworkFile 获取可供 FileImage 使用的文件。
class OriginalArtworkCache extends CacheManager {
  OriginalArtworkCache._()
    : super(
        Config(
          'musaic_original_artwork_v2',
          stalePeriod: const Duration(days: 45),
          maxNrOfCacheObjects: 600,
        ),
      );

  static final instance = OriginalArtworkCache._();
  static const _versionedPrefix = 'versioned-artwork:';

  Future<void>? _migration;

  Future<File> getArtworkFile(
    String url, {
    required String identity,
    ArtworkVersion? version,
  }) async {
    await _prepare();
    final key = cacheKeyFor(url: url, identity: identity, version: version);
    try {
      return await getSingleFile(url, key: key);
    } catch (_) {
      // 网络刷新失败时允许继续使用过期原图，避免离线状态下封面直接消失。
      try {
        final stale = await getFileFromCache(key);
        if (stale != null) return stale.file;
      } catch (_) {
        // 缓存文件也不可用时，继续抛出原始下载错误。
      }
      rethrow;
    }
  }

  @override
  Future<void> emptyCache() async {
    await _prepare();
    await super.emptyCache();
  }

  Future<void> _prepare() =>
      _migration ??= _migrateKeys().onError((Object error, StackTrace stack) {
        _migration = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<void> _migrateKeys() async {
    final repo = config.repo;
    await repo.open();
    try {
      final entries = await repo.getAllObjects();
      // Keep a current key when present. Otherwise reuse the freshest old copy.
      final legacy = <(CacheObject, String)>[];
      for (final entry in entries) {
        final key = _migratedKey(entry);
        if (key != entry.key) legacy.add((entry, key));
      }
      legacy.sort((a, b) => b.$1.validTill.compareTo(a.$1.validTill));
      for (final (entry, key) in legacy) {
        final file = await config.fileSystem.createFile(entry.relativePath);
        if (!await file.exists()) {
          await repo.delete(entry.id!);
          continue;
        }
        final existing = await repo.get(key);
        if (existing != null) {
          final saved = await config.fileSystem.createFile(
            existing.relativePath,
          );
          if (await saved.exists()) {
            if (existing.relativePath == entry.relativePath) {
              await repo.delete(entry.id!);
            } else {
              await store.removeCachedFile(entry);
            }
            continue;
          }
          await repo.delete(existing.id!);
        }

        await repo.insert(
          CacheObject(
            entry.url,
            key: key,
            relativePath: entry.relativePath,
            validTill: entry.validTill,
            eTag: entry.eTag,
            length: entry.length,
            touched: entry.touched,
          ),
          setTouchedToNow: false,
        );
        await repo.delete(entry.id!);
      }
    } finally {
      await repo.close();
    }
  }

  static String _migratedKey(CacheObject entry) {
    if (entry.key == entry.url) {
      return cacheKeyFor(url: entry.url, identity: entry.url);
    }
    if (entry.key.startsWith(_versionedPrefix)) return entry.key;
    try {
      final old = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(entry.key))),
      );
      if (old case [final String identity, final String? version, String _]) {
        return cacheKeyFor(
          url: entry.url,
          identity: identity,
          version: version == null ? null : ArtworkVersion(version),
        );
      }
    } on FormatException {
      // A plain URL or an already canonical Audius content path.
    }
    return entry.key;
  }

  /// Different albums can reference the same file. Explicit source versions
  /// still invalidate the downloaded and decoded image.
  static String cacheKeyFor({
    required String url,
    required String identity,
    ArtworkVersion? version,
  }) {
    final uri = Uri.parse(url).removeFragment();
    var source = uri.toString();
    if (identity.startsWith('audius:catalog:')) {
      if (uri.scheme == 'https' &&
          uri.hasAuthority &&
          _audiusCoverPath.hasMatch(uri.path)) {
        // Audius serves the same content ID and rendition from multiple nodes.
        source = 'audius:${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
      }
    }
    return version == null
        ? source
        : '$_versionedPrefix${jsonEncode([source, version.value])}';
  }

  static final _audiusCoverPath = RegExp(
    r'^/content/b[a-z2-7]+/[0-9]+x[0-9]+[.][a-zA-Z0-9]+$',
  );
}
