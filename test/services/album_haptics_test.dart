import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/coverflow/album_coverflow.dart';
import 'package:musaic/services/album_haptics.dart';
import 'package:musaic/services/album_tick_sound.dart';
import 'package:musaic/ui/widgets/horizontal_selection_wheel.dart';

import 'recording_effect_host.dart';

class SilentSound extends AlbumTickSound {
  final volumes = <double>[];
  bool prepared = false;
  @override
  Future<void> prepare() async {
    prepared = true;
  }

  @override
  Future<void> play(double volume) async {
    volumes.add(volume);
  }
}

class PendingTickSound extends SilentSound {
  final firstTick = Completer<void>();
  final stopped = Completer<void>();

  @override
  Future<void> play(double volume) async {
    await super.play(volume);
    if (volumes.length == 1) await firstTick.future;
  }

  @override
  Future<void> stop() => stopped.future;
}

class RecordingHaptics extends AlbumHaptics {
  RecordingHaptics() : super(sound: SilentSound());
  final directions = <bool>[];
  final strengths = <double>[];
  bool active = true;
  int disposals = 0;

  @override
  Future<void> tick({required bool movingLeft, double strength = 1}) async {
    if (active) {
      directions.add(movingLeft);
      strengths.add(strength);
    }
  }

  @override
  Future<void> setActive(bool active) async => this.active = active;

