import 'dart:async';
import 'package:flutter/services.dart';
import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';
import 'src/audio_player_messages.g.dart' as p;

final class MusaicAudioAndroid extends MusaicAudioPlatform {
  final _host = p.PlayersHost();
  final _players = <String, _AndroidPlayer>{};
  Future<void> _pending = Future<void>.value();

  static void registerWith() =>
      MusaicAudioPlatform.instance = MusaicAudioAndroid();
  static Future<void> clearStreamCache() => p.PlayersHost().clearStreamCache();

  Future<T> _change<T>(Future<T> Function() change) {
    final result = _pending.then((_) => change());
    _pending = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) => _change(() async {
    await _host.create(request.id, _options(request));
    return _players[request.id] = _AndroidPlayer(request.id, this);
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

p.PlayerOptions _options(InitRequest request) {
  final load = request.audioLoadConfiguration;
  final b = load?.androidLoadControl;
  final l = load?.androidLivePlaybackSpeedControl;
  final o = request.androidAudioOffloadPreferences;
  final legacyOffload = request.androidOffloadSchedulingEnabled ?? false;
  return p.PlayerOptions(
    lazy: request.useLazyPreparation,
    preloadUs: load?.androidPreloadDuration?.inMicroseconds,
    buffer: b == null
        ? null
        : p.BufferOptions(
            minBufferMs: b.minBufferDuration.inMilliseconds,
            maxBufferMs: b.maxBufferDuration.inMilliseconds,
            playbackMs: b.bufferForPlaybackDuration.inMilliseconds,
            rebufferMs: b.bufferForPlaybackAfterRebufferDuration.inMilliseconds,
            backBufferMs: b.backBufferDuration.inMilliseconds,
            prioritizeTime: b.prioritizeTimeOverSizeThresholds,
            targetBytes: b.targetBufferBytes,
          ),
    live: l == null
        ? null
        : p.LiveOptions(
            minSpeed: l.fallbackMinPlaybackSpeed,
            maxSpeed: l.fallbackMaxPlaybackSpeed,
            updateMs: l.minUpdateInterval.inMilliseconds,
            factor: l.proportionalControlFactor,
            maxErrorMs: l.maxLiveOffsetErrorForUnitSpeed.inMilliseconds,
            rebufferMs: l.targetLiveOffsetIncrementOnRebuffer.inMilliseconds,
            smoothing: l.minPossibleLiveOffsetSmoothingFactor,
          ),
    offload: p.OffloadOptions(
      mode: o?.audioOffloadMode.index ?? (legacyOffload ? 1 : 0),
      requireGapless: o?.isGaplessSupportRequired ?? !legacyOffload,
      requireSpeed: o?.isSpeedChangeSupportRequired ?? !legacyOffload,
    ),
    effects: [
      for (final effect in request.androidAudioEffects)
        switch (effect) {
          AndroidEqualizerMessage() => p.EffectOptions(
            type: 'AndroidEqualizer',
            enabled: effect.enabled,
          ),
          AndroidLoudnessEnhancerMessage() => p.EffectOptions(
            type: 'AndroidLoudnessEnhancer',
            enabled: effect.enabled,
            targetGain: effect.targetGain,
          ),
          _ => throw UnsupportedError(
            'Unknown Android effect ${effect.runtimeType}',
          ),
        },
    ],
  );
}

p.Source _source(AudioSourceMessage s) {
  if (s is ProgressiveAudioSourceMessage) {
    final e = s.options?.androidExtractorOptions;
    return p.Source(
      id: s.id,
      kind: p.SourceKind.progressive,
      uri: s.uri,
      headers: s.headers,
      cacheKey: s.options?.androidCacheKey,
      extractor: e == null
          ? null
          : p.ExtractorOptions(
              constantBitrate: e.constantBitrateSeekingEnabled,
              alwaysConstantBitrate: e.constantBitrateSeekingAlwaysEnabled,
              mp3Flags: e.mp3Flags,
            ),
    );
  }
  return switch (s) {
    DashAudioSourceMessage() => p.Source(
      id: s.id,
      kind: p.SourceKind.dash,
      uri: s.uri,
      headers: s.headers,
    ),
    HlsAudioSourceMessage() => p.Source(
      id: s.id,
      kind: p.SourceKind.hls,
      uri: s.uri,
      headers: s.headers,
    ),
    SilenceAudioSourceMessage() => p.Source(
      id: s.id,
      kind: p.SourceKind.silence,
      durationUs: s.duration.inMicroseconds,
    ),
    ClippingAudioSourceMessage() => p.Source(
      id: s.id,
      kind: p.SourceKind.clipping,
      children: [_source(s.child)],
      startUs: s.start?.inMicroseconds,
      endUs: s.end?.inMicroseconds,
    ),
    LoopingAudioSourceMessage() => p.Source(
      id: s.id,
      kind: p.SourceKind.looping,
      children: [_source(s.child)],
      count: s.count,
    ),
    ConcatenatingAudioSourceMessage() => p.Source(
      id: s.id,
      kind: p.SourceKind.concatenating,
      children: s.children.map(_source).toList(),
      lazy: s.useLazyPreparation,
      order: s.shuffleOrder,
    ),
    _ => throw UnsupportedError(
      'Unknown Android audio source ${s.runtimeType}',
    ),
  };
}

final class _AndroidPlayer extends AudioPlayerPlatform
    implements p.PlayerEvents {
  _AndroidPlayer(String id, this.owner)
    : _host = p.PlayerHost(messageChannelSuffix: id),
      super(id) {
    p.PlayerEvents.setUp(this, messageChannelSuffix: id);
  }
  final MusaicAudioAndroid owner;
  final p.PlayerHost _host;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  final _data = StreamController<PlayerDataMessage>.broadcast();
  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => _data.stream;

  void close() {
    p.PlayerEvents.setUp(null, messageChannelSuffix: id);
    unawaited(_events.close());
    unawaited(_data.close());
  }

  @override
  void playbackError(int code, String? message, int? index) => _events.addError(
    PlatformException(
      code: code.toString(),
      message: message,
      details: index == null ? null : {'index': index},
    ),
  );
  @override
  void playingChanged(bool playing) =>
      _data.add(PlayerDataMessage(playing: playing));
  @override
  void playbackChanged(p.PlaybackEvent e) {
    final info = e.info;
    final h = e.headers;
    _events.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.values[e.state],
        updateTime: DateTime.fromMillisecondsSinceEpoch(e.timeMs),
        updatePosition: Duration(microseconds: e.positionUs),
        bufferedPosition: Duration(microseconds: e.bufferedUs),
        duration: e.durationUs == null
            ? null
            : Duration(microseconds: e.durationUs!),
        currentIndex: e.index,
        androidAudioSessionId: e.sessionId,
        errorCode: e.errorCode,
        errorMessage: e.errorMessage,
        icyMetadata: IcyMetadataMessage(
          info: info == null
              ? null
              : IcyInfoMessage(title: info.title, url: info.url),
          headers: h == null
              ? null
              : IcyHeadersMessage(
                  bitrate: h.bitrate,
                  genre: h.genre,
                  name: h.name,
                  metadataInterval: h.interval,
                  url: h.url,
                  isPublic: h.isPublic,
                ),
        ),
      ),
    );
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final duration = await _host.load(
      _source(request.audioSourceMessage),
      request.initialPosition?.inMicroseconds,
      request.initialIndex,
    );
    return LoadResponse(
      duration: duration == null ? null : Duration(microseconds: duration),
    );
  }

  @override
  Future<AndroidEqualizerGetParametersResponse> androidEqualizerGetParameters(
    AndroidEqualizerGetParametersRequest request,
  ) async {
    final p = await _host.equalizerParameters();
    return AndroidEqualizerGetParametersResponse(
      parameters: AndroidEqualizerParametersMessage(
        minDecibels: p.minDecibels,
        maxDecibels: p.maxDecibels,
        bands: [
          for (final b in p.bands)
            AndroidEqualizerBandMessage(
              index: b.index,
              lowerFrequency: b.lowerFrequency,
              upperFrequency: b.upperFrequency,
              centerFrequency: b.centerFrequency,
              gain: b.gain,
            ),
        ],
      ),
    );
  }

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    await owner.disposePlayer(DisposePlayerRequest(id: id));
    return DisposeResponse();
  }

