import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/artwork/presentation/album_color_family.dart';
import 'package:musaic/features/canvas/album_grid_snapshot.dart';
import 'package:musaic/features/canvas/album_tile_motion_artwork.dart';
import 'package:musaic/features/canvas/album_wind_wave.dart';

void main() {
  test(
    'seamless tiles follow the calm HTML board from wavefront to final recoil',
    () {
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
      // Angles sampled from the wind-board button at 30 fps on a 5 × 8 grid.
      final reference = <int, Map<AlbumGridCell, double>>{
        0: {(0, 2): 0},
        4: {(0, 0): .0480041, (0, 2): .1901941, (1, 2): 0},
        10: {(0, 0): 1.1908653, (0, 2): 1.3600704},
        30: {(0, 2): .1018965, (2, 2): -.3775384, (4, 2): 1.2445645},
        47: {(0, 2): .0091923, (2, 2): -.0318359, (5, 2): -.1870934},
        79: {(0, 2): 0, (4, 2): -.0013098, (7, 2): .0067928},
      };
      int? finishFrame;
      for (var frame = 0; frame <= 120; frame++) {
        final active = wave.advance(
          Duration(microseconds: (frame * 1000000 / 30).ceil()),
          replace: (_, _) => false,
        );
        if (!active) {
          finishFrame = frame;
          break;
        }
        final expected = reference[frame];
        if (expected == null) continue;
        final angles = <AlbumGridCell, double>{};
        wave.paint((cell, _, angle, _, _, _) => angles[cell] = angle);
        for (final entry in expected.entries) {
          expect(
            angles[entry.key] ?? 0,
            closeTo(entry.value, .000001),
            reason: 'frame $frame, cell ${entry.key}',
          );
        }
      }
      // Return to the original zoom after the last row's visible recoil.
      expect(finishFrame, inInclusiveRange(86, 89));
    },
  );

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

    var elapsed = 0;
    bool advance(int ms) {
      var active = false;
      while (elapsed < ms) {
        elapsed = math.min(elapsed + 16, ms);
        active = wave.advance(
          Duration(milliseconds: elapsed),
          replace: (cell, album) {
            changes.add(cell);
            wall[cell] = album;
            return true;
          },
        );
      }
      return active;
    }

    final drawn =
        <
          AlbumGridCell,
          ({String face, double angle, String? overlay, double mix})
        >{};
    void paint() {
      drawn.clear();
      wave.paint(
        (cell, cover, angle, overlay, mix, _) => drawn[cell] = (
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
    expect(drawn[(0, 0)]!.angle, lessThan(drawn[(0, 1)]!.angle));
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
    expect(changes, [(0, 1), (0, 0)]);
    expect(drawn[(0, 0)]?.face, wall[(0, 0)]!['asset']);
    expect(drawn[(0, 1)]?.angle, lessThan(-.25));

    expect(advance(1850), isTrue);
    expect(changes, [(0, 1), (0, 0), (1, 0)]);
    expect(wall[(0, 2)], same(original));
    expect(wall[(1, 0)], isNot(same(wall[(0, 0)])));
    expect(wall[(1, 0)], isNot(same(contrast)));
    expect(advance(4000), isFalse);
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
