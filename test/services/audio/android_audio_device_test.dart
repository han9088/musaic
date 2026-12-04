// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musaic/services/audio/musaic_audio_platform.dart';
import 'package:musaic_audio/musaic_audio.dart' as audio;
import 'package:musaic_audio_android/musaic_audio_android.dart';
import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import '../../../integration_test/audius_gapless_test.dart' as audius;
import '../../../integration_test/coverflow_tick_sound_test.dart' as sounds;
import '../../../integration_test/musaic_audio_gapless_test.dart' as queue;

const _timeout = Duration(seconds: 12);
const _second = Duration(seconds: 1);
Uri _fixture(String path) => Uri.http(
  '127.0.0.1:${const int.fromEnvironment('MUSAIC_ANDROID_FIXTURE_PORT')}',
  path,
);
final _platform = MusaicAudioPlatform.instance;

void _deviceTest(String description, Future<void> Function() body) {
  testWidgets(description, (tester) async {
    await tester.runAsync(() => body().timeout(const Duration(seconds: 45)));
  });
}

Future<AudioPlayerPlatform> _native(InitRequest request) async {
  final player = await _platform.init(request);
  addTearDown(
    () => _platform.disposePlayer(DisposePlayerRequest(id: request.id)),
  );
  return player;
}

SilenceAudioSourceMessage _silence(String id, int ms) =>
    SilenceAudioSourceMessage(
      id: id,
      duration: Duration(milliseconds: ms),
    );

Future<void> _audibleProgress(audio.AudioPlayer player) async {
  final playing = player.play();
  await player.positionStream
      .firstWhere((p) => p >= const Duration(milliseconds: 180))
      .timeout(_timeout);
  await player.pause();
  await playing.timeout(_timeout);
}

