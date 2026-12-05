import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/music/playback/screensaver/screensaver_title_outlines.dart';

final class _OverlappingStrokes extends TextPainter {
  @override
  Size get size => const Size(100, 50);

  @override
  void paint(Canvas canvas, Offset offset) {
    final ink = Paint()..color = const Color(0xFF575757);
    final ring = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(const Rect.fromLTRB(65, 10, 95, 40).shift(offset))
      ..addRect(const Rect.fromLTRB(73, 18, 87, 32).shift(offset));
    canvas
      ..drawRect(const Rect.fromLTRB(10, 10, 40, 30).shift(offset), ink)
      ..drawRect(const Rect.fromLTRB(30, 20, 60, 40).shift(offset), ink)
      ..drawPath(ring, ink);
  }
}

void main() {
  testWidgets('an outline clears hidden stroke edges and keeps counters', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final title = _OverlappingStrokes();
      final outlines = ScreensaverTitleOutlines()..pixelRatio = 2;
      final recorder = ui.PictureRecorder();
      outlines.paint(Canvas(recorder), title, Offset.zero, 100);
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 50);
      try {
        final pixels = (await image.toByteData())!;
        int alpha(int x, int y) =>
            pixels.getUint8((y * image.width + x) * 4 + 3);

        expect(alpha(9, 15), greaterThan(0));
        expect(alpha(60, 35), greaterThan(0));
        expect(alpha(39, 22), 0);
        expect(alpha(30, 27), 0);
        expect(alpha(20, 20), 0);
        expect(alpha(73, 25), greaterThan(0));
        expect(alpha(80, 25), 0);
      } finally {
        image.dispose();
        picture.dispose();
        outlines.clear();
        title.dispose();
      }
    });
  });
}
