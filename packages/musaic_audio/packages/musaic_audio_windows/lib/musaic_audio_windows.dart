import 'dart:async';
import 'dart:typed_data' show Int64List;

import 'package:flutter/services.dart';
import 'package:musaic_audio_platform_interface/desktop_playlist.dart';
import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';

import 'src/audio_player_messages.g.dart' as native;

/// The Windows implementation of the Musaic audio platform interface.
final class MusaicAudioWindows extends MusaicAudioPlatform {
  final _host = native.PlayersHost();
  final _players = <String, _WindowsAudioPlayer>{};
  Future<void> _lifecycle = Future.value();

  // Creation and disposal use different Pigeon channels. Finish updating both
  // registries before another operation can register callbacks for the same ID.
  Future<T> _changePlayers<T>(Future<T> Function() action) {
    final result = _lifecycle.then((_) => action());
    _lifecycle = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static void registerWith() {
    MusaicAudioPlatform.instance = MusaicAudioWindows();
  }

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) =>
      _changePlayers(() async {
        final peak = request
            .audioLoadConfiguration?.darwinLoadControl?.preferredPeakBitRate;
        await _host.create(request.id, peak);
        return _players[request.id] = _WindowsAudioPlayer(request.id);
      });

  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest request) =>
      _changePlayers(() async {
        await _host.dispose(request.id);
        _players.remove(request.id)?.close();
        return DisposePlayerResponse();
      });

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
          DisposeAllPlayersRequest request) =>
      _changePlayers(() async {
        await _host.disposeAll();
        for (final player in _players.values) {
          player.close();
        }
        _players.clear();
        return DisposeAllPlayersResponse();
      });
}

final class _WindowsAudioPlayer extends AudioPlayerPlatform
    with DesktopPlaylistPlayer
    implements native.PlayerEvents {
  _WindowsAudioPlayer(String id)
      : _host = native.PlayerHost(messageChannelSuffix: id),
        super(id) {
    native.PlayerEvents.setUp(this, messageChannelSuffix: id);
  }

  final native.PlayerHost _host;
  late final _events = StreamController<PlaybackEventMessage>.broadcast(
    onListen: () => _setListening(true),
    onCancel: () => _setListening(false),
  );

  Future<void> _setListening(bool enabled) async {
    if (_events.isClosed) return;
    try {
      await _host.setListening(enabled);
    } catch (error, stack) {
      if (!_events.isClosed) _events.addError(error, stack);
    }
  }

  void close() {
    native.PlayerEvents.setUp(null, messageChannelSuffix: id);
    unawaited(_events.close());
  }

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  void playbackChanged(native.PlaybackEvent event) {
    _events.add(PlaybackEventMessage(
      processingState: switch (event.state) {
        native.PlaybackState.idle => ProcessingStateMessage.idle,
        native.PlaybackState.loading => ProcessingStateMessage.loading,
        native.PlaybackState.buffering => ProcessingStateMessage.buffering,
        native.PlaybackState.ready => ProcessingStateMessage.ready,
        native.PlaybackState.completed => ProcessingStateMessage.completed,
      },
      updateTime: DateTime.fromMillisecondsSinceEpoch(event.updateTimeMs),
      updatePosition: Duration(microseconds: event.positionUs),
      bufferedPosition: Duration(microseconds: event.bufferedUs),
      duration: _duration(event.durationUs),
      currentIndex: event.currentIndex,
      icyMetadata: null,
      androidAudioSessionId: null,
      errorCode: event.errorCode,
      errorMessage: event.errorMessage,
    ));
  }

  static Duration? _duration(int? micros) =>
      micros == null ? null : Duration(microseconds: micros);

  @override
  Future<LoadResponse> loadPlaylist(
      DesktopPlaylist playlist, LoadRequest request) async {
    final micros = await _host.load(
        _encode(playlist),
        request.initialIndex ?? 0,
        request.initialPosition?.inMicroseconds ?? 0);
    return LoadResponse(duration: _duration(micros));
  }

  @override
  Future<void> updatePlaylist(DesktopPlaylist playlist) =>
      _host.setPlaylist(_encode(playlist));

  native.Playlist _encode(DesktopPlaylist playlist) => native.Playlist(
      items: playlist.items.map(_encodeTrack).toList(),
      shuffleOrder: Int64List.fromList(playlist.shuffleOrder));

  native.Track _encodeTrack(DesktopTrack track) {
    final source = track.source;
    final clip = source is ClippingAudioSourceMessage ? source : null;
    final child = clip?.child ?? source;
    final uri = child is UriAudioSourceMessage ? child : null;
    final address = uri == null ? null : Uri.tryParse(uri.uri);
    return native.Track(
      id: track.id,
      uri: uri?.uri,
      filePath:
          address?.scheme == 'file' ? address!.toFilePath(windows: true) : null,
      adaptive: uri is HlsAudioSourceMessage || uri is DashAudioSourceMessage,
      startUs: clip?.start?.inMicroseconds,
      endUs: clip?.end?.inMicroseconds,
      headers: uri?.headers,
    );
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    await _host.play();
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    await _host.pause();
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    await _host.seek(native.SeekTarget(
        index: request.index, positionUs: request.position?.inMicroseconds));
    return SeekResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async {
    await _host.setVolume(request.volume);
    return SetVolumeResponse();
  }

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async {
    await _host.setSpeed(request.speed);
    return SetSpeedResponse();
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    await _host.setRepeat(switch (request.loopMode) {
      LoopModeMessage.off => native.RepeatMode.off,
      LoopModeMessage.one => native.RepeatMode.one,
      LoopModeMessage.all => native.RepeatMode.all,
    });
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
      SetShuffleModeRequest request) async {
    await _host.setShuffle(request.shuffleMode == ShuffleModeMessage.all);
    return SetShuffleModeResponse();
  }

  @override
  Future<SetPreferredPeakBitRateResponse> setPreferredPeakBitRate(
      SetPreferredPeakBitRateRequest request) async {
    await _host.setPreferredPeakBitRate(request.bitRate);
    return SetPreferredPeakBitRateResponse();
  }

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async {
    if (request.pitch != 1.0) {
      throw PlatformException(
          code: 'unsupported',
          message: 'Independent pitch is unavailable on Windows.');
    }
    return SetPitchResponse();
  }

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
      SetSkipSilenceRequest request) async {
    if (request.enabled) {
      throw PlatformException(
          code: 'unsupported',
          message: 'Skipping silence is unavailable on Windows.');
    }
    return SetSkipSilenceResponse();
  }

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
      setAutomaticallyWaitsToMinimizeStalling(
              SetAutomaticallyWaitsToMinimizeStallingRequest request) async =>
          SetAutomaticallyWaitsToMinimizeStallingResponse();

  @override
  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
      setCanUseNetworkResourcesForLiveStreamingWhilePaused(
              SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest
                  request) async =>
          SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse();

  @override
  Future<SetAllowsExternalPlaybackResponse> setAllowsExternalPlayback(
          SetAllowsExternalPlaybackRequest request) async =>
      SetAllowsExternalPlaybackResponse();

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
          SetAndroidAudioAttributesRequest request) async =>
      SetAndroidAudioAttributesResponse();
}
