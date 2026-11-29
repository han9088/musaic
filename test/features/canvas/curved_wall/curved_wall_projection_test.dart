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
    expect(CurvedWallProjection(wall, size).clip.top, size.height / 4);
    wall.updatePull(size.height / 2);
    wall.endPull(0);
    final curved = CurvedWallProjection(wall, size);
    expect(curved.clip.top, size.height / 2);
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
