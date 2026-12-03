import 'dart:async';
import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'music_provider.dart';

/// Publishes the app's existing player to iOS Now Playing and Android MediaSession.
class MobileMediaSession extends BaseAudioHandler {
  static MobileMediaSession? initialize() {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.iOS &&
            defaultTargetPlatform != TargetPlatform.android)) {
      return null;
    }
    final session = MobileMediaSession();
    unawaited(session._connect());
    return session;
  }

  Future<void> _connect() async {
    try {
      await AudioService.init(
        builder: () => this,
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.deskbtm.musaic.playback',
          androidNotificationChannelName: 'Musaic',
          androidNotificationIcon: 'drawable/audio_service_play_arrow',
          androidStopForegroundOnPause: false,
        ),
      );
    } catch (error) {
      debugPrint(
        'Could not initialize lock screen playback: ${error.runtimeType}',
      );
    }
  }

  final _track = ValueNotifier<MusicReference?>(null);
  ValueListenable<MusicReference?> get track => _track;
  MusicProvider? _provider;
  Uri? _canvas;
  MusicReference? _dismissed;
  int _artworkGeneration = 0;

  static const _canvasCapacity = 3;
  static final _cache = CacheManager(
    Config(
      'musaicPlaybackCanvas',
      maxNrOfCacheObjects: _canvasCapacity,
      stalePeriod: const Duration(days: 1),
    ),
  );
  static Future<void> _artworkPending = Future.value();

  Future<Uri?> cacheArtwork(Uint8List bytes) {
    final generation = _artworkGeneration;
    return _serializeArtwork(() async {
      if (generation != _artworkGeneration) return null;
      // The OS caches artwork by URI. A changed frame gets a new URI, while
      // repeated captures of the same frame reuse the existing file.
      final digest = const DartSha256().hashSync(bytes).bytes;
      final key = 'canvas-${base64Url.encode(digest)}';
      final cached = await _cache.getFileFromCache(key);
      final file =
          cached?.file ??
          await _cache.putFile(key, bytes, fileExtension: 'png');
      if (cached == null) await _trimArtwork(key);
      return generation == _artworkGeneration ? file.uri : null;
    });
  }

  static Future<T> _serializeArtwork<T>(Future<T> Function() operation) {
    final task = _artworkPending.then((_) => operation());
    _artworkPending = task.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return task;
  }

  Future<void> _trimArtwork(String latestKey) async {
    final displayed = _canvas?.pathSegments.lastOrNull;
    final entries = await _cache.config.repo.getAllObjects();
    final otherEntries = entries
        .where(
          (entry) => entry.key != latestKey && entry.relativePath != displayed,
        )
        .toList();
    final retained = entries.length - otherEntries.length;
    otherEntries.sort((a, b) => b.touched!.compareTo(a.touched!));
    for (final entry in otherEntries.skip(_canvasCapacity - retained)) {
      await _cache.store.removeCachedFile(entry);
    }
  }

  Future<void> clearArtworkCache() async {
    _artworkGeneration++;
    _canvas = null;
    final item = mediaItem.value;
    if (item?.artUri != null) mediaItem.add(item!.copyWith(artUri: null));
    await _serializeArtwork(_cache.emptyCache);
  }

  void bind(MusicProvider? provider) {
    if (identical(provider, _provider)) return;
    clear();
    _canvas = null;
    _dismissed = null;
    _provider = provider;
  }

  void clear() {
    _track.value = null;
    if (mediaItem.value != null) mediaItem.add(null);
    if (playbackState.value.processingState != AudioProcessingState.idle) {
      playbackState.add(PlaybackState());
    }
  }

  void update(MusicPlayback state, {ProviderSong? song, ProviderAlbum? album}) {
    final ref = state.currentItem;
    final processing = switch (state.status) {
      MusicPlaybackStatus.loading => AudioProcessingState.loading,
      MusicPlaybackStatus.buffering => AudioProcessingState.buffering,
      MusicPlaybackStatus.ready ||
      MusicPlaybackStatus.paused ||
      MusicPlaybackStatus.playing => AudioProcessingState.ready,
      _ => AudioProcessingState.idle,
    };
    if (ref == null || processing == AudioProcessingState.idle) {
      clear();
      return;
    }
    if (_dismissed == ref && !state.isPlaying) return;
    _dismissed = null;
    final changed = _track.value != ref;
    final title = song?.title ?? album?.title ?? 'Musaic';
    final artist = song?.artist ?? album?.artist;
    final duration = state.duration ?? song?.duration;
    final previous = mediaItem.value;
    if (changed ||
        previous?.duration != duration ||
        previous?.title != title ||
        previous?.artist != artist ||
        previous?.album != album?.title) {
      mediaItem.add(
        MediaItem(
          id: '${ref.provider}/${ref.source.name}/${ref.id}',
          title: title,
          artist: artist,
          album: album?.title,
          duration: duration,
          artUri: _canvas,
        ),
      );
    }
    _track.value = ref;
    final current = playbackState.value;
    if (!changed &&
        current.playing == state.isPlaying &&
        current.processingState == processing &&
        (current.position - state.position).abs() <
            (state.isPlaying
                ? const Duration(seconds: 1)
                : const Duration(milliseconds: 1))) {
      return;
    }
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          state.isPlaying ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek},
        processingState: processing,
        playing: state.isPlaying,
        updatePosition: state.position,
      ),
    );
  }

  void setArtwork(MusicReference ref, Uri artwork) {
    final item = mediaItem.value;
    if (_track.value != ref || item == null || item.artUri == artwork) return;
    _canvas = artwork;
    mediaItem.add(item.copyWith(artUri: artwork));
  }

  @override
  Future<void> play() async => _provider?.resume();
  @override
  Future<void> pause() async => _provider?.pause();
  @override
  Future<void> seek(Duration position) async => _provider?.seek(position);
  @override
  Future<void> skipToNext() async => _provider?.next();
  @override
  Future<void> skipToPrevious() async => _provider?.previous();
  @override
  Future<void> stop() async {
    final provider = _provider;
    final ref = _track.value;
    if (ref == null) return;
    await provider?.pause();
    if (identical(provider, _provider) && _track.value == ref) {
      _dismissed = ref;
      clear();
    }
  }
}
