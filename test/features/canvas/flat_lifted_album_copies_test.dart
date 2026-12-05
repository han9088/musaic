import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/canvas/flat_lifted_album_copies.dart';

void main() {
  testWidgets(
    'panning reuses the cover texture and late artwork updates every copy',
    (tester) async {
      final color = ValueNotifier(const Color(0xffff0000));
      final cells = ValueNotifier([(0, 1), (1, 3)]);
      addTearDown(color.dispose);
      addTearDown(cells.dispose);
      final source = _TestArtwork(color);
      const capture = ValueKey('raised copies');
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: capture,
            child: ColoredBox(
              color: const Color(0xff000000),
              child: ValueListenableBuilder(
                valueListenable: cells,
                builder: (_, positions, _) => FlatLiftedAlbumCopies(
                  cells: positions,
                  origin: Offset.zero,
                  scale: const AlwaysStoppedAnimation(1.16),
                  playback: null,
                  asset: 'cover',
                  title: 'album',
                  cover: CustomPaint(painter: source),
                ),
              ),
            ),
          ),
        ),
      );
      Future<List<int>> samples() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        final result = await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            return [
              for (final (x, y) in [(150, 50), (350, 150), (450, 150)])
                bytes.getUint32((y * image.width + x) * 4),
            ];
          } finally {
            image.dispose();
          }
        });
        return result!;
      }

      expect(await samples(), [0xff0000ff, 0xff0000ff, 0x000000ff]);
      final initialPaints = source.paints;
      cells.value = [(0, 1), (1, 4)];
      await tester.pump();
      expect(await samples(), [0xff0000ff, 0x000000ff, 0xff0000ff]);
      expect(source.paints, initialPaints);
      color.value = const Color(0xff00ff00);
      await tester.pump();
      expect(await samples(), [0x00ff00ff, 0x000000ff, 0x00ff00ff]);
    },
  );
}

class _TestArtwork extends CustomPainter {
  _TestArtwork(this.color) : super(repaint: color);
  final ValueNotifier<Color> color;
  int paints = 0;
  @override
  void paint(Canvas canvas, Size size) {
    paints++;
    canvas.drawRect(Offset.zero & size, Paint()..color = color.value);
  }

  @override
  bool shouldRepaint(_TestArtwork oldDelegate) => color != oldDelegate.color;
}
