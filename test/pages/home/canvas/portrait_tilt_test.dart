import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/canvas/portrait_tilt.dart';
import 'package:sensors_plus/sensors_plus.dart';

void main() {
  test('overscanned album plane covers every screen corner at every tilt', () {
    for (final size in [
      const Size(390, 844),
      const Size(400, 1800),
      const Size(768, 1024),
      const Size(1024, 2200),
      const Size(2200, 1024),
    ]) {
      final center = size.center(Offset.zero);
      final screen = Offset.zero & size;
      for (final base in [0.0, PortraitTilt.maxBaseAngle]) {
        final padding = PortraitTilt.viewportPadding(
          size,
          baseAngle: Offset(base, 0),
        );
        final painted = Rect.fromLTRB(
          -padding.dx,
          -padding.dy,
          size.width + padding.dx,
          size.height + padding.dy,
        ).inflate(1e-6);
        for (var direction = 0; direction < 360; direction += 5) {
          final angle = Offset.fromDirection(
            direction * math.pi / 180,
            PortraitTiltMotion.maxAngle + base,
          );
          final projection = PortraitTilt.projection(angle, size);
          final polygon = Path()
            ..addPolygon([
              for (final corner in [
                painted.topLeft,
                painted.topRight,
                painted.bottomRight,
                painted.bottomLeft,
              ])
                MatrixUtils.transformPoint(projection, corner - center) +
                    center,
            ], true);
          for (final corner in [
            screen.topLeft,
            screen.topRight,
            screen.bottomRight,
            screen.bottomLeft,
          ]) {
            expect(
              polygon.contains(corner),
              isTrue,
              reason: '$size at $direction degrees leaves $corner uncovered',
            );
          }
        }
      }
    }
  });

  test('all tilt directions stay within 12° and return to neutral', () {
    expect(PortraitTiltMotion.maxAngle, 12 * math.pi / 180);
    for (final x in [-5.0, 0.0, 5.0]) {
      for (final z in [-5.0, 0.0, 5.0]) {
        final motion = PortraitTiltMotion();
        expect(motion.update(0, 9.81, 0), Offset.zero);
        final y = math.sqrt(9.81 * 9.81 - x * x - z * z);
        var angle = Offset.zero;
        for (var i = 0; i < 40; i++) {
          angle = motion.update(x, y, z)!;
          expect(
            angle.distance,
            lessThanOrEqualTo(PortraitTiltMotion.maxAngle + 1e-10),
          );
        }
        expect(angle.dx.sign, -z.sign);
        expect(angle.dy.sign, -x.sign);
        for (var i = 0; i < 60; i++) {
          angle = motion.update(0, 9.81, 0)!;
        }
        expect(angle.distance, lessThan(1e-6));
      }
    }
  });

  test('calibrates flat devices, rejects shakes and recalibrates', () {
    final motion = PortraitTiltMotion();
    expect(motion.update(0, 0, 9.81), Offset.zero);
    final angle = motion.update(0, 4, 8.96)!;
    expect(angle.dx, greaterThan(0));
    expect(motion.update(double.nan, 0, 0), isNull);
    expect(motion.update(0, 0, 0), isNull);
    expect(motion.update(30, 30, 30), isNull);
    motion.reset();
    expect(motion.update(0, 4, 8.96), Offset.zero);
  });

  testWidgets('a held tilt stays still through tiny sensor fluctuations', (
    tester,
  ) async {
    final events = StreamController<AccelerometerEvent>.broadcast();
    addTearDown(events.close);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: PortraitTilt(
          events: events.stream,
          child: const SizedBox.expand(),
        ),
      ),
    );

    Future<void> sample(double degrees) async {
      final angle = degrees * math.pi / 180;
      events.add(
        AccelerometerEvent(
          0,
          9.81 * math.sin(angle),
          9.81 * math.cos(angle),
          DateTime(2026),
        ),
      );
      await tester.pump(const Duration(milliseconds: 32));
    }

    double pitch() => tester
        .widget<Transform>(find.byKey(const ValueKey('portrait-sensor-plane')))
        .transform
        .entry(2, 1);

    await sample(60);
    for (var i = 0; i < 60; i++) {
      await sample(74);
    }
    expect(pitch(), greaterThan(0.07));

    double? heldPitch;
    for (var i = 0; i < 64; i++) {
      await sample(74 + (i % 10 < 5 ? 0.3 : -0.3));
      if (i >= 20) {
        heldPitch ??= pitch();
        expect(pitch(), closeTo(heldPitch, 0.00002));
      }
    }

    for (var i = 0; i <= 60; i++) {
      await sample(74 + i * 0.05);
    }
    expect(pitch(), greaterThan(heldPitch! + 0.009));
    for (var i = 0; i < 60; i++) {
      await sample(60);
    }
    expect(pitch(), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'sensor transform preserves child and suspends outside active portrait',
    (tester) async {
      final events = StreamController<AccelerometerEvent>.broadcast();
      addTearDown(events.close);
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var builds = 0;
      final child = Builder(
        builder: (_) {
          builds++;
          return const SizedBox.expand();
        },
      );
      Widget app({bool reduced = false}) => MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: PortraitTilt(events: events.stream, child: child),
      );
      await tester.pumpWidget(app());
      final before = builds;
      void sample(double x, double y, double z) =>
          events.add(AccelerometerEvent(x, y, z, DateTime.now()));
      Matrix4 matrix() => tester
          .widget<Transform>(
            find.byKey(const ValueKey('portrait-sensor-plane')),
          )
          .transform;
      sample(0, 9.81, 0);
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        sample(4, 8, 4);
        await tester.pump(const Duration(milliseconds: 32));
      }
      await tester.pumpAndSettle();
      expect(matrix().entry(0, 2).abs(), greaterThan(0));
      expect(matrix().entry(2, 1).abs(), greaterThan(0));
      expect(builds, before);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(events.hasListener, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(events.hasListener, isTrue);
      sample(4, 8, 4);
      await tester.pumpAndSettle();
      expect(matrix().entry(0, 2), 0);
      tester.view.physicalSize = const Size(800, 400);
      await tester.pump();
      expect(events.hasListener, isFalse);
      tester.view.physicalSize = const Size(400, 800);
      await tester.pumpWidget(app(reduced: true));
      expect(events.hasListener, isFalse);
      await tester.pumpWidget(const SizedBox());
      expect(events.hasListener, isFalse);
    },
  );
}
