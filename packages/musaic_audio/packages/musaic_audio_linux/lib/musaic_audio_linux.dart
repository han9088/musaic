import 'dart:async';

import 'package:flutter/services.dart';
import 'package:musaic_audio_platform_interface/desktop_playlist.dart';
import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';

import 'src/audio_player_messages.g.dart';

class MusaicAudioLinux extends MusaicAudioPlatform implements PlayerEvents {
  MusaicAudioLinux({PlayerHost? host}) : _host = host ?? PlayerHost();
  final PlayerHost _host;
  final _players = <String, _LinuxPlayer>{};
  bool _listening = false;

  static void registerWith() {
    MusaicAudioPlatform.instance = MusaicAudioLinux();
  }

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    // Linux registers Dart plugins before the application's binding exists.
    if (!_listening) {
      PlayerEvents.setUp(this);
      _listening = true;
    }
    await _host.create(request.id);
    return _players[request.id] = _LinuxPlayer(request.id, _host);
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async {
    _players.remove(request.id)?.close();
    await _host.dispose(request.id);
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async {
    for (final player in _players.values) {
      player.close();
    }
    _players.clear();
    await _host.disposeAll();
    return DisposeAllPlayersResponse();
  }

  @override
  void update(
    String id,
    int generation,
    TrackState state,
    int positionUs,
    int bufferedUs,
    int? durationUs,
    String? error,
  ) {
    _players[id]
        ?.update(generation, state, positionUs, bufferedUs, durationUs, error);
  }
}

class _LinuxPlayer extends AudioPlayerPlatform with DesktopPlaylistPlayer {
  _LinuxPlayer(super.id, this.host);

  final PlayerHost host;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  DesktopPlaylist _queue = const DesktopPlaylist([], []);
  int? _index;
  int _generation = 0;
  Duration _position = Duration.zero;
  Duration _buffered = Duration.zero;
  Duration? _duration;
  DateTime _positionTime = DateTime.now();
  ProcessingStateMessage _state = ProcessingStateMessage.idle;
  LoopModeMessage _loop = LoopModeMessage.off;
  bool _shuffle = false;
  Completer<Duration?>? _load;
  Completer<void>? _play;

  void _emit(ProcessingStateMessage state,
      {String? error, bool retainPositionTime = false}) {
    if (!retainPositionTime) _positionTime = DateTime.now();
    _state = state;
    _events.add(
      PlaybackEventMessage(
        processingState: state,
        updateTime: _positionTime,
        updatePosition: _position,
        bufferedPosition: _buffered,
        duration: _duration,
        currentIndex: _index,
        icyMetadata: null,
        androidAudioSessionId: null,
        errorCode: error == null ? null : 1,
        errorMessage: error,
      ),
    );
  }

  void _interrupt() {
    ++_generation;
    _load?.completeError(
      PlatformException(code: 'abort', message: 'Load interrupted'),
    );
    _load = null;
  }

  void close() {
    _interrupt();
    _finishPlaying();
    _events.close();
  }

  void _finishPlaying() {
    _play?.complete();
    _play = null;
  }

  @override
  Future<LoadResponse> loadPlaylist(
    DesktopPlaylist playlist,
    LoadRequest request,
  ) async {
    _queue = playlist;
    return LoadResponse(
      duration: await _open(
        request.initialIndex ?? 0,
        request.initialPosition ?? Duration.zero,
      ),
    );
  }

  @override
  Future<void> updatePlaylist(DesktopPlaylist playlist) async {
    final oldIndex = _index;
    final previous = oldIndex == null ? null : _queue.items[oldIndex];
    _queue = playlist;
    final retained = previous == null ? -1 : playlist.items.indexOf(previous);
    if (retained >= 0) {
      if (_index != retained) {
        _index = retained;
        _emit(_state, retainPositionTime: true);
      }
    } else {
      await _open(oldIndex ?? 0, Duration.zero);
    }
  }

