import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:musaic_extension_api/playlist.dart';
import 'package:musaic_extension_api/music.dart';
import 'package:signals_flutter/signals_flutter.dart';

import 'music_source_storage.dart';

/// Persisted display metadata. Source-owned JSON and the playing queue have
/// independent lifecycles.
final class PublishedCover {
  const PublishedCover(this.item, this.asset);
  final PlaylistItem item;
  final String asset;
}

final class MusicSourceCanvases {
  MusicSourceCanvases({this.openStorage = openMusicSourceStorage});
  static final instance = MusicSourceCanvases();
  final MusicSourceStorage Function(MusicSourceStorageScope) openStorage;
  final _sources = <String, StoredSourceCanvas>{};

  StoredSourceCanvas forSource(MusicSourceStorageScope scope) =>
      _sources.putIfAbsent(
        scope.identifier,
        () => StoredSourceCanvas._(scope, openStorage(scope.canvas)),
      );

  Future<Uint8List?> readArtwork(Uri uri) async {
    if (uri.scheme != 'source-cover' || uri.pathSegments.length != 2) {
      return null;
    }
    final id = uri.pathSegments.first;
    final scope = switch (uri.host) {
      'extension' => MusicSourceStorageScope.extension(id),
      'builtin' => MusicSourceStorageScope.builtIn(id),
      _ => null,
    };
    final digest = uri.pathSegments.last;
    if (scope == null || !RegExp(r'^[a-zA-Z0-9_-]{43}=$').hasMatch(digest)) {
      return null;
    }
    final value = await openStorage(scope.canvas).read(digest);
    return value is String ? base64Decode(value) : null;
  }
}

final class StoredSourceCanvas implements MusicSourcePlaylist {
  StoredSourceCanvas._(this.scope, this._storage);
  final MusicSourceStorageScope scope;
  final MusicSourceStorage _storage;
  final _items = signal<List<PublishedCover>?>(null);
  ReadonlySignal<List<PublishedCover>?> get items => _items;
  Future<void>? _loading;
  Future<void> _pending = Future.value();

  Future<void> load() => _loading ??= _load().onError((error, stack) {
    _loading = null;
    Error.throwWithStackTrace(error!, stack);
  });

  Future<void> _load() async {
    final rows = await _storage.read('items') as List? ?? const [];
    _items.value = List.unmodifiable([
      for (final row in rows)
        PublishedCover(
          PlaylistItem.fromWire(scope.sourceId, row),
          row['asset'] as String,
        ),
    ]);
  }

  String displayId(ResourceId ref) =>
      'canvas:${jsonEncode([scope.identifier, ref.kind.name, ref.id])}';

  // Built-in providers may display their own trusted remote artwork. The
  // extension host fetches artwork under its network grants and supplies bytes.
  @override
  Future<void> publish(
    PlaylistItem item, {
    String? artworkUrl,
    String? artworkBase64,
  }) async {
    if (artworkUrl != null &&
        Uri.tryParse(artworkUrl)?.isScheme('https') != true) {
      throw const FormatException('Expected HTTPS artwork');
    }
    if (artworkBase64 != null && artworkUrl != null) {
      throw const FormatException('Expected one artwork source');
    }
    final bytes = artworkBase64 == null ? null : base64Decode(artworkBase64);
    if (bytes != null &&
        (bytes.isEmpty || bytes.length > PlaylistItem.maxArtworkBytes)) {
      throw const FormatException('Invalid artwork size');
    }
    await _update(item.ref, item: item, asset: artworkUrl, image: bytes);
  }

  Future<void> publishWithArtwork(
    PlaylistItem item,
    Uint8List? bytes, {
    void Function()? checkSession,
  }) => _update(item.ref, item: item, image: bytes, checkSession: checkSession);

  @override
  Future<void> remove(ResourceId ref, {void Function()? checkSession}) =>
      _update(ref, checkSession: checkSession);

  Future<String> _saveImage(
    Uint8List image,
    List<PublishedCover> existing,
  ) async {
    final digest = base64Url.encode((await Sha256().hash(image)).bytes);
    final asset = Uri(
      scheme: 'source-cover',
      host: scope.isExtension ? 'extension' : 'builtin',
      pathSegments: [scope.sourceId, digest],
    ).toString();
    if (!existing.any((entry) => entry.asset == asset)) {
      await _storage.write(digest, base64Encode(image));
    }
    return asset;
  }

  Future<void> _discardUnused(
    String? asset,
    List<PublishedCover> retained,
  ) async {
    if (asset != null &&
        asset.startsWith('source-cover:') &&
        !retained.any((entry) => entry.asset == asset)) {
      await _storage.remove(Uri.parse(asset).pathSegments.last);
    }
  }

  Future<void> _update(
    ResourceId ref, {
    PlaylistItem? item,
    String? asset,
    Uint8List? image,
    void Function()? checkSession,
  }) {
    PlaylistItem.readRef(scope.sourceId, ref.toWire());
    if (item != null) PlaylistItem.fromWire(scope.sourceId, item.toWire());
    final operation = _pending.then((_) async {
      await load();
      checkSession?.call();
      final existing = _items.peek()!;
      final entries = existing.toList();
      final index = entries.indexWhere(
        (e) => e.item.ref.kind == ref.kind && e.item.ref.id == ref.id,
      );
      final previous = index < 0 ? null : entries[index];
      if (item == null) {
        if (previous == null) return;
        entries.removeAt(index);
      } else {
        if (image != null) asset = await _saveImage(image, existing);
        final cover = PublishedCover(item, asset ?? 'local:${displayId(ref)}');
        if (previous?.asset == cover.asset &&
            previous?.item.title == item.title &&
            previous?.item.artist == item.artist) {
          return;
        }
        if (index < 0) {
          entries.add(cover);
        } else {
          entries[index] = cover;
        }
      }
      try {
        checkSession?.call();
        await _storage.write('items', [
          for (final entry in entries)
            {...entry.item.toWire(), 'asset': entry.asset},
        ]);
      } catch (_) {
        await _discardUnused(asset, existing);
        rethrow;
      }
      _items.value = List.unmodifiable(entries);
      await _discardUnused(previous?.asset, entries);
    });
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }
}
