import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/services/album_tick_sound.dart';
import 'package:musaic_audio/musaic_audio.dart' show AndroidSoundPool;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Android keeps playing throughout a scroll with a delayed reply',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('com.deskbtm.musaic.audio.sound_pool');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final delayed = Completer<void>();
      String? owner;
      int loads = 0;
      int starts = 0;
      int stops = 0;
      int disposals = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'load':
            owner = call.arguments['id'] as String;
            expect(call.arguments['asset'], 'assets/sounds/ios_wheel_tick.m4a');
            expect(call.arguments['maxStreams'], 3);
            loads++;
          case 'play':
            expect(call.arguments['id'], owner);
            if (++starts == 1) await delayed.future;
          case 'stop':
            stops++;
          case 'dispose':
            disposals++;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final sound = AlbumTickSound();
      await sound.prepare();
      final first = sound.play(0.5);
      try {
        for (var i = 0; i < 512; i++) {
          await sound.play(0.5);
        }
        await sound.stop();
        await sound.play(1);
        expect(starts, 514);
        expect(stops, 1);
      } finally {
        delayed.complete();
        await first;
        await sound.dispose();
      }
      await sound.play(1);
      expect(starts, 514);
      expect(loads, 1);
      expect(disposals, 1);
    },
  );

  test('disposing a preparing effect cancels the load without playing a stale tick', () async {
    const channel = MethodChannel('com.deskbtm.musaic.audio.sound_pool');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final load = Completer<void>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'load') await load.future;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final effect = AndroidSoundPool.asset('tick');
    final preparing = effect.prepare();
    expect(effect.prepare(), same(preparing));
    expect(await effect.play(), isFalse);
    await effect.dispose();
    await preparing;
    // Some engines deliver the old reply after disposal has already finished.
    load.completeError(PlatformException(code: 'released'));
    expect(await effect.play(), isFalse);
    await effect.dispose();
    expect(calls, ['load', 'dispose']);
  });

  test('recovery prepares once and ignores delayed errors from the previous sample', () async {
    const channel = MethodChannel('com.deskbtm.musaic.audio.sound_pool');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final oldReply = Completer<void>();
    int loads = 0;
    int plays = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'load') loads++;
      if (call.method == 'play') {
        plays++;
        if (plays == 1) await oldReply.future;
        if (plays <= 2) throw PlatformException(code: 'soundPoolNotReady');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final effect = AndroidSoundPool.asset('tick');
    await effect.prepare();
    final delayed = effect.play();
    await effect.play();
    oldReply.completeError(PlatformException(code: 'soundPoolNotReady'));
    await delayed;
    await effect.play();
    await effect.dispose();
    expect(loads, 2);
    expect(plays, 3);
  });

  testWidgets(
    'a lost decoder callback times out, releases the owner, and permits retry',
    (tester) async {
      const channel = MethodChannel('com.deskbtm.musaic.audio.sound_pool');
      final messenger = tester.binding.defaultBinaryMessenger;
      final lost = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (calls.length == 1) await lost.future;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final effect = AndroidSoundPool.asset('tick');
      final timedOut = expectLater(
        effect.prepare(),
        throwsA(isA<TimeoutException>()),
      );
      await tester.pump(const Duration(seconds: 11));
      await timedOut;
      await effect.prepare();
      lost.complete();
      await effect.play();
      await effect.dispose();
      expect(calls, ['load', 'dispose', 'load', 'play', 'dispose']);
    },
  );

  test(
    'macOS forwards a tick while the previous start reply is pending',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('com.deskbtm.musaic.album_tick_sound');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final firstStarted = Completer<void>();
      final firstReply = Completer<bool>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'prepare':
            return 1;
          case 'play':
            if (!firstStarted.isCompleted) {
              firstStarted.complete();
              return firstReply.future;
            }
            return true;
          default:
            return null;
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final sound = AlbumTickSound();
      await sound.prepare();
      expect(calls.map((call) => call.method), ['prepare']);

      final first = sound.play(0.25);
      try {
        await firstStarted.future;
        await sound.play(0.75);
        expect(
          calls
              .where((call) => call.method == 'play')
              .map((call) => call.arguments),
          [
            {'id': 1, 'volume': 0.25},
            {'id': 1, 'volume': 0.75},
          ],
        );
      } finally {
        firstReply.complete(true);
        await first;
        await sound.stop();
        await sound.dispose();
      }

      await sound.play(1);
      expect(calls.last.method, 'dispose');
      expect(calls.last.arguments, 1);
    },
  );
}
