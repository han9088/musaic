import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/services/album_tick_sound.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
