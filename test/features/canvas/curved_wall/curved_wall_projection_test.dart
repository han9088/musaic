import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/canvas/album_grid_snapshot.dart';
import 'package:musaic/features/canvas/curved_wall/curved_wall_controller.dart';
import 'package:musaic/features/canvas/curved_wall/curved_wall_projection.dart';

void main() {
  const size = Size(390, 844);
  late TransformationController transform;
  late CurvedWallController wall;

  setUp(() {
    transform = TransformationController(
      Matrix4.translationValues(-32, 54, 0)..scaleByDouble(1.2, 1.2, 1, 1),
    );
    wall = CurvedWallController(transform)
      ..configure(size, null)
      ..setAvailability(available: true, visible: true);
  });

  tearDown(() {
    wall.dispose();
    transform.dispose();
  });

  test('keeps the flat anchor and inverts the final visible projection', () {
    expect(wall.beginPull(), isTrue);
    final row = wall.anchor.dy / albumGridExtent;
    final column = wall.anchor.dx / albumGridExtent;
    final flat = CurvedWallProjection(wall, size);
    final flatAnchor = flat.point(row, column);
    expect(flatAnchor.dx, closeTo(size.width / 2, 1e-8));
    expect(flatAnchor.dy, closeTo(size.height / 2, 1e-8));
    expect(flat.clip.top, 0);

    wall.updatePull(size.height / 4);
    expect(CurvedWallProjection(wall, size).clip.top, 0);
    wall.updatePull(size.height / 2);
    wall.endPull(0);
    final curved = CurvedWallProjection(wall, size);
    expect(curved.wallTop, size.height / 2);
    expect(curved.point(row, column).dy, closeTo(size.height * .75, 1e-8));
    expect(
      curved.point(row + .2, column).dy,
      greaterThan(curved.point(row, column).dy),
    );
    expect(curved.hit(curved.point(row, column)), (
      row.floor(),
      column.floor(),
    ));
    expect(curved.point(row + 100, column + 12).isFinite, isTrue);
    expect(curved.hit(const Offset(100, 100)), isNull);
  });

  test('a small pull keeps distant rows offscreen and upper rows spaced', () {
    wall.beginPull();
    wall.updatePull(size.height * .05);
    final projection = CurvedWallProjection(wall, size);
    final distantRow =
        projection.rowAnchor + (projection.zAnchor - 35) / wall.tileWorld;
    final firstRow =
        projection.rowAnchor - size.height / (2 * wall.zoom * albumGridExtent);
    final column = wall.anchor.dx / albumGridExtent;
    expect(projection.point(distantRow, column).dy, lessThan(0));
    expect(
      projection.point(firstRow + 1, column).dy -
          projection.point(firstRow, column).dy,
      greaterThan(.8 * wall.zoom * albumGridExtent),
    );
  });

  test('the upper half of a vertical grid line curls toward the center', () {
    wall.beginPull();
    final column =
        wall.anchor.dx / albumGridExtent + 125 / (wall.zoom * albumGridExtent);
    double rowAt(double y) =>
        wall.anchor.dy / albumGridExtent +
        (y - size.height / 2) / (wall.zoom * albumGridExtent);
    final flat = CurvedWallProjection(wall, size);
    expect(
      flat.point(rowAt(180), column).dx,
      closeTo(flat.point(rowAt(0), column).dx, 1e-8),
    );

    wall.updatePull(size.height * .2);
    final projection = CurvedWallProjection(wall, size);
    final top = projection.point(rowAt(0), column);
    final middle = projection.point(rowAt(180), column);
    final bottom = projection.point(rowAt(size.height / 2), column);
    final lineX = Offset.lerp(
      top,
      bottom,
      (middle.dy - top.dy) / (bottom.dy - top.dy),
    )!.dx;
    expect(middle.dx, lessThan(lineX - .5));
    expect(top.dx, lessThan(flat.point(rowAt(0), column).dx));
  });

  test('points landing below the center preserve the original transition', () {
    wall.beginPull();
    final column = wall.anchor.dx / albumGridExtent + 1;
    final referenceRow = wall.anchor.dy / albumGridExtent;
    final rows = [referenceRow - .25, referenceRow + 1];
    final flat = CurvedWallProjection(wall, size);
    wall.updatePull(size.height / 2);
    final curved = CurvedWallProjection(wall, size);
    wall.updatePull(size.height * .275);
    final partial = CurvedWallProjection(wall, size);
    for (final row in rows) {
      final original = Offset.lerp(
        flat.point(row, column),
        curved.point(row, column),
        wall.progress,
      )!;
      expect(original.dy, greaterThan(size.height / 2));
      expect(partial.point(row, column), original);
    }
  });

  test('distant mesh rows never reverse across the shoulder of the wall', () {
    wall.beginPull();
    final baseColumn = wall.anchor.dx / albumGridExtent;
    final tilesPerPixel = 1 / (wall.zoom * albumGridExtent);
    final rowAtTop =
        (wall.anchor.dy - size.height / (2 * wall.zoom)) / albumGridExtent;
    for (final progress in [.65, .75, .8, .85, .9, .95]) {
      wall.updatePull(size.height * .5 * progress);
      final projection = CurvedWallProjection(wall, size);
      for (final x in [-125, 0, 125]) {
        final column = baseColumn + x * tilesPerPixel;
        for (var y = -2400; y < 0; y += 20) {
          final row = rowAtTop + y * tilesPerPixel;
          final upper = projection.point(row, column);
          final lower = projection.point(row + 20 * tilesPerPixel, column);
          if (upper.dy <= 0 || lower.dy >= size.height) continue;
          expect(
            lower.dy,
            greaterThan(upper.dy),
            reason: 'progress=$progress row=$row column=$column',
          );
        }
      }
    }
  });

  test('the far edge lowers progressively through the middle of a pull', () {
    wall.beginPull();
    final column = wall.anchor.dx / albumGridExtent;
    double edgeAt(double progress) {
      wall.updatePull(size.height * .5 * progress);
      final projection = CurvedWallProjection(wall, size);
      final row =
          projection.rowAnchor + (projection.zAnchor - 32) / wall.tileWorld;
      return projection.point(row, column).dy.clamp(0.0, size.height);
    }

    var previous = edgeAt(.3);
    for (final progress in [.4, .5, .6, .7, .8, .9]) {
      final edge = edgeAt(progress);
      expect(edge, greaterThan(previous));
      expect(edge - previous, lessThan(size.height * .14));
      previous = edge;
    }
  });

  test('cancel leaves pan intact and closing commits the rolled phase', () {
    final initial = transform.value.clone();
    wall.beginPull();
    wall.updatePull(31);
    wall.endPull(null);
    for (var frame = 0; frame <= 11; frame++) {
      wall.advance(Duration(milliseconds: frame * 50));
    }
    expect(wall.active.value, isFalse);
    expect(transform.value, initial);

    wall.beginPull();
    wall.updatePull(size.height / 2);
    wall.endPull(0);
    for (var frame = 0; frame <= 80; frame++) {
      wall.advance(Duration(milliseconds: frame * 50));
    }
    expect(wall.scrollRows, greaterThan(0));
    final dy = wall.scrollScene * wall.zoom;
    wall.returnToFlat();
    expect(
      transform.value.entry(1, 3),
      closeTo(initial.entry(1, 3) + dy, 1e-8),
    );
  });
}
