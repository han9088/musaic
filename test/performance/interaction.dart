import 'dart:developer' show Timeline;

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';

Widget benchmarkApp(Widget home) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

Future<void> waitForState(
  String description,
  bool Function() ready, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final clock = Stopwatch()..start();
  while (!ready()) {
    if (clock.elapsed > timeout) {
      fail('Timed out waiting for $description');
    }
    await SchedulerBinding.instance.endOfFrame;
  }
}

/// Deliver one position per display frame. Real event times exercise the
/// velocity tracker and preserve the cadence between consecutive gestures.
Duration get pointerTime => Duration(microseconds: Timeline.now);

Future<TestGesture> touch(WidgetTester tester, Offset start) async {
  final finger = await tester.createGesture();
  await finger.down(start, timeStamp: pointerTime);
  return finger;
}

Future<void> moveFinger(
  TestGesture finger,
  Offset from,
  Offset to,
  int steps,
) async {
  for (var i = 1; i <= steps; i++) {
    await finger.moveTo(
      Offset.lerp(from, to, i / steps)!,
      timeStamp: pointerTime,
    );
    await SchedulerBinding.instance.endOfFrame;
  }
}

/// Deliver the end of a fling at a fixed input cadence. Waiting for raster
/// frames here can look like a stationary finger to Flutter's velocity tracker.
Future<void> flingTail(TestGesture finger, Offset from, Offset to) async {
  const interval = Duration(milliseconds: 8);
  final start = pointerTime;
  for (var i = 1; i <= 6; i++) {
    await Future<void>.delayed(interval);
    await finger.moveTo(
      Offset.lerp(from, to, i / 6)!,
      timeStamp: start + interval * i,
    );
  }
}
