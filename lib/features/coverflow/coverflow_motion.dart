// 文件职责：Cover Flow 的几何计算、输入处理与动效。

import 'dart:math' as math;

/// 封装或定义封面流动动效相关类型与行为，负责Cover Flow 的几何计算、输入处理与动效。
class CoverFlowMotion {
  CoverFlowMotion({
    required this.position,
    required this.tilt,
    this.movementRate = 1,
  }) : gestureTilt = tilt;

  static const friction = 1.8;
  static const dragSensitivity = 1.12;
  static const settlingRate = 10.0;
  static const maxTilt = 0.66;
  static const tiltDeadZone = 200.0;
  static const shortSwipeMinDistance = 20.0;
  static const rapidSwipeInterval = Duration(milliseconds: 350);

  double position;
  double movementRate;
  double velocity = 0;
  double tilt;
  double dragDistance = 0;
  double gestureTilt;
  double? target;
  bool dragging = false;
  Duration? lastFrame;
  Duration? lastDrag;
  Duration? lastShortSwipe;
  double shortSwipeDirection = 0;
  int shortSwipeCount = 0;
  Duration? lastReleaseTime;
  double lastReleaseDirection = 0;
  double coastGain = 1;

  /// 执行当前模块中的continuesshortswipes操作，用于Cover Flow 的几何计算、输入处理与动效。
  bool continuesShortSwipes(Duration? time) {
    final previous = lastShortSwipe;
    if (time == null ||
        previous == null ||
        dragDistance.sign != shortSwipeDirection) {
      return false;
    }
    final interval = time - previous;
    return interval > Duration.zero && interval <= rapidSwipeInterval;
  }

  /// 更新相关状态并同步依赖方，用于Cover Flow 的几何计算、输入处理与动效。
  void updateGestureTilt(double dx, Duration? time) {
    dragDistance += dx;
    final rapidSwipes =
        shortSwipeCount >= 2 &&
        dragDistance.abs() >= shortSwipeMinDistance &&
        continuesShortSwipes(time);
    if (gestureTilt != 0) {
      if (dx != 0 &&
          (dx * gestureTilt < 0 ||
              dragDistance.abs() > tiltDeadZone ||
              rapidSwipes)) {
        gestureTilt = dx.sign * maxTilt;
      }
    } else if (dragDistance.abs() > tiltDeadZone || rapidSwipes) {
      gestureTilt = dragDistance.sign * maxTilt;
    }
  }

  /// 执行当前模块中的recordshortswipe操作，用于Cover Flow 的几何计算、输入处理与动效。
  void recordShortSwipe() {
    if (dragDistance.abs() >= shortSwipeMinDistance &&
        dragDistance.abs() <= tiltDeadZone) {
      shortSwipeCount = continuesShortSwipes(lastDrag)
          ? (shortSwipeCount + 1).clamp(1, 3)
          : 1;
      lastShortSwipe = lastDrag;
      shortSwipeDirection = dragDistance.sign;
    } else {
      shortSwipeCount = 0;
      lastShortSwipe = null;
    }
  }

  /// 执行当前模块中的scroll操作，用于Cover Flow 的几何计算、输入处理与动效。
  void scroll(double delta, Duration time, double stride) {
    if (!dragging) {
      dragDistance = 0;
      gestureTilt = tilt;
    }
    dragging = true;
    target = null;
    velocity = 0;
    updateGestureTilt(-delta, time);
    lastDrag = time;
    position += delta * dragSensitivity * movementRate / stride;
  }

  /// 控制流程的开始、暂停、取消或结束，用于Cover Flow 的几何计算、输入处理与动效。
  void endScroll() {
    dragging = false;
    recordShortSwipe();
  }

  /// 控制流程的开始、暂停、取消或结束，用于Cover Flow 的几何计算、输入处理与动效。
  void startDrag(Duration? time) {
    dragging = true;
    dragDistance = 0;
    gestureTilt = tilt;
    if (target != null) velocity = 0;
    target = null;
    lastDrag = time;
  }

