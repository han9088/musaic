import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import 'frame_sample.dart';

void main() {
  test(
    'uses the display budget and counts a frame over on either thread once',
    () {
      final samples = List.generate(20, (i) {
        final start = i * 8333 + (i >= 10 ? 8333 : 0);
        final uiUs = i < 2 ? 10000 : 4000;
        final rasterUs = i == 1 || i == 2 ? 11000 : 3000;
        return ui.FrameTiming(
          vsyncStart: start,
          buildStart: start,
          buildFinish: start + uiUs,
          rasterStart: start + uiUs,
          rasterFinish: start + uiUs + rasterUs,
          rasterFinishWallTime: start + uiUs + rasterUs,
        );
      }).reversed.toList();
      final fast = summarizeFrames([samples], 120, 'drag');
      expect(fast['uiUs'], {'p50': 4000, 'p95': 10000, 'p99': 10000});
      expect(fast['rasterUs'], {'p50': 3000, 'p95': 11000, 'p99': 11000});
      expect(fast['overBudgetFrames'], 3);
      expect(fast['vsyncGapsOver1_5Budgets'], 1);
      // Split the trace at the long gap: time between runs is not jank.
      final split = summarizeFrames(
        [samples.take(10).toList(), samples.skip(10).toList()],
        120,
        'repeat',
      );
      expect(split['vsyncGapsOver1_5Budgets'], 0);
      expect(split['repetitions'], 2);
      expect(split['overBudgetFrames'], 3);
      final slow = summarizeFrames([samples], 60, 'drag');
      expect(slow['overBudgetFrames'], 0);
      expect(slow['vsyncGapsOver1_5Budgets'], 0);
    },
  );
  test('rejects a phase with too few sampled frames', () {
    expect(() => summarizeFrames([], 120, 'idle'), throwsA(isA<TestFailure>()));
  });
}
