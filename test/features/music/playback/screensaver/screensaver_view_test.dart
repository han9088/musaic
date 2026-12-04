import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/music/playback/screensaver/screensaver_view.dart';

void main() {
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
