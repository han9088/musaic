import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/artwork/presentation/album_color_family.dart';
import 'package:musaic/features/canvas/album_grid_snapshot.dart';
import 'package:musaic/features/canvas/album_tile_motion_artwork.dart';
import 'package:musaic/features/canvas/album_wind_wave.dart';

void main() {
  test('the wave crest forms an arc across a phone-sized cover grid', () {
    final image = ui.PictureRecorder().recordImage();
    addTearDown(image.dispose);
    const album = <String, dynamic>{'asset': 'cover'};
    final cover = AlbumTileMotionCover(
      (_, _, [_ = 1.0]) {},
      () {},
      image: image,
    );
    final wave = AlbumWindWave.prepare(
      visible: [
        for (var row = 0; row < 8; row++)
          for (var column = 0; column < 5; column++) (row, column),
      ],
      candidates: const [album],
      albumAt: (_) => album,
      albumKey: (_) => 'cover',
      familyOf: (_) => null,
      borrowCover: (_) => cover,
      isProtected: (_) => false,
      random: math.Random(4),
    )!;
    addTearDown(wave.release);
    wave.advance(const Duration(milliseconds: 960), replace: (_, _) => false);
    final crest = List.filled(5, (row: -1, angle: 0.0));
    wave.paint((cell, _, angle, _, _) {
      final (row, column) = cell;
      if (angle > crest[column].angle) crest[column] = (row: row, angle: angle);
    });
    expect(crest.map((tile) => tile.row), [2, 3, 4, 3, 2]);
  });

  test('fans out from the middle, blends at each crest, and rebounds', () {
    final image = ui.PictureRecorder().recordImage();
    addTearDown(image.dispose);
    const original = <String, dynamic>{'asset': 'original'};
    const upper = <String, dynamic>{'asset': 'upper'};
    const middle = <String, dynamic>{'asset': 'middle'};
    const lower = <String, dynamic>{'asset': 'lower'};
    const contrast = <String, dynamic>{'asset': 'contrast'};
    const red = AlbumColorFamily(
      id: 'red',
      label: 'Red',
      hue: 13,
      isNeutral: false,
    );
    const blue = AlbumColorFamily(
      id: 'blue',
      label: 'Blue',
      hue: 203,
      isNeutral: false,
    );
    final activeCovers = <AlbumTileMotionCover, String>{};
    final wall = <AlbumGridCell, Map<String, dynamic>>{
      (0, 0): original,
      (0, 1): original,
      (0, 2): original,
      (1, 0): original,
    };
    final changes = <AlbumGridCell>[];
    final wave = AlbumWindWave.prepare(
      visible: wall.keys.toList(),
      candidates: [upper, middle, lower, contrast],
      albumAt: (cell) => wall[cell] ?? original,
      albumKey: (album) => album['asset'] as String,
      familyOf: (album) => album == contrast ? blue : red,
      borrowCover: (album) {
        late final AlbumTileMotionCover cover;
        cover = AlbumTileMotionCover(
          (_, _, [_ = 1.0]) {},
          () => activeCovers.remove(cover),
          image: image,
        );
        activeCovers[cover] = album['asset'] as String;
        return cover;
      },
      isProtected: (cell) => cell == (0, 2),
      random: math.Random(4),
    )!;

    bool advance(int ms) => wave.advance(
      Duration(milliseconds: ms),
      replace: (cell, album) {
        changes.add(cell);
        wall[cell] = album;
        return true;
      },
    );
    final drawn =
        <
          AlbumGridCell,
          ({String face, double angle, String? overlay, double mix})
        >{};
    void paint() {
      drawn.clear();
      wave.paint(
        (cell, cover, angle, overlay, mix) => drawn[cell] = (
          face: activeCovers[cover]!,
          angle: angle,
          overlay: activeCovers[overlay],
          mix: mix,
        ),
      );
    }

    expect(advance(320), isTrue);
    paint();
    expect(changes, isEmpty);
    expect(drawn[(0, 0)], isNull);
    expect(drawn[(0, 1)]?.face, 'original');
    expect(wave.hides((0, 2)), isFalse);
    expect(wave.hides((1, 0)), isFalse);

    expect(advance(350), isTrue);
    paint();
    expect(changes, [(0, 1)]);
    expect(drawn[(0, 1)]?.face, 'original');
    expect(drawn[(0, 1)]?.overlay, isIn(['upper', 'middle', 'lower']));
    expect(drawn[(0, 1)]!.mix, inExclusiveRange(0, 1));
    expect(drawn[(0, 1)]?.angle, greaterThan(1.2));

    expect(advance(665), isTrue);
    paint();
    expect(changes, [(0, 1)]);
    expect(drawn[(0, 0)]?.face, 'original');
    expect(drawn[(0, 1)]?.angle, lessThan(-.25));

    expect(advance(750), isTrue);
    expect(changes, [(0, 1), (0, 0)]);

    expect(advance(1850), isTrue);
    expect(changes, [(0, 1), (0, 0), (1, 0)]);
    expect(wall[(0, 2)], same(original));
    expect(wall[(1, 0)], isNot(same(wall[(0, 0)])));
    expect(wall[(1, 0)], isNot(same(contrast)));
    expect(advance(2750), isFalse);
    expect(wave.hides((1, 0)), isFalse);
    wave.release();
    expect(activeCovers, isEmpty);
  });
}

extension on ui.PictureRecorder {
  ui.Image recordImage() {
    ui.Canvas(this).drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    final picture = endRecording();
    try {
      return picture.toImageSync(1, 1);
    } finally {
      picture.dispose();
    }
  }
}
