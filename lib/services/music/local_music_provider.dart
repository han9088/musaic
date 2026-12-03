// 文件职责：音乐源、媒体库、播放及切换流程。

import 'dart:async';

import 'package:musaic_audio/musaic_audio.dart' show AudioPlayer;

import 'directory_catalog.dart';
import 'directory_music_library.dart';
import 'local_music_library.dart';
import 'music_provider.dart';
import 'musaic_music_queue.dart';

/// 封装或定义本地音乐提供器相关类型与行为，负责音乐源、媒体库、播放及切换流程。
final class LocalMusicProvider implements RestorableMusicQueue {
  LocalMusicProvider({
    LocalMusicLibrary? library,
    this._directories,
    this._createPlayer,
  }) : _systemLibrary = library ?? LocalMusicLibrary(),
       _initialized = false;

  LocalMusicProvider.folderOnly(
    DirectoryMusicLibrary directories, {
    this._createPlayer,
  }) : _systemLibrary = null,
       _directories = directories,
       _initialized = true;

  final LocalMusicLibrary? _systemLibrary;
  LocalMusicLibrary get _library => _systemLibrary!;
  final DirectoryMusicLibrary? _directories;
  bool get systemLibraryEnabled => _systemLibrary != null;
  Future<void>? _scan;
  bool _loaded = false;
  final AudioPlayer Function()? _createPlayer;
  late final _player = MusaicMusicQueue(
    _openNativeSource,
    createPlayer: _createPlayer,
  );
  Future<void> _pending = Future.value();
  Future<void>? _initializing;
  Future<void>? _disposing;
  bool _initialized;
  bool _disposed = false;
  @override
  /// 执行当前模块中的id操作，用于音乐源、媒体库、播放及切换流程。
  String get id => LocalMusicLibrary.providerId;

  String? filePath(MusicReference reference) =>
      _systemLibrary?.filePath(reference);

  @override
  Future<void> initialize() {
    if (_disposed) {
      return Future.error(StateError('Local provider is disposed'));
    }
    if (_initialized) return Future.value();
    return _initializing ??= _initialize();
  }

  /// 执行当前模块中的initialize操作，用于音乐源、媒体库、播放及切换流程。
  Future<void> _initialize() async {
    try {
      await _library.authorizationStatus();
      if (_disposed) throw StateError('Local provider is disposed');
      _initialized = true;
    } finally {
      _initializing = null;
    }
  }

  void _requireReady() {
    if (_disposed || !_initialized) {
      throw StateError(
        _disposed ? 'Local provider is disposed' : 'Call initialize first',
      );
    }
  }

  @override
  Future<MusicAccess> authorizationStatus() async {
    _requireReady();
    return systemLibraryEnabled
        ? _library.authorizationStatus()
        : MusicAccess.authorized;
  }

  @override
  Future<MusicAccess> requestAuthorization() async {
    _requireReady();
    return systemLibraryEnabled
        ? _library.authorizationStatus(request: true)
        : MusicAccess.authorized;
  }

  Future<void> _ensureLibrary() async {
    _requireReady();
    if (!systemLibraryEnabled) {
      throw StateError('System music library is not selected');
    }
    final access = await _library.authorizationStatus();
    _requireReady();
    if (access != MusicAccess.authorized) {
      _library.clear();
      _loaded = false;
      throw StateError('System music library access: ${access.name}');
    }
    if (_loaded) return;
    await (_scan ??= _load());
    _requireReady();
  }

  Future<List<ProviderAlbum>> _availableAlbums() async {
    _requireReady();
    if (!systemLibraryEnabled) return _directories!.albums.value;
    await _ensureLibrary();
    return _library.albums;
  }

  /// 读取并恢复所需数据或资源，用于音乐源、媒体库、播放及切换流程。
  Future<void> _load() async {
    try {
      await _library.scan();
      _loaded = true;
    } finally {
      _scan = null;
    }
  }

  /// Call after external library changes; no automatic background scanning.
  Future<void> refreshLibrary() => _command(() async {
    _loaded = false;
    await _ensureLibrary();
  });

  @override
  Future<MusicFeatures> capabilities() async {
    _requireReady();
    final access = await authorizationStatus();
    final feature = (
      supported: access == MusicAccess.authorized,
      reason: access == MusicAccess.authorized
          ? 'available'
          : access == MusicAccess.unavailable
          ? 'unsupportedOnPlatform'
          : 'authorizationRequired',
      detail: null as String?,
    );
    return (playback: feature, library: feature, queue: feature, seek: feature);
  }

  @override
  Future<List<ProviderAlbum>> searchAlbums(
    String query, {
    int limit = 25,
  }) async {
    final albums = await _availableAlbums();
    RangeError.checkValueInInterval(limit, 1, 100, 'limit');
    final term = query.trim().toLowerCase();
    if (term.isEmpty) throw ArgumentError.value(query, 'query');
    return List.unmodifiable(
      albums
          .where((album) => album.title.toLowerCase().contains(term))
          .take(limit),
    );
  }

