import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../ui/bottom_sheet/scope/bottom_sheet_scope.dart';

/// Composites the static shadow independently of the album plane.
class CanvasPerspectiveShadow extends StatelessWidget {
  const CanvasPerspectiveShadow({
    super.key,
    required this.angle,
    this.coverFlowProgress,
  });

  final Offset angle;
  final Animation<double>? coverFlowProgress;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final active = TickerMode.valuesOf(context).enabled;
    final current = ModalRoute.isCurrentOf(context) != false;
    final sheets = BottomSheetScope.maybeOf(context);
    Widget shadow = RepaintBoundary(
      child: CustomPaint(painter: CanvasPerspectiveShadowPainter(angle)),
    );
    if (coverFlowProgress case final progress?) {
      shadow = FadeTransition(
        opacity: ReverseAnimation(progress),
        child: shadow,
      );
    }
    return ListenableBuilder(
      listenable: sheets ?? kAlwaysDismissedAnimation,
      child: IgnorePointer(child: shadow),
      builder: (_, child) => AnimatedOpacity(
        opacity:
            active && current && sheets?.sheetStore.snapshot.isPresented != true
            ? 1
            : 0,
        duration: active && !reduceMotion
            ? const Duration(milliseconds: 320)
            : Duration.zero,
        curve: Curves.easeInOut,
        child: child,
      ),
    );
  }
}

/// A single soft inner shadow around the static canvas viewport.
class CanvasPerspectiveShadowPainter extends CustomPainter {
  const CanvasPerspectiveShadowPainter(this.angle);

  final Offset angle;

  static const _sideSteps = 48;
  static const _bandCount = 28;
  static const _corners = [
    Offset(-1, -1),
    Offset(1, -1),
    Offset(1, 1),
    Offset(-1, 1),
  ];
  // Sample more densely near corners and near the lip of the shadow.
  static final _outline = [
    for (var side = 0; side < _corners.length; side++)
      for (var step = 0; step < _sideSteps; step++)
        Offset.lerp(
          _corners[side],
          _corners[(side + 1) % _corners.length],
          .5 - .5 * math.cos(math.pi * step / _sideSteps),
        )!,
  ];
  static final _strip = _buildStrip();

  static Uint16List _buildStrip() {
    final indices = <int>[];
    for (var band = 0; band < _bandCount; band++) {
      // The closed strip ends at the first vertex of the next band.
      for (var i = 0; i <= _outline.length; i++) {
        final outer = band * _outline.length + i % _outline.length;
        indices
          ..add(outer)
          ..add(outer + _outline.length);
      }
    }
    return Uint16List.fromList(indices);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final half = size.center(Offset.zero);
    final reference = math.min(size.shortestSide, 640.0);
    final slope = Offset(
      -math.sin(angle.dy),
      math.sin(angle.dx) * math.cos(angle.dy),
    );
    final extent = slope.dx.abs() * half.dx + slope.dy.abs() * half.dy;
    final depthScale = extent == 0 ? 0.0 : slope.distance / extent;
    final count = (_bandCount + 1) * _outline.length;
    final positions = Float32List(count * 2);
    final colors = Int32List(count);
    var vertex = 0;
    for (var band = 0; band <= _bandCount; band++) {
      final t = band / _bandCount;
      final inset = reference * .42 * t * t;
      for (final point in _outline) {
        final x = point.dx * (half.dx - inset);
        final y = point.dy * (half.dy - inset);
        final depth = (.5 + (slope.dx * x + slope.dy * y) * depthScale).clamp(
          0.0,
          1.0,
        );
        positions[2 * vertex] = half.dx + x;
        positions[2 * vertex + 1] = half.dy + y;
        colors[vertex++] = _alphaAt(x, y, half, reference, depth) << 24;
      }
    }
    final mesh = ui.Vertices.raw(
      ui.VertexMode.triangleStrip,
      positions,
      colors: colors,
      indices: _strip,
    );
    canvas.drawVertices(mesh, BlendMode.dst, Paint());
    mesh.dispose();
  }

  static int _alphaAt(
    double x,
    double y,
    Offset half,
    double reference,
    double depth,
  ) {
    // Ease the extra width into both lower corners across the same contour.
    final lowerCorner = math.max(0.0, y / half.dy) * (x / half.dx);
    final spread =
        reference *
        (.011 + .057 * depth * depth + .0045 * lowerCorner * lowerCorner);
    final dx = (half.dx - x.abs()) / spread;
    final dy = (half.dy - y.abs()) / spread;
    // Each opacity contour turns through a quarter circle tangent to its
    // straight sides. Measuring in units of spread widens the arc with them.
    // The diagonal fade stays fixed. A smaller fillet brings the straight
    // sides farther into the same fade, connecting the two corners.
    const radius = 4.0;
    const diagonalInset = radius * (1 - math.sqrt1_2);
    final gap = (dx - dy).abs();
    var inset = math.min(dx, dy);
    if (gap < radius) {
      inset =
          (dx + dy) * .5 -
          radius +
          .5 * math.sqrt(2 * radius * radius - gap * gap);
    }
    // The rounded contour through every outer corner has inset -diagonalInset.
    final fade = ((inset + diagonalInset) / 5.45).clamp(0.0, 1.0);
    final opacity = (1 - fade) * (1 - fade) * (1 + 2 * fade);
    // Lift the middle of the gradient so it stays visible over album artwork.
    return (245 * opacity * (1 + .20 * (1 - opacity))).round();
  }

  @override
  bool shouldRepaint(CanvasPerspectiveShadowPainter oldDelegate) =>
      oldDelegate.angle != angle;
}
