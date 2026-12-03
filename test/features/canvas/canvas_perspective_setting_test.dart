import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/app/app.dart';
import 'package:musaic/features/canvas/canvas_perspective_setting.dart';
import 'package:musaic/features/canvas/canvas_perspective_shadow.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/storage/session/app_session_store.dart';
import 'package:musaic/storage/settings/canvas_perspective_preference.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:musaic/features/canvas/portrait_tilt.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/music/playback/now_playing_capsule.dart';
import 'package:musaic/ui/bottom_sheet/bottom_sheet.dart';
import 'package:musaic/ui/theme/app_colors.dart';
import 'package:musaic/ui/widgets/app_selection_dot.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signals_flutter/signals_flutter.dart';

void main() {
  setUp(() {
    final preferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);
  });

  testWidgets(
    'pad pulses follow the applied drag and stop at the tilt limit',
    (tester) async {
      const channel = MethodChannel('pulsar');
      final pulses = <({double amplitude, double sharpness})>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'RealtimeComposer_playDiscrete');
        pulses.add((
          amplitude: call.arguments['amplitude'] as double,
          sharpness: call.arguments['frequency'] as double,
        ));
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final preference = CanvasPerspectivePreference();
      final angle = signal(Offset.zero);
      addTearDown(preference.dispose);
      addTearDown(angle.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: BottomSheetProvider(
            child: Scaffold(
              body: CanvasPerspectiveSetting(
                preference: preference,
                angle: angle,
                onChanged: (value) => angle.value = value,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Static perspective'));
      await tester.pumpAndSettle();
      final pad = find.byKey(const ValueKey('canvas-perspective-pad'));
      final drag = await tester.startGesture(tester.getCenter(pad));
      var time = Duration.zero;
      Future<void> move(double x, double y, {int ms = 50}) async {
        time += Duration(milliseconds: ms);
        await drag.moveBy(Offset(x, y), timeStamp: time);
        await tester.pump();
      }

      await move(40, 0); // Acquire the pan gesture.
      pulses.clear();
      await move(40, 0);
      final right = pulses.single;
      await move(40, 0, ms: 5);
      expect(pulses, hasLength(1));
      await move(-40, 0);
      final left = pulses.last;
      expect(left.amplitude, lessThan(right.amplitude));
      await move(0, -40);
      final up = pulses.last;
      await move(0, 48);
      expect(pulses.last.sharpness, lessThan(up.sharpness));
      await move(40, -40);
      expect(
        pulses.last.amplitude,
        inExclusiveRange(up.amplitude, right.amplitude),
      );
      expect(
        pulses.last.sharpness,
        inExclusiveRange(right.sharpness, up.sharpness),
      );
      await drag.up();

      pulses.clear();
      await tester.tap(find.byTooltip('Reset'));
      await tester.pumpAndSettle();
      expect(find.text('0°'), findsNWidgets(2));
      expect(pulses, isEmpty);
      final edge = await tester.startGesture(tester.getCenter(pad));
      await edge.moveBy(const Offset(40, 0));
      await edge.moveBy(Offset(tester.getSize(pad).width, 0), timeStamp: time);
      await tester.pump();
      final atLimit = pulses.length;
      expect(atLimit, greaterThan(0));
      await edge.moveBy(
        const Offset(80, 0),
        timeStamp: time + const Duration(seconds: 1),
      );
      await edge.cancel();
      await tester.pump(const Duration(seconds: 1));
      expect(pulses, hasLength(atLimit));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  test('older or incomplete perspective data preserves the saved canvas', () {
    for (final entry in [
      '',
      ',"perspective":{"yaw":0.2}',
      ',"perspective":false',
    ]) {
      final session = AppSessionCodec.decode(
        '{"version":1,"canvas":{"scale":1.5,"x":12,"y":-7$entry}}',
      );
      expect(session?.canvas?.perspective, Offset.zero);
      expect(session?.canvas?.scale, 1.5);
      expect(session?.canvas?.y, -7);
    }
  });

  test('restores both legacy perspective choices', () async {
    final store = SharedPreferencesAsync();
    final preference = CanvasPerspectivePreference();
    addTearDown(preference.dispose);
    for (final mode in [
      CanvasPerspectiveMode.fixed,
      CanvasPerspectiveMode.sensor,
    ]) {
      await store.setBool(
        'settings.canvas_perspective_follows_sensor',
        mode == CanvasPerspectiveMode.sensor,
      );
      await preference.restore();
      expect(preference.mode.value, mode);
    }
  });

  testWidgets('only sensor perspective responds to device motion', (
    tester,
  ) async {
    final events = StreamController<AccelerometerEvent>.broadcast();
    addTearDown(events.close);
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const staticAngle = Offset(.2, -.1);

    Future<void> setMode(CanvasPerspectiveMode mode) => tester.pumpWidget(
      MaterialApp(
        home: PortraitTilt(
          events: events.stream,
          enabled: mode != CanvasPerspectiveMode.off,
          sensorEnabled: mode == CanvasPerspectiveMode.sensor,
          baseAngle: mode == CanvasPerspectiveMode.sensor
              ? Offset.zero
              : staticAngle,
          child: const SizedBox.expand(),
        ),
      ),
    );
    Transform plane() => tester.widget<Transform>(
      find.byKey(const ValueKey('portrait-sensor-plane')),
    );
    double pitch() => plane().transform.entry(2, 1);
    Future<void> sample(double y, double z, {int count = 1}) async {
      for (var i = 0; i < count; i++) {
        events.add(AccelerometerEvent(0, y, z, DateTime.now()));
        await tester.pump(const Duration(milliseconds: 32));
      }
    }

    await setMode(CanvasPerspectiveMode.sensor);
    expect(events.hasListener, isTrue);
    await sample(9.81, 0, count: 4);
    await sample(8, 5.7, count: 20);
    expect(pitch().abs(), greaterThan(.05));

    await setMode(CanvasPerspectiveMode.fixed);
    expect(events.hasListener, isFalse);
    final staticPitch = PortraitTilt.projection(
      staticAngle,
      const Size(400, 800),
    ).entry(2, 1);
    expect(pitch(), staticPitch);
    await sample(0, 9.81, count: 20);
    expect(pitch(), staticPitch);

    await setMode(CanvasPerspectiveMode.sensor);
    expect(events.hasListener, isTrue);
    await sample(8, 5.7, count: 4);
    expect(pitch(), 0);
    await sample(9.81, 0, count: 20);
    expect(pitch().abs(), greaterThan(.05));

    await setMode(CanvasPerspectiveMode.off);
    expect(events.hasListener, isFalse);
    expect(plane().transform.isIdentity(), isTrue);
    expect(find.byType(CanvasPerspectiveShadow), findsNothing);
    await sample(0, 9.81, count: 20);
    expect(plane().transform.isIdentity(), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'the pad previews locally and restores the applied angle after reopening',
    (tester) async {
      addTearDown(tester.pump);
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      const directories = MethodChannel('com.deskbtm.muasic.query/directories');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(directories, (_) async => false);
      addTearDown(() => messenger.setMockMethodCallHandler(directories, null));
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      final store = LocalAppSessionStore();

      Future<void> open(AppSession? initial) async {
        await tester.pumpWidget(
          MusaicApp(sessionStore: store, initialSession: initial),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
      }

      await open(null);
      Future<void> finishTransition() async {
        for (var frame = 0; frame < 90; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      final capsule = find.byType(NowPlayingCapsule);
      final home = BottomSheetScope.of(tester.element(capsule));
      await tester.drag(capsule, const Offset(0, -140));
      await finishTransition();
      final homeSheet = home.sheets.single;
      expect(homeSheet.options.snapPoints, const [
        BottomSheetDetent.fraction(.38),
        BottomSheetDetent.fraction(.78),
      ]);
      expect(homeSheet.options.maxDragDetent, isNull);
      expect(homeSheet.options.extendBodyBehindHandle, isFalse);
      final homeHandle = find.descendant(
        of: find.byKey(ValueKey(homeSheet.id)),
        matching: find.byType(BottomSheetHandle),
      );
      final homeFirst = home.hostSheetTopY.value;
      final canvas = find.byType(AlbumCanvasViewport);
      final canvasAtFirst = tester.getBottomLeft(canvas).dy;
      final homeDrag = await tester.startGesture(tester.getCenter(homeHandle));
      await homeDrag.moveBy(const Offset(0, -40));
      await tester.pump();
      await homeDrag.moveBy(const Offset(0, -120));
      await tester.pump();
      final sheetDelta = tester.getTopLeft(homeHandle).dy - homeFirst;
      final canvasDelta = tester.getBottomLeft(canvas).dy - canvasAtFirst;
      expect(sheetDelta, lessThan(-100));
      expect(canvasDelta, closeTo(sheetDelta, .5));
      await homeDrag.moveBy(const Offset(0, -160));
      await homeDrag.up();
      await finishTransition();
      final homeSecond = home.hostSheetTopY.value;
      expect(homeSecond, lessThan(homeFirst - 200));
      expect(
        tester.getBottomLeft(canvas).dy - canvasAtFirst,
        closeTo(homeSecond - homeFirst, .5),
      );
      final music = find.widgetWithText(ListTile, 'Music');
      await tester.ensureVisible(music);
      await tester.tap(music);
      await finishTransition();
      expect(find.text('Perspective'), findsOneWidget);
      final sensor = find.widgetWithText(ListTile, 'Follow device motion');
      final perspective = find.widgetWithText(ListTile, 'Static perspective');
      final off = find.widgetWithText(ListTile, 'Off');
      final description = find.text('Adds a shadow around the canvas edges');
      expect(tester.widget<Text>(description).style?.fontSize, 12);
      bool selected(Finder row) => tester.widget<ListTile>(row).selected;
      PortraitTilt canvasTilt() => tester.widget<PortraitTilt>(
        find.byType(PortraitTilt, skipOffstage: false),
      );
      Offset canvasAngle() => canvasTilt().baseAngle;
      expect(selected(sensor), isTrue);
      expect(selected(perspective), isFalse);
      expect(selected(off), isFalse);
      expect(canvasTilt().sensorEnabled, isTrue);
      await tester.ensureVisible(perspective);
      await tester.tap(perspective);
      await finishTransition();
      final pad = find.byKey(const ValueKey('canvas-perspective-pad'));
      final engine = BottomSheetScope.of(tester.element(pad));
      final options = engine.sheets.single.options;
      expect(options.mode, BottomSheetMode.push);
      expect(options.theme.sheetBackgroundColor, AppColors.sheetBackground);
      expect(options.theme.letterboxColor, AppColors.sheetHostBackground);
      expect(options.snapPoints, const [BottomSheetDetent.fraction(.38)]);
      expect(options.enableDynamicSizing, isFalse);
      final handle = find.descendant(
        of: find.byKey(ValueKey(engine.sheets.single.id)),
        matching: find.byType(BottomSheetHandle),
      );
      final top = tester.getTopLeft(handle).dy;
      final drag = await tester.startGesture(tester.getCenter(handle));
      await drag.moveBy(const Offset(0, -120));
      await tester.pump();
      expect(tester.getTopLeft(handle).dy, closeTo(top, .5));
      await drag.up();
      await finishTransition();
      expect(find.byTooltip('Close'), findsNothing);
      expect(find.text('0°'), findsNWidgets(2));
      final preview = find
          .descendant(of: pad, matching: find.byType(CustomPaint))
          .first;
      CustomPainter grid() => tester.widget<CustomPaint>(preview).painter!;
      final neutral = grid();
      final bounds = tester.getRect(pad);
      final panel = find
          .ancestor(of: pad, matching: find.byType(Material))
          .first;
      expect(bounds, tester.getRect(panel));
      expect(tester.getRect(preview), bounds);
      expect(bounds.top, closeTo(top, .5));
      final reset = find.byTooltip('Reset');
      final resetPosition = tester.getCenter(reset);
      expect(tester.getBottomLeft(reset).dy, closeTo(bounds.bottom - 24, .5));
      // Start below the controls, inside the bottom safe area.
      await tester.dragFrom(
        bounds.bottomLeft + const Offset(20, -8),
        const Offset(65, -45),
      );
      await tester.pump();
      expect(grid().shouldRepaint(neutral), isTrue);
      expect(tester.getCenter(reset), resetPosition);
      expect(canvasAngle(), Offset.zero);
      expect(canvasTilt().sensorEnabled, isFalse);
      await tester.binding.handlePopRoute();
      await finishTransition();
      expect(pad, findsNothing);
      final angle = canvasAngle();
      expect(angle.dx, greaterThan(0));
      expect(angle.dy, greaterThan(0));
      expect((await store.read())?.canvas?.perspective, angle);
      expect(selected(perspective), isTrue);
      expect(selected(sensor), isFalse);
      final dot = find.descendant(
        of: perspective,
        matching: find.byType(AppSelectionDot),
      );
      expect(
        tester.getCenter(dot).dy,
        closeTo(tester.getCenter(perspective).dy, .5),
      );
      await tester.ensureVisible(off);
      await tester.tap(off);
      await finishTransition();
      expect(selected(off), isTrue);
      expect(selected(sensor), isFalse);
      expect(selected(perspective), isFalse);
      expect(canvasTilt().enabled, isFalse);
      expect(canvasTilt().sensorEnabled, isFalse);
      expect(canvasAngle(), Offset.zero);
      expect((await store.read())?.canvas?.perspective, angle);
      await tester.ensureVisible(sensor);
      await tester.tap(sensor);
      await finishTransition();
      expect(selected(sensor), isTrue);
      expect(selected(perspective), isFalse);
      expect(canvasTilt().sensorEnabled, isTrue);
      expect(canvasAngle(), Offset.zero);
      expect((await store.read())?.canvas?.perspective, angle);
      await tester.ensureVisible(perspective);
      await tester.tap(perspective);
      await finishTransition();
      expect(grid().shouldRepaint(neutral), isTrue);
      await tester.tap(reset);
      await tester.pump();
      expect(grid().shouldRepaint(neutral), isFalse);
      expect(canvasAngle(), angle);
      // Start level with the handle, near the right edge of the sheet.
      await tester.dragFrom(
        bounds.topRight + const Offset(-25, 12),
        const Offset(-65, 45),
      );
      await tester.pump();
      await tester.tapAt(const Offset(10, 30));
      await finishTransition();
      final savedAngle = canvasAngle();
      expect(savedAngle.dx, lessThan(0));
      expect(savedAngle.dy, lessThan(0));
      await tester.ensureVisible(off);
      await tester.tap(off);
      await finishTransition();
      await tester.binding.handlePopRoute();
      await finishTransition();
      expect(home.sheets.single.id, homeSheet.id);
      expect(home.hostSheetTopY.value, closeTo(homeSecond, .5));
      await tester.drag(homeHandle, const Offset(0, 320));
      await finishTransition();
      expect(home.hostSheetTopY.value, closeTo(homeFirst, .5));
      await tester.drag(homeHandle, const Offset(0, 220));
      await finishTransition();
      expect(home.sheets, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await open(await store.read());
      expect(canvasAngle(), Offset.zero);
      expect(canvasTilt().enabled, isFalse);
      expect(canvasTilt().sensorEnabled, isFalse);
      expect((await store.read())?.canvas?.perspective, savedAngle);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