void main() {
  if (!Platform.isAndroid) return;
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  _deviceTest(
    'Android registers the Java Pigeon backend and isolates player lifetimes',
    () async {
      expect(_platform, isA<MusaicAudioAndroid>());
      final a = await _native(
        InitRequest(id: 'peer-a', androidOffloadSchedulingEnabled: true),
      );
      await expectLater(
        _platform.init(InitRequest(id: a.id)),
        throwsA(isA<PlatformException>()),
      );
      final b = await _native(InitRequest(id: 'peer-b'));
      await a.load(LoadRequest(audioSourceMessage: _silence('one', 5000)));
      await b.load(LoadRequest(audioSourceMessage: _silence('two', 600)));
      final running = a.play(PlayRequest());
      await _platform.disposePlayer(DisposePlayerRequest(id: a.id));
      await running.timeout(_timeout);
      await b.play(PlayRequest()).timeout(_timeout);
      await _platform.disposeAllPlayers(DisposeAllPlayersRequest());
      await _platform.init(InitRequest(id: a.id));
      await _platform.disposePlayer(DisposePlayerRequest(id: a.id));
    },
  );

  _deviceTest(
    'Media3 applies transport, session effects and buffer/offload settings',
    () async {
      final eq = audio.AndroidEqualizer();
      final boost = audio.AndroidLoudnessEnhancer();
      final player = audio.AudioPlayer(
        audioPipeline: audio.AudioPipeline(androidAudioEffects: [eq, boost]),
        audioLoadConfiguration: const audio.AudioLoadConfiguration(
          androidPreloadDuration: Duration(seconds: 1),
          androidLoadControl: audio.AndroidLoadControl(
            minBufferDuration: Duration(seconds: 4),
            maxBufferDuration: Duration(seconds: 9),
            bufferForPlaybackDuration: Duration(milliseconds: 300),
            bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 750),
            targetBufferBytes: 4194304,
            backBufferDuration: Duration(milliseconds: 500),
            prioritizeTimeOverSizeThresholds: true,
          ),
          androidLivePlaybackSpeedControl:
              audio.AndroidLivePlaybackSpeedControl(),
        ),
        androidAudioOffloadPreferences:
            const audio.AndroidAudioOffloadPreferences(
              audioOffloadMode: audio.AndroidAudioOffloadMode.enabled,
              isGaplessSupportRequired: true,
              isSpeedChangeSupportRequired: true,
            ),
      );
      addTearDown(player.dispose);
      await player.setAsset('assets/sounds/jrpg_piano.mp3');
      expect(
        await player.androidAudioSessionIdStream
            .firstWhere((v) => v != null)
            .timeout(_timeout),
        greaterThan(0),
      );
      await player.setVolume(0.08);
      await player.setSpeed(1.25);
      await player.setPitch(0.9);
      await player.setSkipSilenceEnabled(true);
      await eq.setEnabled(true);
      await boost.setEnabled(true);
      await boost.setTargetGain(2.0);
      final params = await eq.parameters.timeout(_timeout);
      expect(params.bands, isNotEmpty);
      expect(params.minDecibels, lessThan(params.maxDecibels));
      final band = params.bands.first;
      final gain = 1.0.clamp(params.minDecibels, params.maxDecibels).toDouble();
      await band.setGain(gain);
      expect(band.gain, gain);
      expect(band.centerFrequency, greaterThan(0));
      await player.seek(_second);
      await _audibleProgress(player);
      expect(player.position, greaterThanOrEqualTo(_second));
      await player.setSkipSilenceEnabled(false);
      await eq.setEnabled(false);
      await boost.setEnabled(false);
      await player.stop();
      expect(player.processingState, audio.ProcessingState.idle);
    },
  );

  _deviceTest('root and nested lists edit, shuffle, loop and clip without crossing player IDs', () async {
    final player = await _native(
      InitRequest(id: 'nested', useLazyPreparation: false),
    );
    final asset = await rootBundle.load('assets/sounds/jrpg_piano.mp3');
    final dir = await Directory.systemTemp.createTemp('android-audio-queue');
    addTearDown(() => dir.delete(recursive: true));
    final path = await File('${dir.path}/tone #1.mp3')
        .writeAsBytes(Uint8List.sublistView(asset));
    final file = ProgressiveAudioSourceMessage(
      id: 'file',
      uri: path.uri.toString(),
      options: const ProgressiveAudioSourceOptionsMessage(
        androidExtractorOptions: AndroidExtractorOptionsMessage(
          constantBitrateSeekingEnabled: true,
          constantBitrateSeekingAlwaysEnabled: true,
          mp3Flags: 0,
        ),
      ),
    );
    final clip = ClippingAudioSourceMessage(
      id: 'clip',
      child: file,
      start: _second,
      end: const Duration(milliseconds: 1450),
    );
    final nested = ConcatenatingAudioSourceMessage(
      id: 'nested-list',
      children: [clip, _silence('pad', 650)],
      useLazyPreparation: false,
      shuffleOrder: [1, 0],
    );
    final loop = LoopingAudioSourceMessage(
      id: 'loop',
      child: _silence('short', 300),
      count: 2,
    );
    final root = ConcatenatingAudioSourceMessage(
      id: '',
      children: [nested, loop],
      useLazyPreparation: true,
      shuffleOrder: [1, 0],
    );
    final loaded = await player.load(
      LoadRequest(
        audioSourceMessage: root,
        initialIndex: 0,
        initialPosition: const Duration(milliseconds: 100),
      ),
    );
    expect(loaded.duration!.inMilliseconds, closeTo(450, 20));
    await player.setAndroidAudioAttributes(
      SetAndroidAudioAttributesRequest(contentType: 2, flags: 0, usage: 1),
    );
    await player.setShuffleOrder(
      SetShuffleOrderRequest(audioSourceMessage: root),
    );
    await player.setShuffleMode(
      SetShuffleModeRequest(shuffleMode: ShuffleModeMessage.all),
    );
    await player.setShuffleMode(
      SetShuffleModeRequest(shuffleMode: ShuffleModeMessage.none),
    );
    for (final id in ['nested-list', '']) {
      await player.concatenatingInsertAll(
        ConcatenatingInsertAllRequest(
          id: id,
          index: 1,
          children: [_silence('extra-$id', 400)],
          shuffleOrder: [2, 0, 1],
        ),
      );
      await player.concatenatingMove(
        ConcatenatingMoveRequest(
          id: id,
          currentIndex: 1,
          newIndex: 2,
          shuffleOrder: [0, 1, 2],
        ),
      );
      await player.concatenatingRemoveRange(
        ConcatenatingRemoveRangeRequest(
          id: id,
          startIndex: 2,
          endIndex: 3,
          shuffleOrder: [0, 1],
        ),
      );
    }
    final indices = <int?>[];
    final sub = player.playbackEventMessageStream.listen(
      (e) => indices.add(e.currentIndex),
    );
    addTearDown(sub.cancel);
    await player.setLoopMode(SetLoopModeRequest(loopMode: LoopModeMessage.one));
    final playing = player.play(PlayRequest());
    await Future<void>.delayed(const Duration(milliseconds: 1050));
    expect(indices.whereType<int>().toSet(), {0});
    await player.setLoopMode(SetLoopModeRequest(loopMode: LoopModeMessage.all));
    await player.seek(
      SeekRequest(index: 3, position: const Duration(milliseconds: 150)),
    );
    await player.playbackEventMessageStream
        .firstWhere((e) => e.currentIndex == 0)
        .timeout(_timeout);
    await player.setLoopMode(SetLoopModeRequest(loopMode: LoopModeMessage.off));
    await playing.timeout(_timeout);
    expect(indices, containsAll([0, 1, 2, 3]));
  });

  _deviceTest('two contiguous PCM fixtures finish in playback order', () async {
    final player = audio.AudioPlayer();
    addTearDown(player.dispose);
    final indices = <int>[];
    final sub = player.currentIndexStream.listen((index) {
      if (index != null) indices.add(index);
    });
    addTearDown(sub.cancel);
    await player.setAudioSources([
      for (final name in ['gapless-a', 'gapless-b'])
        audio.AudioSource.uri(_fixture('/$name.wav')),
    ]);
    await player.play().timeout(_timeout);
    expect(indices, containsAllInOrder([0, 1]));
    expect(player.processingState, audio.ProcessingState.completed);
    expect(player.duration, const Duration(seconds: 2));
  });

  for (final kind in ['progressive', 'HLS', 'DASH']) {
    _deviceTest(
      '$kind loads, plays and seeks through the native Android data source',
      () async {
        final player = audio.AudioPlayer(useProxyForRequestHeaders: false);
        addTearDown(player.dispose);
        final source = switch (kind) {
          'HLS' => audio.HlsAudioSource(_fixture('/master.m3u8')),
          'DASH' => audio.DashAudioSource(_fixture('/stream.mpd')),
          _ => audio.ProgressiveAudioSource(
            _fixture('/redirect'),
            headers: {'X-Musaic-Test': 'audio'},
          ),
        };
        final duration = await player.setAudioSource(source);
        expect(duration, greaterThan(const Duration(seconds: 2)));
        await _audibleProgress(player);
        await player.seek(_second);
        expect(player.position.inMilliseconds, closeTo(1000, 80));
      },
    );
  }

  _deviceTest(
    'ICY stream delivers both station headers and timed metadata',
    () async {
      final player = audio.AudioPlayer();
      addTearDown(player.dispose);
      final metadata = player.icyMetadataStream.firstWhere(
        (m) =>
            m?.info?.title == 'Musaic radio' &&
            m?.headers?.name == 'Musaic test station',
      );
      await player.setUrl(_fixture('/radio').toString());
      final playing = player.play();
      final icy = await metadata.timeout(_timeout);
      expect(icy!.headers!.metadataInterval, 4096);
      expect(icy.info!.url, 'https://example.org/');
      await player.pause();
      await playing.timeout(_timeout);
    },
  );

  _deviceTest(
    'load errors notify callers and subscribers and the same player recovers',
    () async {
      final player = await _native(InitRequest(id: 'recover'));
      final errors = <Object>[];
      final sub = player.playbackEventMessageStream.listen(
        (_) {},
        onError: errors.add,
      );
      addTearDown(sub.cancel);
      await expectLater(
        player.load(
          LoadRequest(
            audioSourceMessage: ProgressiveAudioSourceMessage(
              id: 'bad',
              uri: _fixture('/missing.mp3').toString(),
            ),
          ),
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(errors, isNotEmpty);
      expect(
        (await player.load(
          LoadRequest(audioSourceMessage: _silence('recover', 250)),
        )).duration,
        const Duration(milliseconds: 250),
      );
      await player.play(PlayRequest()).timeout(_timeout);
    },
  );

  _deviceTest(
    'seeking to the same position and the end returns on every call',
    () async {
      final player = await _native(InitRequest(id: 'terminal-seek'));
      const end = Duration(milliseconds: 350);
      await player.load(LoadRequest(audioSourceMessage: _silence('tone', 350)));
      for (final position in [Duration.zero, Duration.zero, end, end]) {
        await player.seek(SeekRequest(position: position)).timeout(_timeout);
      }
      await player.play(PlayRequest()).timeout(_timeout);
      await player.seek(SeekRequest(position: end)).timeout(_timeout);
      await player.seek(SeekRequest(position: Duration.zero)).timeout(_timeout);
      await player.play(PlayRequest()).timeout(_timeout);
    },
  );

  _deviceTest(
    'an HTTP error during preparation completes both load and play',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final player = await _native(InitRequest(id: 'network-error'));
      final event = player.playbackEventMessageStream.listen(
        (_) {},
        onError: (Object _) {},
      );
      addTearDown(event.cancel);
      final request = server.first;
      final failure = throwsA(isA<PlatformException>());
      final loading = expectLater(
        player.load(
          LoadRequest(
            audioSourceMessage: ProgressiveAudioSourceMessage(
              id: 'network-error-source',
              uri: 'http://127.0.0.1:${server.port}/missing.mp3',
            ),
          ),
        ),
        failure,
      );
      final connection = await request.timeout(_timeout);
      final playing = expectLater(player.play(PlayRequest()), failure);
      connection.response.statusCode = HttpStatus.notFound;
      await connection.response.close();
      await Future.wait([loading, playing]).timeout(_timeout);
    },
  );

  _deviceTest(
    'disposing a stalled load settles the pending Pigeon reply',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final opened = Completer<void>();
      server.listen((request) {
        if (!opened.isCompleted) opened.complete();
      });
      final player = await _native(InitRequest(id: 'cancel'));
      final pending = expectLater(
        player.load(
          LoadRequest(
            audioSourceMessage: ProgressiveAudioSourceMessage(
              id: 'never',
              uri: 'http://127.0.0.1:${server.port}/never.mp3',
            ),
          ),
        ),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', '10000000'),
        ),
      );
      await opened.future.timeout(_timeout);
      await _platform.disposePlayer(DisposePlayerRequest(id: player.id));
      await pending.timeout(_timeout);
    },
  );

  _deviceTest(
    'native equalizer reads back gain, and compatibility settings acknowledge',
    () async {
      final player = await _native(
        InitRequest(
          id: 'fx-readback',
          androidAudioEffects: [
            AndroidEqualizerMessage(enabled: true, parameters: null),
            AndroidLoudnessEnhancerMessage(enabled: true, targetGain: 1),
          ],
        ),
      );
      await player.load(
        LoadRequest(audioSourceMessage: _silence('effect-input', 1500)),
      );
      Future<AndroidEqualizerParametersMessage> parameters() async =>
          (await player.androidEqualizerGetParameters(
            AndroidEqualizerGetParametersRequest(),
          )).parameters;
      final params = await parameters();
      final gain = 2.0.clamp(params.minDecibels, params.maxDecibels).toDouble();
      await player.androidEqualizerBandSetGain(
        AndroidEqualizerBandSetGainRequest(bandIndex: 0, gain: gain),
      );
      expect((await parameters()).bands.first.gain, closeTo(gain, 0.1));
      await player.setAutomaticallyWaitsToMinimizeStalling(
        SetAutomaticallyWaitsToMinimizeStallingRequest(enabled: true),
      );
      await player.setCanUseNetworkResourcesForLiveStreamingWhilePaused(
        SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest(
          enabled: false,
        ),
      );
      await player.setPreferredPeakBitRate(
        SetPreferredPeakBitRateRequest(bitRate: 128000),
      );
      await expectLater(
        player.setAllowsExternalPlayback(
          SetAllowsExternalPlaybackRequest(allowsExternalPlayback: true),
        ),
        throwsA(isA<MissingPluginException>()),
      );
    },
  );

  _deviceTest(
    'a replacement load aborts the stalled source and plays the new queue',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final opened = Completer<void>();
      server.listen((request) {
        if (!opened.isCompleted) opened.complete();
      });
      final player = await _native(InitRequest(id: 'replace-load'));
      final pending = expectLater(
        player.load(
          LoadRequest(
            audioSourceMessage: ProgressiveAudioSourceMessage(
              id: 'stalled',
              uri: 'http://127.0.0.1:${server.port}/stalled',
            ),
          ),
        ),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', '10000000'),
        ),
      );
      await opened.future.timeout(_timeout);
      final next = await player.load(
        LoadRequest(audioSourceMessage: _silence('next', 450)),
      );
      await pending.timeout(_timeout);
      expect(next.duration, const Duration(milliseconds: 450));
      await player.play(PlayRequest()).timeout(_timeout);
    },
  );

  _deviceTest(
    'SoundPool reports a missing asset and a fresh effect still plays',
    () async {
      final broken = audio.SoundEffect.asset(
        'assets/sounds/missing-android-contract.wav',
      );
      addTearDown(broken.dispose);
      await expectLater(broken.prepare(), throwsA(anything));
      final valid = await audio.SoundEffect.loadAsset(
        'assets/sounds/ios_wheel_tick.m4a',
        maxVoices: 1,
      );
      expect(await valid.trigger(volume: 0.1), isTrue);
      await valid.dispose();
      expect(await valid.trigger(volume: 0.1), isFalse);
    },
  );

  queue.main();
  sounds.main();
  _deviceTest('start Audius with an empty test-app stream cache', () async {
    await clearMusaicAudioCaches();
  });
  audius.runAudiusGaplessTest(clearTestCache: true);
  _deviceTest(
    'real Audius bytes reach the Media3 cache and can be cleared',
    () async {
      final dir = Directory(
        '${(await getTemporaryDirectory()).path}/musaic_audio_streams',
      );
      Future<int> cachedBytes() async {
        var bytes = 0;
        if (await dir.exists()) {
          await for (final entry in dir.list(recursive: true)) {
            if (entry is File && entry.path.endsWith('.exo')) {
              bytes += await entry.length();
            }
          }
        }
        return bytes;
      }

      expect(await cachedBytes(), greaterThan(0));
      await clearMusaicAudioCaches();
      expect(await cachedBytes(), 0);
    },
  );
}
