import 'dart:async';

import 'package:flutter/services.dart';
import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';

import 'src/audio_player_messages.g.dart' as p;

/// The opt-in Swift implementation for iOS and macOS.
final class MusaicAudioDarwin extends MusaicAudioPlatform {
  final _host = p.PlayersHost();
  final _players = <String, _DarwinPlayer>{};
  Future<void> _pending = Future<void>.value();

  static void registerWith() =>
      MusaicAudioPlatform.instance = MusaicAudioDarwin();

  // Lifecycle commands use different channels. Serialize registration and removal
  // so a late disposal cannot unregister a newly-created player with the same ID.
  Future<T> _change<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) => _change(() async {
    final control = request.audioLoadConfiguration?.darwinLoadControl;
    await _host.create(
      request.id,
      p.LoadControl(
        waits: control?.automaticallyWaitsToMinimizeStalling ?? true,
        forwardBufferUs:
            control?.preferredForwardBufferDuration?.inMicroseconds,
        networkWhilePaused:
            control?.canUseNetworkResourcesForLiveStreamingWhilePaused ?? false,
        peakBitRate: control?.preferredPeakBitRate,
      ),
    );
    return _players[request.id] = _DarwinPlayer(request.id);
  });

  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest request) =>
      _change(() async {
        await _host.dispose(request.id);
        _players.remove(request.id)?.close();
        return DisposePlayerResponse();
      });

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) => _change(() async {
    await _host.disposeAll();
    for (final player in _players.values) {
      player.close();
    }
    _players.clear();
    return DisposeAllPlayersResponse();
  });
}

p.SourceMessage _source(AudioSourceMessage source) {
  return switch (source) {
    UriAudioSourceMessage s => p.SourceMessage(
      id: s.id,
      kind: p.SourceKind.uri,
      uri: s.uri,
      headers: s.headers,
      preciseTiming: s is ProgressiveAudioSourceMessage
          ? s.options?.darwinAssetOptions?.preferPreciseDurationAndTiming
          : null,
    ),
    ClippingAudioSourceMessage s => p.SourceMessage(
      id: s.id,
      kind: p.SourceKind.clipping,
      children: [_source(s.child)],
      startUs: s.start?.inMicroseconds,
      endUs: s.end?.inMicroseconds,
    ),
    ConcatenatingAudioSourceMessage s => p.SourceMessage(
      id: s.id,
      kind: p.SourceKind.concatenating,
      children: s.children.map(_source).toList(),
      order: s.shuffleOrder,
      lazy: s.useLazyPreparation,
    ),
    LoopingAudioSourceMessage s => p.SourceMessage(
      id: s.id,
      kind: p.SourceKind.looping,
      children: [_source(s.child)],
      repeats: s.count,
    ),
    _ => throw UnsupportedError(
      'Unsupported Darwin audio source ${source.runtimeType}',
    ),
  };
}

final class _DarwinPlayer extends AudioPlayerPlatform
    implements p.PlayerEvents {
  _DarwinPlayer(String id)
    : _host = p.PlayerHost(messageChannelSuffix: id),
      super(id) {
    p.PlayerEvents.setUp(this, messageChannelSuffix: id);
  }

  final p.PlayerHost _host;
  final _events = StreamController<PlaybackEventMessage>.broadcast();

  void close() {
    p.PlayerEvents.setUp(null, messageChannelSuffix: id);
    unawaited(_events.close());
  }

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  void playbackChanged(p.PlaybackEvent event) {
    if (event.errorCode case final code?) {
      _events.addError(
        PlatformException(
          code: code.toString(),
          message: event.errorMessage,
          details: {'index': event.index},
        ),
      );
    }
    _events.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.values[event.state.index],
        updateTime: DateTime.fromMillisecondsSinceEpoch(event.timeMs),
        updatePosition: Duration(microseconds: event.positionUs),
        bufferedPosition: Duration(microseconds: event.bufferedUs),
        duration: event.durationUs == null
            ? null
            : Duration(microseconds: event.durationUs!),
        icyMetadata: event.icyTitle == null && event.icyUrl == null
            ? null
            : IcyMetadataMessage(
                info: IcyInfoMessage(title: event.icyTitle, url: event.icyUrl),
                headers: null,
              ),
        currentIndex: event.index,
        androidAudioSessionId: null,
        errorCode: event.errorCode,
        errorMessage: event.errorMessage,
      ),
    );
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final duration = await _host.load(
      _source(request.audioSourceMessage),
      request.initialIndex ?? 0,
      request.initialPosition?.inMicroseconds ?? 0,
    );
    return LoadResponse(
      duration: duration == null ? null : Duration(microseconds: duration),
    );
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
    await _host.setRepeat(p.RepeatMode.values[request.loopMode.index]);
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async {
    await _host.setShuffle(request.shuffleMode == ShuffleModeMessage.all);
    return SetShuffleModeResponse();
  }

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async {
    await _host.setShuffleOrder(_source(request.audioSourceMessage));
    return SetShuffleOrderResponse();
  }

  @override
  Future<SetPreferredPeakBitRateResponse> setPreferredPeakBitRate(
    SetPreferredPeakBitRateRequest request,
  ) async {
    await _host.setPeakBitRate(request.bitRate);
    return SetPreferredPeakBitRateResponse();
  }

  @override
  Future<SetAllowsExternalPlaybackResponse> setAllowsExternalPlayback(
    SetAllowsExternalPlaybackRequest request,
  ) async {
    await _host.setExternalPlayback(request.allowsExternalPlayback);
    return SetAllowsExternalPlaybackResponse();
  }

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async {
    await _host.setWaits(request.enabled);
    return SetAutomaticallyWaitsToMinimizeStallingResponse();
  }

  @override
  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
  setCanUseNetworkResourcesForLiveStreamingWhilePaused(
    SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest request,
  ) async {
    await _host.setNetworkWhilePaused(request.enabled);
    return SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse();
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
    ConcatenatingInsertAllRequest request,
  ) async {
    await _host.insert(
      request.id,
      request.index,
      request.children.map(_source).toList(),
      request.shuffleOrder,
    );
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    ConcatenatingRemoveRangeRequest request,
  ) async {
    await _host.remove(
      request.id,
      request.startIndex,
      request.endIndex,
      request.shuffleOrder,
    );
    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(
    ConcatenatingMoveRequest request,
  ) async {
    await _host.move(
      request.id,
      request.currentIndex,
      request.newIndex,
      request.shuffleOrder,
    );
    return ConcatenatingMoveResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    await _host.seek(request.index, request.position?.inMicroseconds);
    return SeekResponse();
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
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async {
    throw MissingPluginException('Independent pitch is unavailable on Darwin.');
  }

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async {
    return SetSkipSilenceResponse();
  }

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async {
    return SetAndroidAudioAttributesResponse();
  }
}
