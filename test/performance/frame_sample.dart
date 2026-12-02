import 'dart:developer' show Timeline;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

/// Keeps setup, settling between samples, and timing-report delivery outside the measured spans.
class FrameSample {
  FrameSample(this.hz) {
    SchedulerBinding.instance.addTimingsCallback(_collect);
  }

  final double hz;
  final _frames = <ui.FrameTiming>[];
  final _spans = <String, List<(int, int)>>{};
  int _lastEnd = 0;

  void _collect(List<ui.FrameTiming> batch) => _frames.addAll(batch);

  Future<void> measure(String name, Future<void> Function() action) async {
    final start = Timeline.now;
    await action();
    _lastEnd = Timeline.now;
    (_spans[name] ??= []).add((start, _lastEnd));
  }

  Future<Map<String, Object>> results() async {
    // In profile mode the engine delivers timings in batches. Wait for a
    // frame beyond the last span so that its tail is included on slow devices.

    final clock = Stopwatch()..start();
    while (_frames.isEmpty ||
        _frames.last.timestampInMicroseconds(ui.FramePhase.vsyncStart) <
            _lastEnd) {
      if (clock.elapsed > const Duration(seconds: 5)) {
        fail('Engine timings did not reach the end of ${_spans.keys.last}');
      }
      await SchedulerBinding.instance.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    return {
      for (final entry in _spans.entries)
        entry.key: summarizeFrames(
          [
            for (final (start, end) in entry.value)
              _frames.where((f) {
                final t = f.timestampInMicroseconds(ui.FramePhase.vsyncStart);
                return t >= start && t < end;
              }).toList(),
          ],
          hz,
          entry.key,
        ),
    };
  }

  void dispose() => SchedulerBinding.instance.removeTimingsCallback(_collect);
}

Map<String, Object> summarizeFrames(
  List<List<ui.FrameTiming>> windows,
  double hz,
  String phase,
) {
  final frames = windows.expand((w) => w).toList();
  expect(
    windows,
    everyElement(isNotEmpty),
    reason: 'Missing frame timings in $phase',
  );
  expect(
    frames.length,
    greaterThanOrEqualTo(8),
    reason: 'Too few engine frames in $phase',
  );
  final build = frames.map((f) => f.buildDuration.inMicroseconds).toList()
    ..sort();
  final raster = frames.map((f) => f.rasterDuration.inMicroseconds).toList()
    ..sort();
  final budget = 1000000 / hz;
  var gaps = 0;
  for (final window in windows) {
    final stamps =
        window
            .map((f) => f.timestampInMicroseconds(ui.FramePhase.vsyncStart))
            .toList()
          ..sort();
    for (var i = 1; i < stamps.length; i++) {
      if (stamps[i] - stamps[i - 1] > budget * 1.5) gaps++;
    }
  }
  Map<String, int> quantiles(List<int> values) => {
    for (final p in [50, 95, 99])
      'p$p': values[((values.length - 1) * p / 100).round()],
  };
  return {
    'frames': frames.length,
    'refreshHz': hz,
    'budgetUs': budget.round(),
    'uiUs': quantiles(build),
    'rasterUs': quantiles(raster),
    'overBudgetFrames': frames
        .where(
          (f) =>
              math.max(
                f.buildDuration.inMicroseconds,
                f.rasterDuration.inMicroseconds,
              ) >
              budget,
        )
        .length,
    'vsyncGapsOver1_5Budgets': gaps,
    'repetitions': windows.length,
  };
}