  @override
  Future<MusicPage<ProviderAlbum>> libraryAlbums({
    int limit = 25,
    String? cursor,
  }) async {
    final albums = await _availableAlbums();
    RangeError.checkValueInInterval(limit, 1, 100, 'limit');
    final offset = cursor == null ? 0 : int.tryParse(cursor);
    if (offset == null || offset < 0 || offset > albums.length) {
      throw ArgumentError.value(cursor, 'cursor');
    }
    final items = List<ProviderAlbum>.unmodifiable(
      albums.skip(offset).take(limit),
    );
    final end = offset + items.length;
    return (items: items, nextCursor: end < albums.length ? '$end' : null);
  }

  @override
  Future<ProviderAlbum> album(MusicReference reference) async {
    _requireReady();
    if (reference.provider == directoryMusicProviderId) {
      return _directoryAlbum(reference);
    }
    await _ensureLibrary();
    return _library.album(reference);
  }

  ProviderAlbum _directoryAlbum(MusicReference reference) {
    for (final album in _directories?.albums.value ?? const <ProviderAlbum>[]) {
      if (album.reference == reference) return album;
    }
    throw ArgumentError.value(reference, 'reference', 'Unknown folder album');
  }

  Iterable<MusicReference> _resolve(MusicReference reference) {
    if (reference.provider != directoryMusicProviderId) {
      return _library.resolve(reference).map((song) => song.reference);
    }
    if (reference.kind == MusicKind.album) {
      return _directoryAlbum(reference).tracks!
          .where((song) => song.playable)
          .map((song) => song.reference);
    }
    if (reference.kind != MusicKind.song ||
        reference.source != MusicSource.library ||
        reference.storefront != null ||
        _directories?.track(reference.id) == null) {
      throw ArgumentError.value(reference, 'reference', 'Unknown folder track');
    }
    return [reference];
  }

  @override
  Future<List<MusicAnimatedArtwork>> animatedArtwork(
    MusicReference reference,
  ) async {
    await album(reference);
    return const [];
  }

  @override
  /// 执行当前模块中的播放操作，用于音乐源、媒体库、播放及切换流程。
  Stream<MusicPlayback> get playback => _player.playback;

  Future<void> _command(
    Future<void> Function() action, {
    bool interrupt = false,
  }) {
    if (interrupt) _player.interruptLoad();
    final task = _pending.then((_) async {
      _requireReady();
      try {
        await action();
      } catch (error) {
        _player.reportError(error);
        rethrow;
      }
    });
    _pending = task.then<void>((_) {}, onError: (Object _) {});
    return task;
  }

  Future<MusicQueueSource> _openNativeSource(MusicReference reference) async {
    final grant = reference.provider == directoryMusicProviderId
        ? await _directories!.openPlayback(reference)
        : await _library.openPlayback(reference);
    if (grant != null) return (uri: grant.uri, close: grant.close);
    return (uri: Uri.parse(_library.source(reference)), close: null);
  }

  @override
  List<MusicReference> get sessionQueue => _player.sessionQueue;

  @override
  int get sessionIndex => _player.sessionIndex;

  @override
  Future<void> restoreQueue(
    List<MusicReference> songs, {
    required int index,
    required Duration position,
    required bool autoplay,
  }) => _play(songs, index, position: position, autoplay: autoplay);

  @override
  Future<void> play(List<MusicReference> items, {int startIndex = 0}) =>
      _play(items, startIndex);

  Future<void> _play(
    List<MusicReference> items,
    int startIndex, {
    Duration? position,
    bool autoplay = true,
  }) {
    final snapshot = List<MusicReference>.of(items);
    return _command(() async {
      RangeError.checkValidIndex(startIndex, snapshot, 'startIndex');
      if (snapshot.any((item) => item.provider != directoryMusicProviderId)) {
        await _ensureLibrary();
      }
      final songs = <MusicReference>[];
      var first = 0;
      for (final (index, item) in snapshot.indexed) {
        if (index == startIndex) first = songs.length;
        songs.addAll(_resolve(item));
      }
      if (songs.isEmpty) throw ArgumentError('Empty local queue');
      if (position == null) {
        await _player.play(songs, first);
      } else {
        await _player.restore(
          songs,
          first,
          position: position,
          autoplay: autoplay,
        );
      }
    }, interrupt: true);
  }

  @override
  Future<void> resume() => _command(_player.resume);

  @override
  Future<void> pause() => _command(_player.pause, interrupt: true);

  @override
  Future<void> seek(Duration position) =>
      _command(() => _player.seek(position));

  @override
  Future<void> next() => _command(_player.next, interrupt: _player.hasNext);

  @override
  Future<void> previous() =>
      _command(_player.previous, interrupt: _player.hasPrevious);

  @override
  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    _disposed = true;
    try {
      await _initializing;
    } catch (_) {
      /* Initialization reports its failure. */
    }
    _player.interruptLoad();
    await _pending;
    try {
      await _scan;
    } catch (_) {
      /* Caller receives scan failures. */
    }
    _systemLibrary?.clear();
    await _player.dispose();
  }
}