  Future<Duration?> _open(int index, Duration position) async {
    _interrupt();
    _position = position;
    _buffered = position;
    _duration = null;
    if (_queue.items.isEmpty) {
      _index = null;
      _emit(ProcessingStateMessage.completed);
      _finishPlaying();
      await host.clear(id);
      return null;
    }
    _index = index.clamp(0, _queue.items.length - 1);
    final source = _queue.items[_index!].source;
    final clip = source is ClippingAudioSourceMessage ? source : null;
    final item = clip?.child ?? source;
    _emit(ProcessingStateMessage.loading);
    if (item is! UriAudioSourceMessage) {
      const message = 'Linux playback requires a URI audio source.';
      _fail(message);
      await host.clear(id);
      throw PlatformException(code: '1', message: message);
    }
    final generation = _generation;
    final pending = _load = Completer<Duration?>();
    unawaited(
      host
          .open(
        id,
        generation,
        item.uri,
        item.headers ?? const {},
        clip?.start?.inMicroseconds ?? 0,
        clip?.end?.inMicroseconds,
        position.inMicroseconds,
      )
          .catchError((Object error) {
        if (generation == _generation) _fail(error.toString());
      }),
    );
    return pending.future;
  }

  void _fail(String message) {
    _emit(ProcessingStateMessage.idle, error: message);
    _load?.completeError(PlatformException(code: '1', message: message));
    _load = null;
    _finishPlaying();
  }

  void update(
    int generation,
    TrackState state,
    int positionUs,
    int bufferedUs,
    int? durationUs,
    String? error,
  ) {
    if (generation != _generation) return;
    _position = Duration(microseconds: positionUs);
    _buffered = Duration(microseconds: bufferedUs);
    _duration = durationUs == null ? null : Duration(microseconds: durationUs);
    switch (state) {
      case TrackState.ready:
        _emit(ProcessingStateMessage.ready);
        _load?.complete(_duration);
        _load = null;
      case TrackState.buffering:
        _emit(ProcessingStateMessage.buffering);
      case TrackState.failed:
        _fail(error ?? 'Audio playback failed');
      case TrackState.ended:
        _load?.complete(_duration);
        _load = null;
        final next = _nextIndex();
        if (next == null) {
          _emit(ProcessingStateMessage.completed);
          _finishPlaying();
        } else {
          // _open reports load failures on the playback event stream.
          unawaited(
            _open(next, Duration.zero)
                .then<void>((_) {}, onError: (Object _) {}),
          );
        }
    }
  }

  int? _nextIndex() {
    final index = _index;
    if (index == null || _queue.items.isEmpty) return null;
    if (_loop == LoopModeMessage.one) return index;
    final next = (_shuffle ? _queue.shuffleOrder.indexOf(index) : index) + 1;
    if (next == _queue.items.length && _loop != LoopModeMessage.all) {
      return null;
    }
    final offset = next % _queue.items.length;
    return _shuffle ? _queue.shuffleOrder[offset] : offset;
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    final pending = _play ??= Completer<void>();
    await host.setPlaying(id, true);
    if (_state == ProcessingStateMessage.completed) _finishPlaying();
    await pending.future;
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    await host.setPlaying(id, false);
    _finishPlaying();
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    final position = request.position ?? Duration.zero;
    if (request.index != null && request.index != _index) {
      await _open(request.index!, position);
    } else if (_index != null) {
      await host.seek(id, position.inMicroseconds);
    }
    return SeekResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async {
    await host.setVolume(id, request.volume);
    return SetVolumeResponse();
  }

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async {
    await host.setSpeed(id, request.speed);
    return SetSpeedResponse();
  }

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async {
    if (request.pitch != 1) {
      throw UnsupportedError('Independent pitch is unavailable on Linux.');
    }
    return SetPitchResponse();
  }

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
      SetSkipSilenceRequest request) async {
    if (request.enabled) {
      throw UnsupportedError('Skipping silence is unavailable on Linux.');
    }
    return SetSkipSilenceResponse();
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    _loop = request.loopMode;
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async {
    _shuffle = request.shuffleMode == ShuffleModeMessage.all;
    return SetShuffleModeResponse();
  }

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
      setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async =>
          SetAutomaticallyWaitsToMinimizeStallingResponse();

  @override
  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
      setCanUseNetworkResourcesForLiveStreamingWhilePaused(
    SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest request,
  ) async =>
          SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse();

  @override
  Future<SetAllowsExternalPlaybackResponse> setAllowsExternalPlayback(
    SetAllowsExternalPlaybackRequest request,
  ) async =>
      SetAllowsExternalPlaybackResponse();

  @override
  Future<SetPreferredPeakBitRateResponse> setPreferredPeakBitRate(
    SetPreferredPeakBitRateRequest request,
  ) async =>
      SetPreferredPeakBitRateResponse();
}
