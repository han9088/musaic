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
    wall.updatePull(24); // Short pull from the playback capsule.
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

  test('upper rows converge toward the center in perspective order', () {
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
    expect(top.dx, lessThan(middle.dx));
    expect(middle.dx, lessThan(bottom.dx));
    expect(top.dx, lessThan(flat.point(rowAt(0), column).dx));
  });

  test('upper rows keep their lateral profile throughout the pull', () {
    wall.beginPull();
    wall.updatePull(size.height * .5);
    final floor = CurvedWallProjection(wall, size);
    final centerColumn = wall.anchor.dx / albumGridExtent;
    for (final p in [.25, .5, .75]) {
      wall.updatePull(size.height * .5 * p);
      final view = CurvedWallProjection(wall, size);
      for (final depth in [12, 22, 32]) {
        final row = view.rowAnchor + (view.zAnchor - depth) / wall.tileWorld;
        final center = view.point(row, centerColumn);
        final stride = view.point(row, centerColumn + 1).dx - center.dx;
        final span = size.width * .45 / stride;
        final left = view.point(row, centerColumn - span);
        final right = view.point(row, centerColumn + span);
        final floorDifference =
            floor.point(row, centerColumn + span).dy -
            floor.point(row, centerColumn).dy;
        expect(left.dy, closeTo(right.dy, 1e-8));
        expect(right.dy - center.dy, inInclusiveRange(0.0, floorDifference));
      }
    }
  });

  test('the concave surface meets the bottom edge with a flat tangent', () {
    wall.beginPull();
    final flat = CurvedWallProjection(wall, size);
    wall.updatePull(size.height * .5);
    final floor = CurvedWallProjection(wall, size);
    wall.updatePull(size.height * .25);
    final bent = CurvedWallProjection(wall, size);
    final center = wall.anchor.dx / albumGridExtent;

    // Horizontal perspective is independent of the vertical bend.
    double straightY(double row, double column) {
      final x0 = flat.point(row, center + 1).dx;
      final x1 = floor.point(row, center + 1).dx;
      final t = (bent.point(row, center + 1).dx - x0) / (x1 - x0);
      final y0 = flat.point(row, column).dy;
      return y0 + (floor.point(row, column).dy - y0) * t;
    }

    for (final column in [center - 1, center, center + 1]) {
      var previousSag = 0.0;
      for (final distance in [0.0, 1.0, 40.0, 100.0, 190.0]) {
        final target = size.height - distance;
        var lo = flat.rowAnchor;
        var hi = lo + 12;
        for (var i = 0; i < 48; i++) {
          final mid = (lo + hi) * .5;
          if (straightY(mid, column) < target) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        final sag = bent.point((lo + hi) * .5, column).dy - target;
        if (distance == 0) {
          expect(sag, closeTo(0, 1e-7));
        } else {
          expect(sag, greaterThan(previousSag));
          if (distance == 1) expect(sag, lessThan(.01));
          if (distance == 190) expect(sag, greaterThan(10));
        }
        previousSag = sag;
      }
    }
  });

  test('recognizer travel does not jump the floor on its first update', () {
    wall.beginPull(21);
    wall.updatePull(21);
    expect(wall.progress, 0);
    wall.updatePull(26);
    expect(wall.progress, closeTo(5 / (size.height * .5 - 21), 1e-9));
    wall.endPull(0);
    for (var f = 0; f < 30; f++) {
      wall.advance(Duration(milliseconds: 16 * f));
    }
    expect(wall.isExpanded, isTrue);
  });

  test('settling carries the speed of a slow release into its first frame', () {
    wall.beginPull();
    wall.updatePull(55);
    wall.advance(Duration.zero);
    wall.endPull(100);
    wall.advance(const Duration(milliseconds: 8));
    final travel = size.height * .5;
    expect(wall.progress * travel - 55, inInclusiveRange(.7, 1.7));
  });

  test('cancelled exit returns to the floor and an upward flick closes it', () {
    final initial = transform.value.clone();
    wall.beginPull();
    wall.updatePull(size.height / 2);
    wall.endPull(0);
    wall.advance(Duration.zero);

    expect(wall.beginExit(), isTrue);
    wall.updateExit(-size.height / 2);
    wall.endExit(null);
    wall.advance(const Duration(milliseconds: 500));
    expect(wall.isExpanded, isTrue);
    expect(transform.value, initial);

    expect(wall.beginExit(), isTrue);
    wall.updateExit(-110);
    expect(wall.progress, greaterThan(.5));
    wall.endExit(-700);
    wall.advance(const Duration(milliseconds: 540));
    expect(wall.progress, lessThan(1 - 110 / (size.height / 2)));
    expect(wall.active.value, isTrue);
    wall.advance(const Duration(milliseconds: 900));
    wall.advance(const Duration(milliseconds: 916));
    expect(wall.active.value, isFalse);
  });

  test(
    'foreground covers travel continuously toward their floor positions',
    () {
      wall.beginPull();
      final column = wall.anchor.dx / albumGridExtent + 1;
      final referenceRow = wall.anchor.dy / albumGridExtent;
      final rows = [referenceRow - .25, referenceRow + 1];
      final flat = CurvedWallProjection(wall, size);
      wall.updatePull(size.height / 2);
      final curved = CurvedWallProjection(wall, size);
      for (final row in rows) {
        final start = flat.point(row, column);
        final end = curved.point(row, column);
        var previous = 0.0;
        for (var i = 1; i <= 20; i++) {
          wall.updatePull(size.height * .5 * i / 20);
          final point = CurvedWallProjection(wall, size).point(row, column);
          final t = (point.dy - start.dy) / (end.dy - start.dy);
          expect(t, greaterThan(previous));
          expect(t, lessThanOrEqualTo(1));
          expect(
            point.dx,
            inInclusiveRange(
              start.dx < end.dx ? start.dx : end.dx,
              start.dx < end.dx ? end.dx : start.dx,
            ),
          );
          previous = t;
        }
      }
    },
  );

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

  test('far rows converge without bunching and spreading again', () {
    wall.beginPull();
    final flat = CurvedWallProjection(wall, size);
    for (final depth in [12, 22, 32, 42]) {
      final row = flat.rowAnchor + (flat.zAnchor - depth) / wall.tileWorld;
      for (final offset in [-4.0, 0.0, 4.0]) {
        final column = wall.anchor.dx / albumGridExtent + offset;
        var previousY = flat.point(row, column).dy;
        var previousSpacing = flat.point(row + 1, column).dy - previousY;
        for (var i = 1; i <= 100; i++) {
          wall.updatePull(size.height * .5 * i / 100);
          final projection = CurvedWallProjection(wall, size);
          final y = projection.point(row, column).dy;
          final spacing = projection.point(row + 1, column).dy - y;
          expect(y, greaterThan(previousY));
          expect(spacing, greaterThan(0));
          expect(
            spacing,
            lessThan(previousSpacing),
            reason: 'depth=$depth, column=$column, i=$i',
          );
          previousY = y;
          previousSpacing = spacing;
        }
      }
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
