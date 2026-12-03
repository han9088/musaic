import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/services/album_tick_sound.dart';
import 'package:musaic_audio/musaic_audio.dart';
import 'package:musaic_audio_platform_interface/audio_effect_platform.dart';

import 'recording_effect_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RecordingEffectHost host;
  setUp(() {
    host = RecordingEffectHost()..install();
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    test('$platform scrolls while an earlier sound reply is delayed', () async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final pending = Completer<EffectStart>();
      final firstSeen = Completer<void>();
      host.onTrigger = () async {
        if (!firstSeen.isCompleted) {
          firstSeen.complete();
          return pending.future;
        }
        return EffectStart.accepted;
      };
      final sound = AlbumTickSound();
      await sound.prepare();
      final first = sound.play(.25);
      await firstSeen.future;
      for (int i = 0; i < 512; ++i) {
        await sound.play(.75);
      }
      await sound.stop();
      await sound.play(1);
      pending.complete(EffectStart.accepted);
      await first;
      await sound.dispose();
      await sound.play(1);
      expect(host.volumes, [.25, ...List.filled(512, .75), 1.0]);
      expect(host.owners.toSet(), hasLength(1));
      expect(host.assets, ['assets/sounds/ios_wheel_tick.m4a']);
      expect(host.voiceLimits, [3]);
      expect(host.calls.last, 'dispose');
    });
  }

  test('dispose cancels a shared decode and discards stale triggers', () async {
    final decode = Completer<void>();
    host.onLoad = () => decode.future;
    final effect = SoundEffect.asset('tick');
    final preparing = effect.prepare();
    expect(effect.prepare(), same(preparing));
    expect(await effect.trigger(), isFalse);
    await effect.dispose();
    await preparing;
    decode.complete();
    expect(await effect.trigger(), isFalse);
    await effect.dispose();
    expect(host.calls, ['load', 'dispose']);
  });

  test(
    'a stale missing sample reply cannot invalidate a recovered sample',
    () async {
      final pending = Completer<EffectStart>();
      var count = 0;
      host.onTrigger = () async {
        if (++count == 1) return pending.future;
        return count == 2 ? EffectStart.needsLoad : EffectStart.accepted;
      };
      final effect = await SoundEffect.loadAsset('tick');
      final first = effect.trigger();
      expect(await effect.trigger(), isFalse);
      pending.complete(EffectStart.needsLoad);
      expect(await first, isFalse);
      expect(await effect.trigger(), isTrue);
      await effect.dispose();
      expect(host.calls, [
        'load',
        'trigger',
        'trigger',
        'load',
        'trigger',
        'dispose',
      ]);
    },
  );

  test(
    'a dropped trigger returns while the replacement sample is decoding',
    () async {
      final effect = await SoundEffect.loadAsset('tick');
      final decoding = Completer<void>();
      host.onLoad = () => decoding.future;
      host.onTrigger = () async => EffectStart.needsLoad;
      expect(await effect.trigger(), isFalse);
      expect(await effect.trigger(), isFalse);
      final preparing = effect.prepare();
      decoding.complete();
      await preparing;
      host.onTrigger = () async => EffectStart.accepted;
      expect(await effect.trigger(), isTrue);
      await effect.dispose();
    },
  );

  testWidgets('timed-out decode releases the owner and allows a retry', (
    tester,
  ) async {
    final pending = Completer<void>();
    host.onLoad = () => pending.future;
    final effect = SoundEffect.asset('tick');
    final failure = expectLater(
      effect.prepare(),
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump(const Duration(seconds: 11));
    await failure;
    host.onLoad = null;
    await effect.prepare();
    pending.complete();
    expect(await effect.trigger(), isTrue);
    await effect.dispose();
    expect(host.calls, ['load', 'dispose', 'load', 'trigger', 'dispose']);
  });
}
