import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/canvas/cover_wave_shake.dart';

void main() {
  final epoch = DateTime.utc(2026);

  List<int> replay(
    CoverWaveShake detector,
    int start,
    int end,
    double Function(int) acceleration,
  ) => [
    for (var ms = start; ms <= end; ms += 25)
      if (detector.addSample(
        acceleration(ms),
        0,
        0,
        epoch.add(Duration(milliseconds: ms)),
      ))
        ms,
  ];

  test('a pickup, one shake, small jitters, and one-way bumps do not arm', () {
    for (final stimulus in <double Function(int)>[
      (ms) => ms == 0 ? 30 : 0,
      (ms) => ms < 650 ? 5 * math.sin(2 * math.pi * ms / 650) : 0,
      (ms) => ms < 500 ? 3.5 * math.sin(2 * math.pi * ms / 500) : 0,
      (ms) => 1.2 * math.sin(2 * math.pi * ms / 200),
      (ms) => ms < 1000 ? 2.9 * math.sin(2 * math.pi * ms / 500) : 0,
      (ms) => ms < 1200 && ms % 150 == 0 ? 18 : 0,
    ]) {
      expect(replay(CoverWaveShake(), 0, 2000, stimulus), isEmpty);
    }
  });

  test('two light diagonal shakes trigger once after settling', () {
    final detector = CoverWaveShake();
    final triggers = <int>[];
    for (var ms = 0; ms <= 1800; ms += 24) {
      // Two 0.5-second cycles. Neither axis alone reaches the stroke threshold.
      final axis = ms < 1000 ? 2.3 * math.sin(2 * math.pi * ms / 500) : 0.0;
      if (detector.addSample(
        axis,
        -axis,
        0,
        epoch.add(Duration(milliseconds: ms)),
      )) {
        triggers.add(ms);
      }
    }
    expect(triggers, hasLength(1));
    expect(triggers.single, inInclusiveRange(1350, 1500));
  });

  test('two quick back-and-forth shakes are enough, three strokes are not', () {
    List<int> quickShakes(int strokeCount) {
      final detector = CoverWaveShake();
      final triggers = <int>[];
      for (var ms = 0; ms <= 960; ms += 24) {
        final x = ms < strokeCount * 96
            ? 3.4 * math.sin(math.pi * ms / 96)
            : 0.0;
        if (detector.addSample(
          x,
          0,
          0,
          epoch.add(Duration(milliseconds: ms)),
        )) {
          triggers.add(ms);
        }
      }
      return triggers;
    }

    expect(quickShakes(3), isEmpty);
    expect(quickShakes(4), [792]);
  });

  test('several reversals trigger once after continuous stillness', () {
    final detector = CoverWaveShake();
    double shakeThenLand(int ms) {
      if (ms >= 1050) return 0;
      if (ms > 750) return 4;
      if (ms % 150 != 0) return 0;
      return (ms ~/ 150).isEven ? 15 : -15;
    }

    expect(replay(detector, 0, 1475, shakeThenLand), [1475]);
    expect(
      replay(detector, 1500, 3500, (ms) => shakeThenLand(ms - 1500)),
      isEmpty,
    );
    expect(replay(detector, 4500, 6000, (ms) => shakeThenLand(ms - 4500)), [
      5975,
    ]);
  });

  test('missing samples are not treated as settling', () {
    final detector = CoverWaveShake();
    expect(
      replay(detector, 0, 775, (ms) {
        if (ms % 150 != 0) return 0;
        return (ms ~/ 150).isEven ? 15 : -15;
      }),
      isEmpty,
    );
    expect(replay(detector, 1300, 2000, (_) => 0), isEmpty);
  });
}
