import 'dart:async';

import 'package:sensors_plus/sensors_plus.dart';

class WaveTestSensors extends SensorsPlatform {
  final samples = StreamController<UserAccelerometerEvent>.broadcast();

  void shake(DateTime start, {int from = 0, int through = 1250}) {
    for (var ms = from; ms <= through; ms += 25) {
      final x = ms <= 750 && ms % 250 == 0
          ? ((ms ~/ 250).isEven ? 3.4 : -3.4)
          : 0.0;
      samples.add(
        UserAccelerometerEvent(x, 0, 0, start.add(Duration(milliseconds: ms))),
      );
    }
  }

  @override
  Stream<AccelerometerEvent> accelerometerEventStream({
    Duration samplingPeriod = SensorInterval.normalInterval,
  }) => const Stream.empty();

  @override
  Stream<GyroscopeEvent> gyroscopeEventStream({
    Duration samplingPeriod = SensorInterval.normalInterval,
  }) => const Stream.empty();

  @override
  Stream<UserAccelerometerEvent> userAccelerometerEventStream({
    Duration samplingPeriod = SensorInterval.normalInterval,
  }) => samples.stream;
}