  @override
  Future<SetAllowsExternalPlaybackResponse> setAllowsExternalPlayback(
    SetAllowsExternalPlaybackRequest request,
  ) async => throw MissingPluginException(
    'External playback is unavailable on Android.',
  );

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
    await _host.seek(request.position?.inMicroseconds, request.index);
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
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async {
    await _host.setPitch(request.pitch);
    return SetPitchResponse();
  }

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async {
    await _host.setSkipSilence(request.enabled);
    return SetSkipSilenceResponse();
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    await _host.setRepeat(request.loopMode.index);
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
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async {
    await _host.setAudioAttributes(
      request.contentType,
      request.flags,
      request.usage,
    );
    return SetAndroidAudioAttributesResponse();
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
  Future<AudioEffectSetEnabledResponse> audioEffectSetEnabled(
    AudioEffectSetEnabledRequest request,
  ) async {
    await _host.setEffectEnabled(request.type, request.enabled);
    return AudioEffectSetEnabledResponse();
  }

  @override
  Future<AndroidLoudnessEnhancerSetTargetGainResponse>
  androidLoudnessEnhancerSetTargetGain(
    AndroidLoudnessEnhancerSetTargetGainRequest request,
  ) async {
    await _host.setLoudness(request.targetGain);
    return AndroidLoudnessEnhancerSetTargetGainResponse();
  }

  @override
  Future<AndroidEqualizerBandSetGainResponse> androidEqualizerBandSetGain(
    AndroidEqualizerBandSetGainRequest request,
  ) async {
    await _host.setBandGain(request.bandIndex, request.gain);
    return AndroidEqualizerBandSetGainResponse();
  }

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async {
    return SetAutomaticallyWaitsToMinimizeStallingResponse();
  }

  @override
  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
  setCanUseNetworkResourcesForLiveStreamingWhilePaused(
    SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest request,
  ) async {
    return SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse();
  }

  @override
  Future<SetPreferredPeakBitRateResponse> setPreferredPeakBitRate(
    SetPreferredPeakBitRateRequest request,
  ) async {
    return SetPreferredPeakBitRateResponse();
  }
}
