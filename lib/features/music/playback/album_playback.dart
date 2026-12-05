// 文件职责：音乐源、媒体库、播放及切换流程。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../../../services/diagnostics/diagnostic_log.dart';
import '../../../services/music/audius_music_provider.dart';
import '../../../services/music/demo_music_provider.dart';
import '../../../services/music/directory_catalog.dart';
import '../../../services/music/music_provider.dart';
import '../../../services/music/mobile_media_session.dart';
import '../catalog/album_catalog_mapper.dart';

/// 封装或定义专辑播放相关类型与行为，负责音乐源、媒体库、播放及切换流程。
class AlbumPlayback extends ChangeNotifier {
  AlbumPlayback({this._mediaSession});

  final MobileMediaSession? _mediaSession;
  static const _loadingIndicatorDelay = Duration(seconds: 1);

  String? asset;
  String? title;
  bool playing = false;
  VoidCallback? onError;
  VoidCallback? onCheckpointChanged;
  MusicProvider? _provider;
  StreamSubscription<MusicPlayback>? _subscription;
  Map<String, ProviderAlbum> _albums = {};
  Map<MusicReference, ({ProviderAlbum album, ProviderSong song})> _tracks = {};
  ProviderAlbum? _playingAudiusAlbum;
  Map<MusicReference, ProviderSong> _playingAudiusTracks = const {};
  final _timeline = ValueNotifier<MusicPlayback?>(null);
  final _sampleAge = Stopwatch();

  // Used when a view opens between two native position reports.
  Duration get elapsedSincePositionReport => _sampleAge.elapsed;
  ValueListenable<MusicPlayback?> get timeline => _timeline;
  MusicPlayback? get _playbackState => _timeline.value;
  ProviderSong? _currentSong;
  String? _albumArtist;
  bool _busy = false;
  bool _mock = true;
  Timer? _loadingIndicatorTimer;
  bool _showLoadingIndicator = false;

  /// 判断当前状态是否满足指定条件，用于音乐源、媒体库、播放及切换流程。
  bool get supportsPlayback => _mock || _provider != null;

  int _generation = 0;

  String? get currentTitle => _currentSong?.title ?? title;
  MusicPlaybackStatus? get status => _playbackState?.status;
  MusicReference? get currentTrack => _playbackState?.currentItem;
  MusicReference? get currentAudiusAlbum {
    final reference = _playingAudiusAlbum?.reference;
    return reference?.kind == MusicKind.album ? reference : null;
  }

  String? get currentAlbumId {
    final album = _currentTrackAlbum;
    return album == null ? null : albumCatalogId(album);
  }

  String? get currentCanvasAlbumId {
    final album = _currentTrackAlbum;
    if (album == null) return null;
    return _provider is DemoMusicProvider
        ? album.reference.id
        : albumCatalogId(album);
  }

  ProviderAlbum? get _currentTrackAlbum {
    final track = _provider is AudiusMusicProvider
        ? _audiusTrack(currentTrack)
        : _tracks[currentTrack];
    return track?.album;
  }

  bool get buffering => _playbackState?.isBuffering ?? false;
  bool get isLoading => switch (_playbackState?.status) {
    MusicPlaybackStatus.loading || MusicPlaybackStatus.buffering => true,
    MusicPlaybackStatus.completed || MusicPlaybackStatus.error => false,
    // Some providers report buffering separately from the transport status.
    _ => buffering,
  };
  bool get showLoadingIndicator => _showLoadingIndicator;

  Duration? get currentPosition {
    final state = _playbackState;
    return state?.currentItem == null ? null : state?.position;
  }

  Duration? get currentDuration =>
      _playbackState?.duration ?? _currentSong?.duration;

  bool get queueEnded =>
      _playbackState?.status == MusicPlaybackStatus.completed;

  PlaybackCheckpoint? get checkpoint {
    final provider = _provider;
    final state = _playbackState;
    final track = state?.currentItem;
    if (provider == null ||
        provider is! RestorableMusicQueue ||
        state == null ||
        track == null ||
        (!state.isPlaying && state.status != MusicPlaybackStatus.paused)) {
      return null;
    }
    final queue = provider.sessionQueue;
    final index = provider.sessionIndex;
    if (index < 0 || index >= queue.length || queue[index] != track) {
      return null;
    }
    return (
      provider: provider.id,
      queue: queue,
      index: index,
      track: track,
      position: state.position,
      playing: state.isPlaying,
      collection: _playingAudiusAlbum,
    );
  }