  /// 更新相关状态并同步依赖方，用于Cover Flow 的几何计算、输入处理与动效。
  void updateDrag(double deltaX, Duration? time, double stride) {
    final delta = -deltaX * dragSensitivity * movementRate / stride;
    final previous = lastDrag;
    position += delta;
    updateGestureTilt(deltaX, time);
    if (time != null && previous != null && time > previous) {
      final dt = (time - previous).inMicroseconds / 1000000;
      final dragVelocity = delta / dt;
      velocity =
          (velocity * dragVelocity < 0
                  ? dragVelocity
                  : velocity * 0.35 + dragVelocity * 0.65)
              .clamp(-12.0 * movementRate, 12.0 * movementRate);
    }
    lastDrag = time;
  }

  /// 控制流程的开始、暂停、取消或结束，用于Cover Flow 的几何计算、输入处理与动效。
  bool endDrag(double releaseDx, double stride) {
    dragging = false;
    recordShortSwipe();
    final releaseVelocity =
        (-releaseDx * dragSensitivity / stride).clamp(-12.0, 12.0) *
        movementRate;
    // 松手速度估算方向与当前运动相反时，保留近期运动趋势以避免突变。
    if (velocity * releaseVelocity >= 0) {
      velocity = releaseVelocity == 0
          ? 0
          : velocity * 0.65 + releaseVelocity * 0.35;
    }
    final now = lastDrag;
    final previousRelease = lastReleaseTime;
    final interval = previousRelease == null || now == null
        ? 1.0
        : (now - previousRelease).inMicroseconds / 1000000;
    final cadence = (1 - interval / 0.7).clamp(0.0, 1.0);
    coastGain = velocity.abs() >= 0.35 && velocity.sign == lastReleaseDirection
        ? 1 + (coastGain * 0.35 + 0.3) * cadence
        : 1;
    lastReleaseTime = now;
    lastReleaseDirection = velocity.sign;
    return velocity.abs() < 0.35;
  }

  /// 判断当前状态是否满足指定条件，用于Cover Flow 的几何计算、输入处理与动效。
  void cancelDrag() {
    shortSwipeCount = 0;
    lastShortSwipe = null;
    dragging = false;
  }

  ({bool changed, bool settled}) advance(
    Duration time, {
    required bool reduced,
  }) {
    final previous = lastFrame;
    lastFrame = time;
    if (previous == null) return (changed: false, settled: false);
    final dt = ((time - previous).inMicroseconds / 1000000).clamp(0.0, 0.032);
    if (!dragging) {
      if (target == null && velocity.abs() < 0.35) {
        target = position.roundToDouble();
      }
      final currentTarget = target;
      if (currentTarget == null) {
        final effectiveFriction = friction / coastGain;
        final decay = math.exp(-effectiveFriction * dt);
        position += velocity * (1 - decay) / effectiveFriction;
        velocity *= decay;
      } else {
        // 使用原始的临界阻尼收敛公式。
        final rate = settlingRate * movementRate;
        final error = position - currentTarget;
        final c = velocity + rate * error;
        final decay = math.exp(-rate * dt);
        position = currentTarget + (error + c * dt) * decay;
        velocity = (velocity - rate * c * dt) * decay;
      }
    }
    final desiredTilt = reduced || target != null ? 0.0 : gestureTilt;
    final tiltResponse = dragging ? 10.0 : 6.0;
    tilt += (desiredTilt - tilt) * (1 - math.exp(-tiltResponse * dt));
    if (!dragging &&
        target != null &&
        (position - target!).abs() < 0.001 &&
        velocity.abs() < 0.01 &&
        tilt.abs() < 0.001) {
      position = target!;
      velocity = 0;
      tilt = 0;
      gestureTilt = 0;
      return (changed: true, settled: true);
    }
    return (changed: true, settled: false);
  }
}
