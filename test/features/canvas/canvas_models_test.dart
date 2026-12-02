import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/canvas/canvas_drift.dart';
import 'package:musaic/features/canvas/home_album_layout_state.dart';

void main() {
  test(
    'drift preserves the original 12px/s floor and pauses without moving',
    () {
      final controller = TransformationController();
      final drift = CanvasDrift(random: math.Random(1));

      drift.advance(Duration.zero, controller, enabled: true);
      expect(controller.value.entry(0, 3), 0);
      expect(controller.value.entry(1, 3), 0);
      drift.advance(
        const Duration(milliseconds: 16),
        controller,
        enabled: false,
      );
      expect(controller.value.entry(0, 3), 0);
      expect(controller.value.entry(1, 3), 0);
      drift.advance(
        const Duration(milliseconds: 32),
        controller,
        enabled: true,
      );
      expect(drift.velocity.distance, closeTo(12, 1e-9));
      expect(controller.value.entry(0, 3), isNot(0));
      controller.dispose();
    },
  );

  test('drift scales idle movement without changing its direction', () {
    final controller = TransformationController();
    addTearDown(controller.dispose);
    final drift = CanvasDrift()..velocity = const Offset(12, 0);

    drift.advance(Duration.zero, controller, enabled: true);
    drift.advance(
      const Duration(milliseconds: 50),
      controller,
      enabled: true,
      movementRate: 1.1,
    );
    expect(controller.value.entry(0, 3), closeTo(0.66, 1e-9));
    expect(controller.value.entry(1, 3), 0);
  });

  test('layout state resets album placement without changing catalog', () {
    final layout = HomeAlbumLayoutState();
    final catalog = [
      {'asset': 'a', 'title': 'A'},
      {'asset': 'b', 'title': 'B'},
    ];
    final transform = Matrix4.identity();
    layout.prepareExpansion(catalog, const Size(250, 250), transform);
    expect(layout.snapshot, isNotNull);
    expect(layout.flowAlbums, isNotEmpty);
    layout.prepareCollapse(
      catalog,
      const Size(250, 250),
      transform,
      playingAsset: null,
      playingTitle: null,
    );
    expect(layout.gridAlbums, isNotEmpty);
    layout.clear();
    expect(layout.flowAlbums, isNull);
    expect(layout.snapshot, isNull);
    expect(layout.gridAlbums, isEmpty);
    expect(layout.flowPosition, 0);
    expect(layout.flowTilt, 0);
  });

  test('locates the closest repeat of an album to the canvas center', () {
    final layout = HomeAlbumLayoutState();
    final first = {'asset': 'a'};
    final second = {'asset': 'b'};
    final catalog = [first, second];

    expect(layout.locateAlbum(second, catalog, const Offset(90, 55)), (0, 1));
    expect(layout.locateAlbum(second, catalog, const Offset(-55, 10)), (0, -1));
    expect(layout.locateAlbum(first, catalog, const Offset(-55, 10)), (-1, -1));
  });
}