  Future<void> restore(PlaybackCheckpoint saved) async {
    final provider = _provider;
    final generation = _generation;
    if (provider is AudiusMusicProvider) {
      await SchedulerBinding.instance.endOfFrame;
    }
    if (generation != _generation ||
        provider == null ||
        provider is! RestorableMusicQueue ||
        saved.provider != provider.id ||
        currentTrack != null ||
        _busy) {
      return;
    }
    final queue = provider is AudiusMusicProvider
        ? saved.queue
        : saved.queue.where(_tracks.containsKey).toList();
    final index = provider is AudiusMusicProvider
        ? saved.index
        : saved.queue.take(saved.index).where(_tracks.containsKey).length;
    if (index < 0 || index >= queue.length || queue[index] != saved.track) {
      return;
    }
    _busy = true;
    try {
      if (provider is AudiusMusicProvider && saved.collection != null) {
        var collection = saved.collection!;
        for (final album in _albums.values) {
          if (album.reference == collection.reference) {
            collection = (
              reference: collection.reference,
              title: album.title,
              artist: album.artist,
              artworkUrl: album.artworkUrl,
              trackCount: collection.trackCount,
              tracks: collection.tracks,
            );
            break;
          }
        }
        _playAudiusAlbum(collection);
      }
      await provider.restoreQueue(
        queue,
        index: index,
        position: saved.position,
        // Reloading a browser tab has no user gesture to authorize audio.
        autoplay: saved.playing && !kIsWeb,
      );
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.playbackCommandFailed,
        error: error,
        stack: stack,
      );
    } finally {
      if (generation == _generation) _busy = false;
    }
  }

  String? get currentArtist {
    final name = (_currentSong?.artist ?? _albumArtist)?.trim();
    return switch (name?.toLowerCase()) {
      '' || 'unknown' || '<unknown>' || 'unknown artist' => null,
      _ => name,
    };
  }

  /// 判断当前状态是否满足指定条件，用于音乐源、媒体库、播放及切换流程。
  bool isPlaying(String asset, String title) =>
      this.asset == asset && this.title == title && playing;

  bool showsAlbumLoading(String asset, String title) =>
      showLoadingIndicator &&
      ((this.asset == asset && this.title == title) ||
          (currentTrack != null && _albums[asset]?.reference == currentTrack));

  bool canPlayTrack(ProviderSong track, {String? albumAsset}) {
    if (_provider == null || !track.playable) return false;
    if (_provider is AudiusMusicProvider && albumAsset != null) {
      return _albums[albumAsset]?.tracks?.any(
            (song) => song.reference == track.reference && song.playable,
          ) ??
          false;
    }
    return _tracks.containsKey(track.reference);
  }

  bool isCurrentAlbumTrack(ProviderSong track, String albumAsset) =>
      currentTrack == track.reference &&
      (_provider is! AudiusMusicProvider || asset == albumAsset);

  /// Only remote albums need an on-demand track list.
  Future<List<ProviderSong>>? loadAlbumTracks(String asset) {
    final album = _albums[asset];
    final provider = _provider;
    if (provider is! AudiusMusicProvider || album == null) return null;
    if (album.tracks case final tracks?) return Future.value(tracks);
    return _loadAudiusAlbum(provider, album).then((album) => album.tracks!);
  }

  Future<ProviderAlbum> _loadAudiusAlbum(
    AudiusMusicProvider provider,
    ProviderAlbum album,
  ) async {
    if (album.tracks != null) return album;
    final generation = _generation;
    final detail = await provider.catalogCollection(album);
    if (generation != _generation) {
      throw StateError('Music source changed while loading tracks.');
    }
    _albums[albumArtworkSource(album)] = detail;
    return detail;
  }

  void _playAudiusAlbum(ProviderAlbum album) {
    _playingAudiusAlbum = album;
    _playingAudiusTracks = {
      for (final track in album.tracks!) track.reference: track,
    };
  }

  ({ProviderAlbum album, ProviderSong song})? _audiusTrack(
    MusicReference? reference,
  ) {
    final album = _playingAudiusAlbum;
    final song = _playingAudiusTracks[reference];
    return album != null && song != null ? (album: album, song: song) : null;
  }

  /// 执行当前模块中的bind操作，用于音乐源、媒体库、播放及切换流程。
  void bind(MusicProvider? provider, List<ProviderAlbum>? albums) {
    _albums = {
      for (final album in albums ?? <ProviderAlbum>[])
        albumArtworkSource(album): album,
    };
    _tracks = {
      for (final album in albums ?? <ProviderAlbum>[])
        for (final song in album.tracks ?? <ProviderSong>[])
          song.reference: (album: album, song: song),
    };
    // A catalog refresh does not replace a provider's active queue.
    if (provider != null && identical(provider, _provider)) {
      return;
    }
    _generation++;
    final generation = _generation;
    unawaited(_subscription?.cancel());
    _resetLoadingIndicator();
    _provider = provider;
    _mediaSession?.bind(provider);
    _mock = provider == null && albums == null;
    asset = null;
    title = null;
    _playingAudiusAlbum = null;
    _playingAudiusTracks = const {};
    _timeline.value = null;
    _currentSong = null;
    _albumArtist = null;
    playing = false;
    _busy = false;
    _subscription = provider?.playback.listen(
      (state) {
        if (generation != _generation) return;
        final trackChanged = currentTrack != state.currentItem;
        final bufferingChanged = buffering != state.isBuffering;
        final wasLoading = isLoading;
        final previous = _playbackState;
        // Keep the seek position current without rebuilding on position ticks.
        _sampleAge
          ..reset()
          ..start();
        _timeline.value = state;
        if (trackChanged ||
            previous?.isPlaying != state.isPlaying ||
            (previous?.status != state.status && queueEnded) ||
            (state.status == MusicPlaybackStatus.paused &&
                (previous?.status != state.status ||
                    previous?.position != state.position)) ||
            (previous != null &&
                (previous.position - state.position).abs() >=
                    const Duration(seconds: 3))) {
          onCheckpointChanged?.call();
        }
        final loading = isLoading;
        if (loading != wasLoading) {
          if (loading) {
            _loadingIndicatorTimer = Timer(_loadingIndicatorDelay, () {
              _showLoadingIndicator = true;
              notifyListeners();
            });
          } else {
            _resetLoadingIndicator();
          }
        }
        final track = provider is AudiusMusicProvider
            ? _audiusTrack(state.currentItem)
            : _tracks[state.currentItem];
        _mediaSession?.update(state, song: track?.song, album: track?.album);
        if ((provider is AudiusMusicProvider ||
                provider is DemoMusicProvider) &&
            state.status == MusicPlaybackStatus.error &&
            !_busy) {
          onError?.call();
        }
        if (!trackChanged &&
            !bufferingChanged &&
            wasLoading == loading &&
            _currentSong == track?.song &&
            playing == state.isPlaying) {
          return;
        }
        _currentSong = track?.song;
        if (track case (:final album, song: _)) {
          asset = albumArtworkSource(album);
          title = album.title;
          _albumArtist = album.artist;
        } else {
          asset = null;
          title = null;
          _albumArtist = null;
        }
        playing = state.isPlaying;
        notifyListeners();
      },
      onError: (Object error, StackTrace stack) {
        if (generation != _generation) return;
        diagnosticLog.record(
          DiagnosticEvent.playbackStreamFailed,
          error: error,
          stack: stack,
        );
        _timeline.value = null;
        _mediaSession?.clear();
        playing = false;
        _resetLoadingIndicator();
        notifyListeners();
        onError?.call();
      },
    );
    notifyListeners();
  }

  void _resetLoadingIndicator() {
    _loadingIndicatorTimer?.cancel();
    _loadingIndicatorTimer = null;
    _showLoadingIndicator = false;
  }

  /// 应用选择并更新对应状态，用于音乐源、媒体库、播放及切换流程。
  void toggle(String asset, String title, {String? artist}) {
    if (!supportsPlayback) return;
    if (_provider == null) {
      playing = !isPlaying(asset, title);
      this.asset = asset;
      this.title = title;
      _albumArtist = artist;
      notifyListeners();
      return;
    }
    final operation = isPlaying(asset, title)
        ? DiagnosticOperation.pause
        : this.asset == asset
        ? DiagnosticOperation.resume
        : DiagnosticOperation.playAlbum;
    unawaited(
      _runProviderCommand(operation, (provider) async {
        if (operation == DiagnosticOperation.pause) {
          await provider.pause();
          diagnosticLog.record(DiagnosticEvent.playbackPaused);
        } else if (operation == DiagnosticOperation.resume) {
          await provider.resume();
          diagnosticLog.record(DiagnosticEvent.playbackResumed);
        } else {
          final album = _albums[asset];
          if (album == null) throw StateError('Unknown album');
          List<ProviderSong>? artistTracks;
          if (provider is AudiusMusicProvider) {
            final detail = await _loadAudiusAlbum(provider, album);
            if (!detail.tracks!.any((track) => track.playable)) {
              throw StateError('Audius album has no playable tracks.');
            }
            _playAudiusAlbum(detail);
            if (album.reference.kind == MusicKind.artist) {
              artistTracks = detail.tracks;
            }
          }
          // Use the visible tracks after merging and deduplicating local music.
          final tracks =
              artistTracks ??
              (album.reference.provider == directoryMusicProviderId
                  ? album.tracks
                  : null);
          final items = tracks != null
              ? [
                  for (final track in tracks)
                    if (track.playable) track.reference,
                ]
              : [album.reference];
          await provider.play(items);
          diagnosticLog.record(DiagnosticEvent.playbackStarted);
        }
      }),
    );
  }

  void toggleCurrent() {
    final currentAsset = asset;
    final currentAlbum = title;
    if (currentAsset != null && currentAlbum != null) {
      toggle(currentAsset, currentAlbum, artist: _albumArtist);
    }
  }

  Future<void> playAudiusCollection(
    ProviderAlbum album, {
    int startIndex = 0,
  }) => _runProviderCommand(DiagnosticOperation.playAlbum, (provider) async {
    if (provider is! AudiusMusicProvider) return;
    final detail = album.tracks != null
        ? album
        : album.reference.kind == MusicKind.playlist
        ? await provider.playlist(album.reference)
        : await provider.catalogCollection(album);
    if (!identical(provider, _provider)) return;
    final tracks = detail.tracks!;
    final playable = [
      for (final track in tracks)
        if (track.playable) track.reference,
    ];
    if (playable.isEmpty) {
      throw StateError('Audius collection has no playable tracks.');
    }
    final first = tracks
        .take(startIndex)
        .where((track) => track.playable)
        .length;
    _playAudiusAlbum(detail);
    await provider.play(playable, startIndex: first);
  });

  Future<void> playAudiusFavorites(
    List<ProviderSong> tracks,
    int index,
    String title,
  ) => playAudiusCollection((
    reference: (
      provider: AudiusMusicProvider.providerId,
      id: 'favorite-tracks',
      kind: MusicKind.playlist,
      source: MusicSource.library,
      storefront: null,
    ),
    title: title,
    artist: null,
    artworkUrl: tracks[index].artworkUrl,
    trackCount: tracks.length,
    tracks: tracks,
  ), startIndex: index);

  void playTrack(List<ProviderSong> tracks, int index, {String? albumAsset}) {
    if (!canPlayTrack(tracks[index], albumAsset: albumAsset)) return;
    unawaited(
      _runProviderCommand(DiagnosticOperation.playTrack, (provider) async {
        final audiusAlbum = provider is AudiusMusicProvider
            ? _albums[albumAsset]
            : null;
        final songs = audiusAlbum?.tracks ?? tracks;
        final position = identical(songs, tracks)
            ? index
            : songs.indexWhere(
                (song) => song.reference == tracks[index].reference,
              );
        if (position < 0) return;
        final queue = <MusicReference>[];
        var startIndex = 0;
        for (final (i, track) in songs.indexed) {
          if (i == position) startIndex = queue.length;
          if (audiusAlbum == null ? canPlayTrack(track) : track.playable) {
            queue.add(track.reference);
          }
        }
        if (audiusAlbum != null) _playAudiusAlbum(audiusAlbum);
        await provider.play(queue, startIndex: startIndex);
        diagnosticLog.record(DiagnosticEvent.playbackStarted);
      }),
    );
  }

  void skip({required bool forward}) {
    if (currentTrack == null) return;
    unawaited(
      _runProviderCommand(
        forward ? DiagnosticOperation.next : DiagnosticOperation.previous,
        (provider) async {
          await (forward ? provider.next() : provider.previous());
          diagnosticLog.record(
            forward
                ? DiagnosticEvent.playbackNext
                : DiagnosticEvent.playbackPrevious,
          );
        },
      ),
    );
  }

  void seekStep({required bool forward}) {
    final state = _playbackState;
    if (state == null ||
        state.currentItem == null ||
        state.status == MusicPlaybackStatus.error) {
      return;
    }
    final duration = currentDuration;
    var target = state.position + Duration(seconds: forward ? 5 : -5);
    if (target.isNegative) target = Duration.zero;
    if (duration != null && target > duration) target = duration;
    if (target == state.position) return;
    unawaited(
      _runProviderCommand(
        DiagnosticOperation.seek,
        (provider) => provider.seek(target),
        failure: DiagnosticEvent.playbackSeekFailed,
      ),
    );
  }

  Future<void> _runProviderCommand(
    DiagnosticOperation operation,
    Future<void> Function(MusicProvider provider) command, {
    DiagnosticEvent failure = DiagnosticEvent.playbackCommandFailed,
  }) async {
    final provider = _provider;
    if (provider == null || _busy) return;
    final generation = _generation;
    _busy = true;
    try {
      await command(provider);
    } catch (error, stack) {
      diagnosticLog.record(
        failure,
        operation: operation,
        error: error,
        stack: stack,
      );
      if (generation == _generation) onError?.call();
    } finally {
      if (generation == _generation) _busy = false;
    }
  }

  @override
  void dispose() {
    _timeline.dispose();
    _mediaSession?.bind(null);
    _generation++;
    _resetLoadingIndicator();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
