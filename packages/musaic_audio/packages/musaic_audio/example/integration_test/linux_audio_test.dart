import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musaic_audio/musaic_audio.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('GStreamer clips, seeks and completes a local track',
      (tester) async {
    final player = AudioPlayer();
    addTearDown(player.dispose);

    await player.setAsset('audio/nature.mp3');
    final duration = await player.setClip(
      start: const Duration(milliseconds: 100),
      end: const Duration(milliseconds: 650),
    );
    expect(duration, const Duration(milliseconds: 550));
    await player.seek(const Duration(milliseconds: 100));
    await player.play().timeout(const Duration(seconds: 5));
    expect(player.processingState, ProcessingState.completed);
    expect(player.position, duration);
  }, skip: !Platform.isLinux);

  testWidgets('OpenAL effects overlap independently of the GStreamer player',
      (tester) async {
    final player = AudioPlayer(handleAudioSessionActivation: false);
    final effect = SoundEffect.asset('audio/nature.mp3', maxVoices: 2);
    addTearDown(player.dispose);
    addTearDown(effect.dispose);

    await effect.prepare();
    expect(await player.setAsset('audio/nature.mp3'), isNotNull);
    final play = player.play();
    final results = await Future.wait([
      effect.trigger(volume: 0.25),
      effect.trigger(volume: 0.5),
      effect.trigger(),
    ]);
    expect(results, everyElement(isTrue));
    await effect.stop();
    expect(await effect.trigger(), isTrue);
    await effect.dispose();
    expect(await effect.trigger(), isFalse);
    expect(player.playing, isTrue);
    await player.pause();
    await play;
  }, skip: !Platform.isLinux);
}
