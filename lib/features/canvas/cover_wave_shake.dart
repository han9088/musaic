// 文件职责：从去重力加速度识别连续来回摇晃和随后停稳。
import 'dart:math' as math;

class CoverWaveShake {
  // 去重力加速度（m/s²）；靠连续换向识别手势，轻摇也能达到门槛。
  static const _strokeAcceleration = 2.95;
  static const _still = 2.5;
  static const _requiredStrokes = 4;
  static const _minimumStrokeGap = Duration(milliseconds: 85);
  static const _maximumStrokeGap = Duration(milliseconds: 500);
  static const _maximumShake = Duration(milliseconds: 1900);
  static const _maximumSampleGap = Duration(milliseconds: 180);
  static const _settleTime = Duration(milliseconds: 420);
  static const _cooldown = Duration(seconds: 3);

  ({double x, double y, double z})? _axis;
  DateTime? _firstStroke;
  DateTime? _lastStroke;
  DateTime? _lastSample;
  DateTime? _stillSince;
  DateTime? _cooldownUntil;
  int _direction = 1;
  int _strokes = 0;
  bool _armed = false;

  bool addSample(double x, double y, double z, DateTime time) {
    final magnitudeSquared = x * x + y * y + z * z;
    if (!magnitudeSquared.isFinite) {
      reset();
      return false;
    }
    final last = _lastSample;
    if (last != null &&
        (!time.isAfter(last) || time.difference(last) > _maximumSampleGap)) {
      reset();
    }
    _lastSample = time;
    final cooldownUntil = _cooldownUntil;
    if (cooldownUntil != null && time.isBefore(cooldownUntil)) return false;

    if (_armed) {
      if (magnitudeSquared > _still * _still) {
        _stillSince = null;
        return false;
      }
      final since = _stillSince ??= time;
      if (time.difference(since) < _settleTime) return false;
      reset();
      _cooldownUntil = time.add(_cooldown);
      return true;
    }

    if (_lastStroke case final previous?) {
      if (time.difference(previous) > _maximumStrokeGap ||
          time.difference(_firstStroke!) > _maximumShake) {
        _clearStrokes();
      }
    }
    if (magnitudeSquared < _strokeAcceleration * _strokeAcceleration) {
      return false;
    }

    final axis = _axis;
    if (axis == null) {
      final length = math.sqrt(magnitudeSquared);
      _axis = (x: x / length, y: y / length, z: z / length);
      _firstStroke = _lastStroke = time;
      _strokes = 1;
      return false;
    }

    // 只累计沿同一轴的反向推力，单向移动或一次撞击不会凑够往返。
    final projection = x * axis.x + y * axis.y + z * axis.z;
    if (projection * _direction > -_strokeAcceleration ||
        time.difference(_lastStroke!) < _minimumStrokeGap) {
      return false;
    }
    _lastStroke = time;
    _direction = -_direction;
    _strokes++;
    _armed = _strokes >= _requiredStrokes;
    return false;
  }

  void reset() {
    _lastSample = null;
    _stillSince = null;
    _armed = false;
    _clearStrokes();
  }

  void _clearStrokes() {
    _axis = null;
    _firstStroke = _lastStroke = null;
    _direction = 1;
    _strokes = 0;
  }
}
