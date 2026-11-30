import 'package:material_ui/material_ui.dart';

typedef ProjectedQuad = (
  Offset topLeft,
  Offset topRight,
  Offset bottomRight,
  Offset bottomLeft,
);

/// Maps the four corners of a rectangle at the origin onto a projected quad.
Matrix4? projectRectToQuad(Size size, ProjectedQuad quad) {
  final (tl, tr, br, bl) = quad;
  final right = tr - br;
  final bottom = bl - br;
  final delta = tl - tr + br - bl;
  final det = right.dx * bottom.dy - bottom.dx * right.dy;
  if (!det.isFinite || det.abs() < 1e-8 || size.isEmpty) return null;
  final gx = (delta.dx * bottom.dy - bottom.dx * delta.dy) / det;
  final gy = (right.dx * delta.dy - delta.dx * right.dy) / det;
  final x = (tr * (1 + gx) - tl) / size.width;
  final y = (bl * (1 + gy) - tl) / size.height;
  return Matrix4.identity()
    ..setEntry(0, 0, x.dx)
    ..setEntry(0, 1, y.dx)
    ..setEntry(0, 3, tl.dx)
    ..setEntry(1, 0, x.dy)
    ..setEntry(1, 1, y.dy)
    ..setEntry(1, 3, tl.dy)
    ..setEntry(3, 0, gx / size.width)
    ..setEntry(3, 1, gy / size.height);
}
