import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/canvas/canvas_tile_window.dart';

void main() {
  test('scrolling a repeated album reuses its artwork but protects a held or animating copy', () {
    final window = CanvasTileWindow();
    const album = <String, dynamic>{'id': 'album'};
    late CanvasTileSlot slot;
    var artworkBuilds = 0;
    void move(int column, {bool recycle = true}) {
      window.update(
        bounds: (left: column, right: column, top: 0, bottom: 0),
        changed: {},
        refresh: column == 0,
        recycle: recycle,
        albumAt: (_, _) => album,
        build: (next, row, col) {
          slot = next;
          if (next.artwork == null) artworkBuilds++;
          return Positioned(
            key: next.key,
            left: 100.0 * col,
            top: 100.0 * row,
            width: 100,
            height: 100,
            child: next.artwork ??= const SizedBox.expand(),
          );
        },
      );
    }

    move(0);
    final first = slot;
    move(1);
    expect(slot, same(first));
    expect(artworkBuilds, 1);
    first.down(const PointerDownEvent(pointer: 1));
    move(2);
    expect(slot, isNot(same(first)));
    expect(artworkBuilds, 2);
    final moving = slot;
    move(3, recycle: false);
    expect(slot, isNot(same(moving)));
  });
}
