import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musaic_audio/musaic_audio.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'SoundPool keeps accepting Cover Flow ticks during a long scroll',
    (tester) async {
      await tester.runAsync(() async {
        const asset = 'assets/sounds/ios_wheel_tick.m4a';
        final cancelled = AndroidSoundPool.asset(asset);
        final pending = cancelled.prepare();
        await cancelled.dispose();
        await pending;
        final pool = AndroidSoundPool.asset(asset);
        final other = AndroidSoundPool.asset(asset);
        await Future.wait([pool.prepare(), other.prepare()]);
        expect(await other.play(volume: 0.25), isTrue);
        await other.dispose();
        try {
          for (var i = 0; i < 1500; i++) {
            expect(await pool.play(volume: 0.25), isTrue, reason: 'tick $i');
            await Future<void>.delayed(const Duration(milliseconds: 40));
          }
          final burst = await Future.wait(
            List.generate(12, (_) => pool.play(volume: 0.25)),
          );
          expect(burst, everyElement(isTrue));
          await pool.stop();
          expect(await pool.play(volume: 0.25), isTrue);
        } finally {
          await pool.dispose();
        }
        final reopened = AndroidSoundPool.asset(asset);
        await reopened.prepare();
        try {
          expect(await reopened.play(volume: 0.25), isTrue);
        } finally {
          await reopened.dispose();
        }
      });
    },
    skip: !Platform.isAndroid,
  );
}