  @override
  Future<void> dispose() async => disposals++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Android haptics stop and resume while an audio request is pending',
    () async {
      const channel = MethodChannel('pulsar');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var handle = 0;
      var vibrations = 0;
      var hapticStops = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'Pulsar_hapticSupport':
            return 3;
          case 'PatternComposer_parsePattern':
            return ++handle;
          case 'PatternComposer_play':
            vibrations++;
          case 'Pulsar_stopHaptics':
            hapticStops++;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final sound = PendingTickSound();
      final haptics = AlbumHaptics(sound: sound);
      await haptics.prepare();
      final pending = haptics.tick(movingLeft: true);
      final deactivating = haptics.setActive(false);
      try {
        await Future<void>.delayed(Duration.zero);
        expect(hapticStops, 1);
        await haptics.setActive(true);
        await haptics.tick(movingLeft: false);
        expect(vibrations, 2);
      } finally {
        sound.stopped.complete();
        sound.firstTick.complete();
        await deactivating;
        await pending;
        await haptics.dispose();
      }
    },
  );

  test('macOS keeps sound without calling the mobile haptics plugin', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('pulsar'), (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel('pulsar'),
        null,
      ),
    );
    final sound = SilentSound();
    final haptics = AlbumHaptics(sound: sound);
    await haptics.prepare();
    await haptics.tick(movingLeft: true);
    await haptics.dispose();
    expect(sound.prepared, isTrue);
    expect(sound.volumes, [1.0]);
    expect(calls, isEmpty);
  });

  test('iOS plays a volume-controlled tick sample alongside Pulsar', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final host = RecordingEffectHost()..install();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const pulsar = MethodChannel('pulsar');
    var handles = 0;
    var vibrations = 0;
    var releases = 0;
    messenger.setMockMethodCallHandler(pulsar, (call) async {
      if (call.method == 'Pulsar_hapticSupport') return 3;
      if (call.method == 'PatternComposer_parsePattern') return ++handles;
      if (call.method == 'PatternComposer_play') vibrations++;
      if (call.method == 'PatternComposer_release') releases++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(pulsar, null));
    final systemCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      systemCalls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final haptics = AlbumHaptics();
    await haptics.prepare();
    await haptics.tick(movingLeft: true, strength: .3);
    await haptics.setActive(false);
    await haptics.tick(movingLeft: true);
    await haptics.setActive(true);
    await haptics.tick(movingLeft: false, strength: .9);
    await haptics.dispose();
    await haptics.tick(movingLeft: true);
    expect(host.assets, ['assets/sounds/ios_wheel_tick.m4a']);
    expect(host.volumes, [.3, .9]);
    expect(systemCalls.where((c) => c.method == 'SystemSound.play'), isEmpty);
    expect((handles, vibrations, releases), (10, 2, 10));
  });

  test('iOS continues sampled ticks while a haptic reply stalls', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const pulsar = MethodChannel('pulsar');
    final pending = Completer<void>();
    int hapticPlays = 0;
    final host = RecordingEffectHost()..install();
    int handles = 0;
    messenger.setMockMethodCallHandler(pulsar, (call) async {
      if (call.method == 'Pulsar_hapticSupport') return 3;
      if (call.method == 'PatternComposer_parsePattern') return ++handles;
      if (call.method == 'PatternComposer_play' && ++hapticPlays == 1) {
        await pending.future;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(pulsar, null);
      debugDefaultTargetPlatformOverride = null;
    });
    final haptics = AlbumHaptics();
    await haptics.prepare();
    final first = haptics.tick(movingLeft: true);
    try {
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 256; i++) {
        await haptics.tick(movingLeft: i.isEven);
      }
      expect(host.volumes, hasLength(257));
      expect(hapticPlays, 1);
    } finally {
      pending.complete();
      await first;
      await haptics.dispose();
    }
  });

  test('preloads directional ticks once and releases players', () async {
    const channel = MethodChannel('pulsar');
    final calls = <MethodCall>[];
    var handle = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'Pulsar_hapticSupport') return 3;
          if (call.method == 'PatternComposer_parsePattern') return ++handle;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final sound = SilentSound();
    final haptics = AlbumHaptics(sound: sound);
    await haptics.prepare();
    await haptics.prepare();
    await haptics.tick(movingLeft: true);
    await haptics.tick(movingLeft: false, strength: 0.2);
    expect(sound.volumes, [1.0, 0.2]);
    await haptics.setActive(false);
    await haptics.tick(movingLeft: true);
    await haptics.dispose();
    await haptics.tick(movingLeft: true);
    expect(
      calls.where((c) => c.method == 'PatternComposer_parsePattern'),
      hasLength(10),
    );
    final plays = calls
        .where((c) => c.method == 'PatternComposer_play')
        .toList();
    expect(plays, hasLength(2));
    expect(plays[0].arguments, isNot(plays[1].arguments));
    expect(
      calls.where((c) => c.method == 'PatternComposer_release'),
      hasLength(10),
    );
  });

  testWidgets('wheel ticks once when a drag crosses one index', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final haptics = RecordingHaptics();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 180,
            child: HorizontalSelectionWheel(
              labels: const ['10', '20', '30', '40', '60', '80', '90'],
              selectedIndex: 2,
              onSettled: (_) {},
              semanticLabel: 'Delay',
              semanticValue: (index) => '$index',
              textStyle: const TextStyle(fontSize: 18),
              haptics: haptics,
            ),
          ),
        ),
      ),
    );
    expect(haptics.directions, isEmpty);

    final wheel = find.byType(HorizontalSelectionWheel);
    final gesture = await tester.startGesture(tester.getCenter(wheel));
    await gesture.moveBy(const Offset(-20, 0));
    await gesture.moveBy(const Offset(-28, 0));
    expect(haptics.directions, [true]);
    expect(haptics.strengths.single, inInclusiveRange(0.15, 1.0));
    await gesture.moveBy(const Offset(-2, 0));
    expect(haptics.directions, [true]);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(haptics.directions, [true]);
    expect(haptics.disposals, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(haptics.disposals, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'ticks once per selected album without replaying skipped albums',
    (tester) async {
      final haptics = RecordingHaptics();
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumCoverFlow(
            albums: const [
              {
                'asset': 'assets/albums/02_rooms_without_echo.jpg',
                'artist': 'A',
                'title': 'B',
              },
              {
                'asset': 'assets/albums/02_rooms_without_echo.jpg',
                'artist': 'C',
                'title': 'D',
              },
              {
                'asset': 'assets/albums/02_rooms_without_echo.jpg',
                'artist': 'E',
                'title': 'F',
              },
            ],
            haptics: haptics,
          ),
        ),
      );
      final drag = tester
          .widgetList<GestureDetector>(find.byType(GestureDetector))
          .firstWhere((widget) => widget.onHorizontalDragUpdate != null);
      drag.onHorizontalDragStart!(DragStartDetails());
      void move(double dx) => drag.onHorizontalDragUpdate!(
        DragUpdateDetails(
          delta: Offset(dx, 0),
          primaryDelta: dx,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      move(-40);
      await tester.pump(const Duration(milliseconds: 16));
      expect(haptics.directions, isEmpty);
      move(-30);
      await tester.pump(const Duration(milliseconds: 48));
      expect(haptics.directions, isEmpty);
      move(-40);
      await tester.pump(const Duration(milliseconds: 48));
      expect(haptics.directions, [true]);
      move(-5);
      await tester.pump(const Duration(milliseconds: 16));
      expect(haptics.directions, [true]);
      move(115);
      await tester.pump(const Duration(milliseconds: 48));
      expect(haptics.directions, [true, false]);
      await tester.pump(const Duration(milliseconds: 100));
      expect(haptics.directions, [true, false]);
      move(-1000);
      await tester.pump(const Duration(milliseconds: 48));
      expect(haptics.directions, [true, false, true]);
      await tester.pump(const Duration(milliseconds: 100));
      expect(haptics.directions, [true, false, true]);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
