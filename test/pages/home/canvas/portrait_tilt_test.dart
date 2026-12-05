import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/canvas/canvas_perspective_shadow.dart';
import 'package:musaic/features/canvas/portrait_tilt.dart';
import 'package:sensors_plus/sensors_plus.dart';

void main() {
  testWidgets(
    'freezes the displayed sensor projection during a wave and resumes following',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gravity = StreamController<AccelerometerEvent>.broadcast();
      final gyro = StreamController<GyroscopeEvent>.broadcast();
      addTearDown(gravity.close);
      addTearDown(gyro.close);
      Future<void> show(bool freeze) => tester.pumpWidget(
        MaterialApp(
          home: PortraitTilt(
            events: gravity.stream,
            rotations: gyro.stream,
            freezeSensor: freeze,
            child: const SizedBox.expand(),
          ),
        ),
      );
      var time = DateTime.utc(2026);
      Future<void> sample(double degrees) async {
        time = time.add(const Duration(milliseconds: 32));
        final angle = degrees * math.pi / 180;
        gravity.add(
          AccelerometerEvent(
            0,
            9.81 * math.sin(angle),
            9.81 * math.cos(angle),
            time,
          ),
        );
        await tester.pump(const Duration(milliseconds: 32));
      }

      Matrix4 plane() => tester
          .widget<Transform>(
            find.byKey(const ValueKey('portrait-sensor-plane')),
          )
          .transform;

      await show(false);
      for (var i = 0; i < 5; i++) {
        await sample(60);
      }
      for (var i = 0; i < 10; i++) {
        await sample(76);
      }
      final held = plane().clone();
      expect(held.entry(2, 1).abs(), greaterThan(.001));
      await show(true);
      expect(gravity.hasListener, isFalse);
      expect(gyro.hasListener, isFalse);
      await sample(42);
      await tester.pump(const Duration(seconds: 2));
      expect(plane().storage, orderedEquals(held.storage));
      await show(false);
      expect(gravity.hasListener, isTrue);
      expect(gyro.hasListener, isTrue);
      for (var i = 0; i < 30; i++) {
        await sample(47);
      }
      expect(plane().entry(2, 1), isNot(closeTo(held.entry(2, 1), .02)));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('static perspective shades the full rim by local depth', (
    tester,
  ) async {
    const width = 240;
    const height = 360;
    const rasterScale = 3;
    tester.view.physicalSize = const Size(240, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final viewport = GlobalKey();
    final events = StreamController<AccelerometerEvent>.broadcast();
    addTearDown(events.close);

    Future<ByteData> sample(Offset angle, {bool sensorEnabled = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: viewport,
            child: PortraitTilt(
              baseAngle: angle,
              sensorEnabled: sensorEnabled,
              events: events.stream,
              child: const OverflowBox(
                minWidth: 480,
                maxWidth: 480,
                minHeight: 720,
                maxHeight: 720,
                child: ColoredBox(color: Colors.white),
              ),
            ),
          ),
        ),
      );
      return (await tester.runAsync(() async {
        final boundary =
            viewport.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(
          pixelRatio: rasterScale.toDouble(),
        );
        try {
          return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        } finally {
          image.dispose();
        }
      }))!;
    }

    // Compare a logical pixel's coverage at phone resolution.
    int light(ByteData pixels, int x, int y) {
      var total = 0;
      for (var row = 0; row < rasterScale; row++) {
        final start = ((y * rasterScale + row) * width + x) * rasterScale;
        for (var column = 0; column < rasterScale; column++) {
          total += pixels.getUint8((start + column) * 4);
        }
      }
      return (total / (rasterScale * rasterScale)).round();
    }

    // Measure visible width from a chosen boundary inward on the white plane.
    int reach(
      ByteData pixels,
      int x,
      int y,
      int dx,
      int dy, {
      int lightness = 253,
    }) {
      var distance = 0;
      while (distance < width ~/ 2 &&
          light(pixels, x + distance * dx, y + distance * dy) < lightness) {
        distance++;
      }
      return distance;
    }

    final flat = await sample(Offset.zero);
    final flatWidth = reach(flat, 0, height ~/ 2, 1, 0);
    expect(flatWidth, inInclusiveRange(22, 26));
    expect(reach(flat, width - 1, height ~/ 2, -1, 0), flatWidth);
    expect(reach(flat, width ~/ 2, 0, 0, 1), closeTo(flatWidth, 1));
    expect(reach(flat, width ~/ 2, height - 1, 0, -1), closeTo(flatWidth, 1));
    final rim = light(flat, 0, height ~/ 2);
    expect(rim, inInclusiveRange(33, 41));
    // The lit opening is convex through each bend. Separate circular corner
    // spots leave a darker patch halfway between these two edge samples.
    for (final (x, y, dx, dy) in [
      (0, 0, 1, 1),
      (width - 1, 0, -1, 1),
      (0, height - 1, 1, -1),
      (width - 1, height - 1, -1, -1),
    ]) {
      int corner(int u, int v) => light(flat, x + dx * u, y + dy * v);
      expect(
        corner(22, 22),
        greaterThan(math.max(corner(8, 36), corner(36, 8))),
      );
      expect(corner(12, 16), greaterThan(corner(4, 4)));
      expect(corner(12, 16), closeTo(corner(16, 12), 2));
      expect(corner(12, 16), lessThan(corner(24, 24)));
      expect(corner(50, 50), 255);
      // Follow one circular contour from the horizontal tangent through
      // its 45-degree point to the vertical tangent.
      final radius = dy > 0 ? 24 : 27;
      final tangent = corner(4 + radius, 4);
      for (final degrees in [22.5, 44.0, 46.0, 67.5, 90.0]) {
        final angle = degrees * math.pi / 180;
        final u = 4 + (radius * (1 - math.sin(angle))).round();
        final v = 4 + (radius * (1 - math.cos(angle))).round();
        expect(corner(u, v), closeTo(tangent, 11), reason: '$x,$y at $degrees');
      }
    }
    for (final (x, dx) in [(0, 1), (width - 1, -1)]) {
      final upper = reach(flat, x, 0, dx, 1, lightness: 128);
      final lower = reach(flat, x, height - 1, dx, -1, lightness: 128);
      expect(lower, greaterThanOrEqualTo(upper + 2));
    }
    expect(light(flat, width ~/ 2, height ~/ 2), 255);

    final left = await sample(const Offset(0, .45));
    final farWidth = reach(left, 0, height ~/ 2, 1, 0);
    final nearWidth = reach(left, width - 1, height ~/ 2, -1, 0);
    expect(farWidth, greaterThan(flatWidth * 1.65));
    expect(nearWidth, inInclusiveRange(1, flatWidth - 1));
    expect(light(left, 5, height ~/ 2), lessThan(65));
    expect(light(left, width - 6, height ~/ 2), greaterThan(140));
    // The first logical pixel includes more of the falloff on the narrow side.
    expect(light(left, 0, height ~/ 2), closeTo(rim, 6));
    expect(light(left, width - 1, height ~/ 2), closeTo(rim, 11));
    final right = await sample(const Offset(0, -.45));
    expect(reach(right, width - 1, height ~/ 2, -1, 0), closeTo(farWidth, 1));
    expect(reach(right, 0, height ~/ 2, 1, 0), closeTo(nearWidth, 1));

    // On a diagonal even a single edge has a changing depth along its length.
    final diagonal = await sample(const Offset(-.28, -.37));
    // Stay clear of the side bands when measuring the top edge inward.
    final xs = [width ~/ 4, width ~/ 2, 3 * width ~/ 4];
    final widths = [for (final x in xs) reach(diagonal, x, 0, 0, 1)];
    expect(widths[0], lessThan(widths[1]));
    expect(widths[1], lessThan(widths[2]));
    expect(light(diagonal, xs[1], 0), closeTo(rim, 5));
    // A few pixels inside every straight side there must still be a visible
    // bridge between corners, even when the recessed corner changes sides.
    for (final pixels in [
      flat,
      left,
      right,
      diagonal,
      await sample(const Offset(.28, .37)),
    ]) {
      for (final fraction in [.25, .5, .75]) {
        final x = (width * fraction).round();
        final y = (height * fraction).round();
        for (final (edge, inside) in [
          (light(pixels, x, 0), light(pixels, x, 2)),
          (light(pixels, x, height - 1), light(pixels, x, height - 3)),
          (light(pixels, 0, y), light(pixels, 2, y)),
          (light(pixels, width - 1, y), light(pixels, width - 3, y)),
        ]) {
          expect(edge, lessThan(49));
          expect(inside, inInclusiveRange(edge, 102));
        }
      }
    }
    // All four corners share the same peak, including the raised corner.
    for (final (x, y, dx, dy) in [
      (0, 0, 1, 1),
      (width - 1, 0, -1, 1),
      (0, height - 1, 1, -1),
      (width - 1, height - 1, -1, -1),
    ]) {
      expect(light(diagonal, x + dx, y), closeTo(255 - 245, 6));
      expect(light(diagonal, x, y + dy), closeTo(255 - 245, 6));
    }
    expect(light(diagonal, width ~/ 2, height ~/ 2), 255);
    // The recessed corner casts farther into the canvas than the raised one.
    expect(light(diagonal, width - 25, 24), lessThan(155));
    expect(light(diagonal, 24, height - 25), greaterThan(245));

    // Repainting the canvas transform must reuse the static shadow picture.
    final shadow = tester.renderObject<RenderCustomPaint>(
      find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            widget.painter is CanvasPerspectiveShadowPainter,
      ),
    );
    final boundary = shadow.parent! as RenderRepaintBoundary;
    final picture = (boundary.debugLayer!.firstChild! as PictureLayer).picture;
    expect(picture, isNotNull);
    final plane = tester.renderObject<RenderTransform>(
      find.byKey(const ValueKey('portrait-sensor-plane')),
    );
    for (var frame = 0; frame < 60; frame++) {
      plane.markNeedsPaint();
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        (boundary.debugLayer!.firstChild! as PictureLayer).picture,
        same(picture),
      );
    }

    final sensor = await sample(Offset.zero, sensorEnabled: true);
    for (final (x, y) in [(0, 0), (0, height ~/ 2), (width - 1, height - 1)]) {
      expect(light(sensor, x, y), 255);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
        for (var i = 0; i < 4; i++) {
          expect(motion.update(0, 9.81, 0), Offset.zero);
        }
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

  for (final useGyro in [false, true]) {
    test('eight tilt directions match frame by frame (gyro: $useGyro)', () {
      const radians = math.pi / 180;
      const grip = 25 * radians;
      final steps = [
        ...List.filled(5, 0.0), // Calibrate, then lean 14°, hold, and reverse.
        ...List.filled(7, 2.0),
        ...List.filled(33, 0.0),
        ...List.filled(14, -2.0),
        ...List.filled(31, 0.0),
      ];
      final reference = <double>[];
      for (var bearing = 0; bearing < 360; bearing += 45) {
        final direction = Offset.fromDirection(bearing * radians);
        final motion = PortraitTiltMotion();
        var degrees = 0.0;
        for (final (frame, step) in steps.indexed) {
          degrees += step;
          final angle = degrees * radians;
          final x = -direction.dy * math.sin(angle);
          final y = math.cos(angle);
          final time = DateTime(2026).add(Duration(milliseconds: frame * 32));
          final rate = direction * (step * radians / .032);
          final result = motion.update(
            9.81 * (x * math.cos(grip) + y * math.sin(grip)),
            9.81 * (y * math.cos(grip) - x * math.sin(grip)),
            -9.81 * direction.dx * math.sin(angle),
            time: time,
            rotation: useGyro
                ? GyroscopeEvent(rate.dx, rate.dy, 0, time)
                : null,
          )!;
          if (bearing == 0) reference.add(result.dx);
          expect(
            (result - direction * reference[frame]).distance,
            lessThan(1e-8),
            reason: 'bearing $bearing°, frame $frame',
          );
        }
        expect(reference.last / radians, closeTo(-7, .3));
      }
    });
  }

  test('calibrates flat devices, rejects shakes and recalibrates', () {
    final motion = PortraitTiltMotion();
    for (var i = 0; i < 4; i++) {
      expect(motion.update(0, 0, 9.81), Offset.zero);
    }
    final angle = motion.update(0, 4, 8.96)!;
    expect(angle.dx, greaterThan(0));
    expect(motion.update(double.nan, 0, 0), isNull);
    expect(motion.update(0, 0, 0), isNull);
    expect(motion.update(30, 30, 30), isNull);
    motion.reset();
    expect(motion.update(0, 4, 8.96), Offset.zero);
  });

  test('keeps following when the device is already moving on return', () {
    final motion = PortraitTiltMotion();
    Offset angle = Offset.zero;
    for (var degree = 0; degree <= 100; degree += 4) {
      final radians = degree * math.pi / 180;
      angle = motion.update(
        0,
        9.81 * math.cos(radians),
        9.81 * math.sin(radians),
      )!;
    }
    expect(angle.distance, greaterThan(.03));
    final settled = 100 * math.pi / 180;
    for (var i = 0; i < 30; i++) {
      angle = motion.update(
        0,
        9.81 * math.cos(settled),
        9.81 * math.sin(settled),
      )!;
    }
    expect(
      angle,
      Offset.zero,
      reason: 'a long return must not anchor mid-turn',
    );
    for (var i = 0; i < 30; i++) {
      angle = motion.update(0, 9.81, 0)!;
    }
    expect(angle.distance, greaterThan(.1));
  });

  testWidgets('a held tilt stays still through tiny sensor fluctuations', (
    tester,
  ) async {
    final events = StreamController<AccelerometerEvent>.broadcast();
    final rotations = StreamController<GyroscopeEvent>.broadcast();
    addTearDown(events.close);
    addTearDown(rotations.close);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: PortraitTilt(
          events: events.stream,
          rotations: rotations.stream,
          child: const SizedBox.expand(),
        ),
      ),
    );

    var time = DateTime(2026);
    var previousAngle = 60 * math.pi / 180;
    Future<void> sample(double degrees, {bool withGyro = false}) async {
      final angle = degrees * math.pi / 180;
      time = time.add(const Duration(milliseconds: 32));
      if (withGyro) {
        rotations.add(
          GyroscopeEvent((angle - previousAngle) / .032, 0, 0, time),
        );
      }
      previousAngle = angle;
      events.add(
        AccelerometerEvent(
          0,
          9.81 * math.sin(angle),
          9.81 * math.cos(angle),
          time,
        ),
      );
      await tester.pump(const Duration(milliseconds: 32));
    }

    double pitch() => tester
        .widget<Transform>(find.byKey(const ValueKey('portrait-sensor-plane')))
        .transform
        .entry(2, 1);

    for (var i = 0; i < 4; i++) {
      await sample(60);
    }
    for (var i = 0; i < 60; i++) {
      await sample(74);
    }
    expect(math.asin(pitch()) * 180 / math.pi, closeTo(7, .25));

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
    double tremor(int frame) =>
        .40 * math.sin(2 * math.pi * frame / 14) +
        .10 * math.sin(2 * math.pi * frame / 5);
    for (final grip in [60.0, 74.0]) {
      // The hand keeps trembling while the user reaches the new pose.
      for (var i = -60; i < 0; i++) {
        await sample(grip + tremor(i), withGyro: true);
      }
      final held = pitch();
      var largestWobble = 0.0;
      for (var i = 0; i < 96; i++) {
        await sample(grip + tremor(i), withGyro: true);
        largestWobble = math.max(largestWobble, (pitch() - held).abs());
      }
      expect(largestWobble, lessThan(.0001), reason: 'held grip at $grip°');
      for (var i = 1; i <= 40; i++) {
        await sample(grip + i * .05, withGyro: true);
      }
      expect(pitch(), greaterThan(held + .006), reason: 'slow deliberate lean');
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'side lean and upright wrist turns move the canvas in both directions',
    (tester) async {
      final gravity = StreamController<AccelerometerEvent>.broadcast();
      final gyro = StreamController<GyroscopeEvent>.broadcast();
      addTearDown(gravity.close);
      addTearDown(gyro.close);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: PortraitTilt(
            events: gravity.stream,
            rotations: gyro.stream,
            child: const SizedBox.expand(),
          ),
        ),
      );
      var time = DateTime(2026);
      Future<void> move(int frames, {double lean = 0, double? turn}) async {
        final angle = lean * math.pi / 180;
        for (var i = 0; i < frames; i++) {
          time = time.add(const Duration(milliseconds: 32));
          if (turn != null) gyro.add(GyroscopeEvent(0, turn, 0, time));
          gravity.add(
            AccelerometerEvent(
              9.81 * math.sin(angle),
              9.81 * math.cos(angle),
              0,
              time,
            ),
          );
          await tester.pump(const Duration(milliseconds: 32));
        }
      }

      double yaw() =>
          math.asin(
            tester
                .widget<Transform>(
                  find.byKey(const ValueKey('portrait-sensor-plane')),
                )
                .transform
                .entry(0, 2),
          ) *
          180 /
          math.pi;
      await move(5);
      await move(35, lean: 14);
      expect(yaw(), closeTo(-7, .35));
      await move(35, lean: -14);
      expect(yaw(), closeTo(7, .35));
      await move(35);
      await move(7, turn: 1.2);
      expect(yaw(), greaterThan(3));
      await move(14, turn: -1.2);
      expect(yaw(), lessThan(-3));
      // A missing final gyro event must not leave the canvas turned.
      await move(130);
      expect(yaw(), closeTo(0, .05));
      await move(7, turn: 1.2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(gyro.hasListener, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await move(6);
      expect(yaw(), 0);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(gyro.hasListener, isFalse);
    },
  );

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
      for (var i = 0; i < 4; i++) {
        sample(0, 9.81, 0);
        await tester.pump(const Duration(milliseconds: 32));
      }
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
