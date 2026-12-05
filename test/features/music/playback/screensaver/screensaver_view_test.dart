import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/music/playback/screensaver/screensaver_title_outlines.dart';
import 'package:musaic/features/music/playback/screensaver/screensaver_view.dart';

void main() {
  testWidgets('title bands keep compact spacing unless the glyphs need room', (
    tester,
  ) async {
    final font = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/google_fonts/Inter-ExtraBold.ttf'));
    await tester.runAsync(font.load);
    final paint = find.descendant(
      of: find.byType(ScreensaverView),
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter != null,
      ),
    );

    Future<({double rowHeight, double lineHeight})> layout(String title) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: ScreensaverView(
                title: title,
                artwork: 'local:missing',
                readPosition: () => null,
              ),
            ),
          ),
        );
        for (var i = 0; i < 50 && paint.evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      final size = tester.getSize(paint);
      final fontSize = math.min(size.shortestSide * 0.40, 250.0);
      final titlePainter = TextPainter(
        text: TextSpan(
          text: title.toUpperCase(),
          style: TextStyle(
            fontFamily: 'Inter',
            fontWeight: FontWeight.w800,
            fontSize: fontSize,
            height: 1,
          ),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      final lineHeight = titlePainter.height;
      final outlines = ScreensaverTitleOutlines();
      final reference = TestRecordingCanvas();
      outlines.paint(reference, titlePainter, Offset.zero, fontSize);
      final outlineTop =
          (reference.invocations.single.invocation.positionalArguments[2]
                  as Rect)
              .top;
      outlines.clear();
      titlePainter.dispose();

      final canvas = TestRecordingCanvas();
      tester.widget<CustomPaint>(paint).painter!.paint(canvas, size);
      final nextRow = canvas.invocations
          .map((call) {
            final invocation = call.invocation;
            final arguments = invocation.positionalArguments;
            return switch (invocation.memberName) {
              #drawParagraph => (arguments[1] as Offset).dy,
              #drawImageRect => (arguments[2] as Rect).top - outlineTop,
              _ => 0.0,
            };
          })
          .where((y) => y > 0)
          .reduce(math.min);
      return (
        rowHeight: nextRow / (1 + 0.07 * math.sin(0.73)),
        lineHeight: lineHeight,
      );
    }

    final english = await layout('Load Bearing');
    expect(english.rowHeight, closeTo(english.lineHeight * 0.87, 0.001));
    for (final title in ['苏三离了洪洞县', 'Load 夏天', 'ČEBRÚAR']) {
      final measured = await layout(title);
      expect(
        measured.rowHeight,
        greaterThan(measured.lineHeight * 0.87),
        reason: title,
      );
    }
  });

  testWidgets('title resumes smoothly after a delayed frame', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ScreensaverView(
          title: 'Musaic',
          artwork: 'assets/albums/02_rooms_without_echo.jpg',
          readPosition: () => null,
        ),
      ),
    );

    final title = find.descendant(
      of: find.byType(ScreensaverView),
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter != null,
      ),
    );

    double firstTitleX() {
      final canvas = TestRecordingCanvas();
      tester
          .widget<CustomPaint>(title)
          .painter!
          .paint(canvas, tester.getSize(title));
      final paragraph = canvas.invocations.firstWhere(
        (call) => call.invocation.memberName == #drawParagraph,
      );
      return (paragraph.invocation.positionalArguments[1] as Offset).dx;
    }

    const frame = Duration(milliseconds: 16);
    await tester.pump(frame);
    final initial = firstTitleX();
    await tester.pump(frame);
    final beforeDelay = firstTitleX();
    final regularStep = (beforeDelay - initial).abs();
    expect(regularStep, closeTo(29 * 0.016, 0.001));

    await tester.pump(const Duration(milliseconds: 120));
    final afterDelay = firstTitleX();
    expect((afterDelay - beforeDelay).abs(), lessThan(1.0));

    var previous = afterDelay;
    for (final millis in [8, 16, 33]) {
      await tester.pump(Duration(milliseconds: millis));
      final current = firstTitleX();
      expect((current - previous).abs(), closeTo(29 * millis / 1000, 0.001));
      previous = current;
    }
  });
}
