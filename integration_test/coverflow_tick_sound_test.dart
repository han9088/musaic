import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musaic_audio/musaic_audio.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final supportsSampledEffects =
      Platform.isAndroid ||
      Platform.isMacOS ||
      Platform.isIOS ||
      Platform.isWindows;

  testWidgets('sampled ticks and shutter overlap while music keeps playing', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final tick = SoundEffect.asset('assets/sounds/ios_wheel_tick.m4a');
      final shutter = await SoundEffect.loadAsset(
        'assets/sounds/camera_shutter.wav',
        maxVoices: 1,
      );
      final music = AudioPlayer();
      Future<void>? playback;
      try {
        await music.setAsset('assets/sounds/jrpg_piano.mp3');
        await music.setVolume(.05);
        playback = music.play();
        final before = await music.positionStream
            .firstWhere((position) => position > Duration.zero)
            .timeout(const Duration(seconds: 8));
        await tick.prepare();
        for (var i = 0; i < 8; i++) {
          expect(await tick.trigger(volume: 0.1), isTrue);
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        expect(await shutter.trigger(volume: 0.1), isTrue);
        await shutter.stop();
        expect(await tick.trigger(volume: 0.1), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 700));
        expect(await tick.trigger(volume: 0.1), isTrue);
        expect(music.playing, isTrue);
        expect(
          music.position - before,
          greaterThan(const Duration(milliseconds: 500)),
        );
      } finally {
        await music.stop();
        await playback;
        await music.dispose();
        await shutter.dispose();
        await tick.dispose();
      }
    });
  }, skip: !supportsSampledEffects);

  testWidgets(
    'SoundPool keeps accepting Cover Flow ticks during a long scroll',
    (tester) async {
      await tester.runAsync(() async {
        const asset = 'assets/sounds/ios_wheel_tick.m4a';
        final cancelled = SoundEffect.asset(asset);
        final pending = cancelled.prepare();
        await cancelled.dispose();
        await pending;
        final pool = SoundEffect.asset(asset);
        final other = SoundEffect.asset(asset);
        await Future.wait([pool.prepare(), other.prepare()]);
        expect(await other.trigger(volume: 0.25), isTrue);
        await other.dispose();
        try {
          for (var i = 0; i < 1500; i++) {
            expect(await pool.trigger(volume: 0.25), isTrue, reason: 'tick $i');
            await Future<void>.delayed(const Duration(milliseconds: 40));
          }
          final burst = await Future.wait(
            List.generate(12, (_) => pool.trigger(volume: 0.25)),
          );
          expect(burst, everyElement(isTrue));
          await pool.stop();
          expect(await pool.trigger(volume: 0.25), isTrue);
        } finally {
          await pool.dispose();
        }
        final reopened = SoundEffect.asset(asset);
        await reopened.prepare();
        try {
          expect(await reopened.trigger(volume: 0.25), isTrue);
        } finally {
          await reopened.dispose();
        }
      });
    },
    skip: !Platform.isAndroid,
  );
}
