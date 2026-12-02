// 文件职责：专辑墙无限画布的布局、视口与交互状态。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../services/diagnostics/diagnostic_log.dart';
import '../../ui/bottom_sheet/bottom_sheet.dart';
import 'canvas_perspective_shadow.dart';

/// 封装或定义纵向倾斜动效相关类型与行为，负责专辑墙无限画布的布局、视口与交互状态。
class PortraitTiltMotion {
  static const maxAngle = 12 * math.pi / 180;
  static const _calibrationTolerance = 2 * math.pi / 180;
  Offset? _candidate;
  int _stableSamples = 0;
  int _calibrationSamples = 0;
  Offset? _neutral;
  Offset _smoothedTarget = Offset.zero;
  Offset _filtered = Offset.zero;
  DateTime? _lastSampleTime;
  double _turn = 0;

  bool get hasReference => _neutral != null;

  /// Returns null when the reading is unsuitable for estimating gravity.
  Offset? update(
    double x,
    double y,
    double z, {
    DateTime? time,
    GyroscopeEvent? rotation,
  }) {
    if (!x.isFinite || !y.isFinite || !z.isFinite) return null;
    final gravity = math.sqrt(x * x + y * y + z * z);
    if (gravity < 7 || gravity > 13) return null;
    final angles = Offset(
      math.atan2(y, z),
      math.atan2(x, math.sqrt(y * y + z * z)),
    );
    if (_neutral == null || _candidate != null) _calibrate(angles);
    final neutral = _neutral;
    if (neutral == null) return Offset.zero;
    final tilt = _relativeAngles(angles, neutral);
    final turn = _horizontalTurn(x, y, z, gravity, time, rotation);
    var target = Offset(tilt.dx * .43, (tilt.dy + turn) * .95);
    // Approach the limit smoothly so large tilts still respond to movement.
    final normalizedAngle = target.distance / maxAngle;
    target /= math.sqrt(1 + normalizedAngle * normalizedAngle);
    if (target.distance < 0.001) target = Offset.zero;
    // Dampen brief accelerometer shake before it moves the canvas perspective.
    // Side-to-side wrist movements reverse quickly on a narrow portrait screen.
    _smoothedTarget += Offset(
      (target.dx - _smoothedTarget.dx) * .25,
      (target.dy - _smoothedTarget.dy) * .52,
    );
    _filtered += Offset(
      (_smoothedTarget.dx - _filtered.dx) * .25,
      (_smoothedTarget.dy - _filtered.dy) * .48,
    );
    return _filtered;
  }

  double _horizontalTurn(
    double x,
    double y,
    double z,
    double gravity,
    DateTime? time,
    GyroscopeEvent? rotation,
  ) {
    final lastTime = _lastSampleTime;
    _lastSampleTime = time;
    if (time == null || lastTime == null) return 0;
    final dt = time.difference(lastTime).inMicroseconds / 1e6;
    if (dt <= 0 || dt > .2) {
      _turn = 0;
      return 0;
    }
    var rate = 0.0;
    if (rotation != null &&
        time.difference(rotation.timestamp).inMilliseconds.abs() < 100) {
      // Gravity already accounts for side lean. Add only rotation about gravity
      // projected onto the screen's vertical axis, which that sensor cannot see.
      final projected =
          (x * rotation.x + y * rotation.y + z * rotation.z) *
          y /
          (gravity * gravity);
      if (projected.isFinite && projected.abs() > .025) rate = projected;
    }
    if (rate == 0 && _turn == 0) return 0;
    const decaySeconds = .6;
    final keep = math.exp(-dt / decaySeconds);
    _turn = (_turn * keep + rate * decaySeconds * (1 - keep)).clamp(
      -2 * maxAngle,
      2 * maxAngle,
    );
    if (_turn.abs() < .0001) _turn = 0;
    return _turn;
  }

  void _calibrate(Offset angles) {
    final candidate = _candidate;
    if (candidate == null ||
        _relativeAngles(angles, candidate).distanceSquared >
            _calibrationTolerance * _calibrationTolerance) {
      _candidate = angles;
      _stableSamples = 0;
    }
    _stableSamples++;
    if (_stableSamples >= 4) {
      // Four close readings span about 100 ms. Lock this grip as the
      // reference until the next return, even when the user holds a tilt.
      _neutral = angles;
      _candidate = null;
      _lastSampleTime = null;
      _turn = 0;
      _smoothedTarget = Offset.zero;
      _filtered = Offset.zero;
    } else if (_neutral == null) {
      // During a long rotation start following after about half a second,
      // but only commit the neutral pose once the hand has settled.
      _calibrationSamples++;
      if (_calibrationSamples == 16) _neutral = angles;
    }
  }

  static Offset _relativeAngles(Offset angles, Offset reference) {
    final pitch = angles.dx - reference.dx;
    return Offset(
      math.atan2(math.sin(pitch), math.cos(pitch)),
      reference.dy - angles.dy,
    );
  }

  /// 移除、清理或重置相关状态与资源，用于专辑墙无限画布的布局、视口与交互状态。
  void reset() {
    _lastSampleTime = null;
    _turn = 0;
    _candidate = null;
    _stableSamples = 0;
    _calibrationSamples = 0;
    _neutral = null;
    _smoothedTarget = Offset.zero;
    _filtered = Offset.zero;
  }
}

/// 封装或定义纵向倾斜相关类型与行为，负责专辑墙无限画布的布局、视口与交互状态。
class PortraitTilt extends StatefulWidget {
  const PortraitTilt({
    super.key,
    required this.child,
    this.events,
    this.rotations,
    this.paused = false,
    this.sensorEnabled = true,
    this.baseAngle = Offset.zero,
    this.onProjection,
  });

  // 先额外绘制视口周边的专辑，再执行倾斜投影；只在屏幕边界进行裁剪。
  /// 执行当前模块中的overscan操作，用于专辑墙无限画布的布局、视口与交互状态。
  static double overscan(Size size, {Offset baseAngle = Offset.zero}) {
    final original = size.longestSide * 0.15 + 16;
    if (baseAngle == Offset.zero) return original;
    final padding = viewportPadding(size, baseAngle: baseAngle);
    return math.max(original, math.max(padding.dx, padding.dy));
  }

  static const maxBaseAngle = 28 * math.pi / 180;

  static Offset limitBaseAngle(Offset angle) {
    final length = angle.distance;
    if (!length.isFinite) return Offset.zero;
    return length > maxBaseAngle ? angle * (maxBaseAngle / length) : angle;
  }

  static double _perspective(Size size) =>
      math.min(0.0007, 0.6 / size.longestSide);

  /// Bounds the inverse projection for every supported tilt angle.
  static Offset viewportPadding(Size size, {Offset baseAngle = Offset.zero}) {
    if (size.isEmpty) return Offset.zero;
    final half = size.center(Offset.zero);
    final maxAngle = PortraitTiltMotion.maxAngle + baseAngle.distance;
    final inverseCosine = 1 / math.cos(maxAngle);
    final tangent = math.tan(maxAngle);
    // Inverse projection divides by 1 minus a linear function of screen x/y.
    final depth = Offset(half.dx * inverseCosine, half.dy).distance * tangent;
    final inverseW = 1 / (1 - _perspective(size) * depth);
    return Offset(
      half.dx * inverseCosine * inverseW - half.dx,
      (half.dy * inverseCosine + half.dx * tangent * tangent / 2) * inverseW -
          half.dy,
    );
  }

  /// 执行当前模块中的projection操作，用于专辑墙无限画布的布局、视口与交互状态。
  static Matrix4 projection(Offset angle, Size size, {double scale = 1}) =>
      Matrix4.identity()
        ..setEntry(3, 2, _perspective(size) / scale)
        ..rotateX(angle.dx)
        ..rotateY(angle.dy);

  final Widget child;
  final Offset baseAngle;
  final Stream<AccelerometerEvent>? events;
  final Stream<GyroscopeEvent>? rotations;
  final bool paused;
  final bool sensorEnabled;
  final ValueChanged<Matrix4?>? onProjection;

  @override
  State<PortraitTilt> createState() => _PortraitTiltState();
}

/// 封装或定义纵向倾斜状态相关类型与行为，负责专辑墙无限画布的布局、视口与交互状态。
class _PortraitTiltState extends State<PortraitTilt>
    with WidgetsBindingObserver {
  static const _sampleWindow = Duration(milliseconds: 500);
  static const _steadyAngle = 0.14 * math.pi / 180;

  final _motion = PortraitTiltMotion();
  StreamSubscription<AccelerometerEvent>? _subscription;
  StreamSubscription<GyroscopeEvent>? _rotationSubscription;
  GyroscopeEvent? _rotation;
  Timer? _sampleWatchdog;
  bool _receivedEvent = false;
  bool _receivedUsableSample = false;
  bool _hasUsableSamples = false;
  bool _canReconnect = true;
  Offset _target = Offset.zero;
  bool _resumed = true;
  bool _motionAllowed = false;
  bool _unavailable = false;
  bool _routeCurrent = true;
  bool _covered = false;
  bool _sheetPresented = false;
  bool _waitingForMotionAfterReturn = false;
  BottomSheetSheetStore? _sheets;
  DiagnosticEvent? _lastSampleIssue;
  int _generation = 0;

  bool get _enabled => widget.sensorEnabled && _motionAllowed;

  @override
  void initState() {
    super.initState();
    _resumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionAllowed =
        !MediaQuery.disableAnimationsOf(context) &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    _routeCurrent = ModalRoute.isCurrentOf(context) != false;
    final sheets = BottomSheetScope.maybeOf(context)?.sheetStore;
    if (sheets != _sheets) {
      _sheets?.removeListener(_syncCoverage);
      _sheets = sheets;
      _sheets?.addListener(_syncCoverage);
    }
    _syncCoverage();
    _syncSensor();
  }

  void _syncCoverage() {
    final sheetPresented = _sheets?.snapshot.isPresented == true;
    final covered = !_routeCurrent || sheetPresented;
    final revealed = _covered && !covered;
    if (covered != _covered &&
        _enabled &&
        _resumed &&
        (_subscription != null || _unavailable)) {
      _waitingForMotionAfterReturn = revealed;
      diagnosticLog.record(switch ((
        covered,
        covered ? sheetPresented : _sheetPresented,
      )) {
        (true, true) => DiagnosticEvent.canvasTiltSheetOpened,
        (false, true) => DiagnosticEvent.canvasTiltSheetClosed,
        (true, false) => DiagnosticEvent.canvasTiltRouteCovered,
        (false, false) => DiagnosticEvent.canvasTiltRouteRevealed,
      });
    }
    _sheetPresented = sheetPresented;
    _covered = covered;
    if (!revealed || !_enabled || !_resumed) return;
    if (_hasUsableSamples) {
      // The stream may be healthy even though the user changed their grip
      // behind a sheet or route. Keep the listener and rebase the pose.
      _resetTilt();
      return;
    }
    // A return to the canvas can recover a failed stream or a spent retry.
    diagnosticLog.record(DiagnosticEvent.canvasTiltReturnRetry);
    _unavailable = false;
    _canReconnect = true;
    _stop();
    _syncSensor();
  }

  @override
  void didUpdateWidget(covariant PortraitTilt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.events != widget.events ||
        oldWidget.rotations != widget.rotations ||
        oldWidget.sensorEnabled != widget.sensorEnabled) {
      _waitingForMotionAfterReturn = false;
      _stop();
      _unavailable = false;
      _canReconnect = true;
      _syncSensor();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed && !_resumed) {
      _unavailable = false;
      _canReconnect = true;
    }
    _resumed = resumed;
    _syncSensor();
  }

  void _syncSensor() {
    final supported =
        widget.events != null ||
        (!kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.iOS ||
                defaultTargetPlatform == TargetPlatform.android));
    if (!_enabled || !_resumed || !supported) {
      _stop();
      return;
    }
    if (_subscription != null || _unavailable) return;
    final generation = ++_generation;
    void sensorUnavailable([Object? error, StackTrace? stack]) {
      if (!mounted || generation != _generation) return;
      diagnosticLog.record(
        error == null
            ? DiagnosticEvent.canvasTiltStreamEnded
            : DiagnosticEvent.canvasTiltStreamFailed,
        error: error,
        stack: stack,
      );
      _unavailable = true;
      _stop();
    }

    const samplingPeriod = Duration(milliseconds: 32);
    try {
      final rotations =
          widget.rotations ??
          (widget.events == null
              ? gyroscopeEventStream(samplingPeriod: samplingPeriod)
              : null);
      _rotationSubscription = rotations?.listen(
        (event) {
          if (generation == _generation) _rotation = event;
        },
        onError: (Object _) {
          if (generation == _generation) _rotation = null;
        },
      );
    } on UnimplementedError {
      // Platforms without a gyroscope still follow lateral accelerometer tilt.
    }
    final events =
        widget.events ??
        accelerometerEventStream(samplingPeriod: samplingPeriod);
    _subscription = events.listen(
      (event) {
        if (!mounted || generation != _generation) return;
        _receivedEvent = true;
        _watchSamples();
        final next = _motion.update(
          event.x,
          event.y,
          event.z,
          time: event.timestamp,
          rotation: _rotation,
        );
        if (next == null) return;
        if (!_hasUsableSamples) {
          diagnosticLog.record(DiagnosticEvent.canvasTiltSamplesReady);
        }
        _lastSampleIssue = null;
        _receivedUsableSample = true;
        _hasUsableSamples = true;
        _canReconnect = true;
        if (!widget.paused) _updateTarget(next);
      },
      onError: (Object error, StackTrace stack) =>
          sensorUnavailable(error, stack),
      onDone: sensorUnavailable,
    );
    diagnosticLog.record(DiagnosticEvent.canvasTiltSubscribed);
    _watchSamples();
  }

  void _updateTarget(Offset next) {
    if (next.distance <= _steadyAngle) {
      if (_target != Offset.zero) _setTarget(Offset.zero);
      return;
    }

    // Follow only the motion outside the band around the current tilt.
    final delta = next - _target;
    final distance = delta.distance;
    if (distance <= _steadyAngle + 0.0002) return;
    _setTarget(next - delta * (_steadyAngle / distance));
  }

  void _setTarget(Offset target) {
    if (_waitingForMotionAfterReturn && !_covered) {
      _waitingForMotionAfterReturn = false;
      diagnosticLog.record(DiagnosticEvent.canvasTiltMotionAfterReturn);
    }
    setState(() => _target = target);
  }

  void _watchSamples() {
    _sampleWatchdog ??= Timer.periodic(_sampleWindow, (timer) {
      final receivedEvent = _receivedEvent;
      final receivedUsableSample = _receivedUsableSample;
      _receivedEvent = false;
      _receivedUsableSample = false;
      if (receivedUsableSample) return;
      _hasUsableSamples = false;
      final issue = receivedEvent
          ? DiagnosticEvent.canvasTiltSamplesInvalid
          : DiagnosticEvent.canvasTiltSamplesSilent;
      if (_lastSampleIssue != issue) {
        _lastSampleIssue = issue;
        diagnosticLog.record(issue);
      }

      // Reopen a silent native stream once, then wait for data before retrying.
      if (!receivedEvent && _canReconnect && widget.events == null) {
        diagnosticLog.record(DiagnosticEvent.canvasTiltWatchdogRetry);
        _canReconnect = false;
        _stop();
        _syncSensor();
        return;
      }
      if (!receivedEvent) {
        timer.cancel();
        _sampleWatchdog = null;
      }
      _resetTilt();
    });
  }

  void _resetTilt() {
    _rotation = null;
    final hadReference = _motion.hasReference;
    _motion.reset();
    if (mounted && (hadReference || _target != Offset.zero)) {
      setState(() => _target = Offset.zero);
    }
  }

  /// 控制流程的开始、暂停、取消或结束，用于专辑墙无限画布的布局、视口与交互状态。
  void _stop() {
    _generation++;
    _sampleWatchdog?.cancel();
    _sampleWatchdog = null;
    _receivedEvent = false;
    _receivedUsableSample = false;
    _hasUsableSamples = false;
    _lastSampleIssue = null;
    _cancelSensors();
    _resetTilt();
  }

  void _cancelSensors() {
    unawaited(_rotationSubscription?.cancel());
    unawaited(_subscription?.cancel());
    _rotationSubscription = null;
    _subscription = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sheets?.removeListener(_syncCoverage);
    _generation++;
    _sampleWatchdog?.cancel();
    _cancelSensors();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) => TweenAnimationBuilder<Offset>(
          tween: Tween(begin: Offset.zero, end: _target),
          duration: _enabled && _resumed && _motion.hasReference
              ? const Duration(milliseconds: 160)
              : Duration.zero,
          curve: Curves.easeOutCubic,
          child: _TiltHitArea(child: RepaintBoundary(child: widget.child)),
          builder: (context, motionAngle, child) {
            final angle =
                widget.baseAngle +
                (widget.sensorEnabled ? motionAngle : Offset.zero);
            final projection = PortraitTilt.projection(
              angle,
              constraints.biggest,
            );
            final onProjection = widget.onProjection;
            if (onProjection != null) {
              final center = constraints.biggest.center(Offset.zero);
              onProjection(
                angle == Offset.zero
                    ? null
                    : (Matrix4.translationValues(center.dx, center.dy, 0)
                        ..multiply(projection)
                        ..translateByDouble(-center.dx, -center.dy, 0, 1)),
              );
            }
            return Stack(
              alignment: Alignment.topLeft,
              fit: StackFit.passthrough,
              clipBehavior: Clip.none,
              children: [
                Transform(
                  key: const ValueKey('portrait-sensor-plane'),
                  alignment: Alignment.center,
                  transform: projection,
                  child: child,
                ),
                if (!widget.sensorEnabled)
                  Positioned.fill(
                    child: CanvasPerspectiveShadow(angle: widget.baseAngle),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TiltHitArea extends SingleChildRenderObjectWidget {
  const _TiltHitArea({required super.child});

  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _RenderTiltHitArea();
}

class _RenderTiltHitArea extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (size.contains(position)) {
      return super.hitTest(result, position: position);
    }
    if (size.shortestSide <= precisionErrorTolerance) return false;
    final inside = Offset(
      position.dx.clamp(0.0, size.width - precisionErrorTolerance),
      position.dy.clamp(0.0, size.height - precisionErrorTolerance),
    );
    // Enter the viewport's gesture recognizer without changing event coordinates.
    return super.hitTest(
      TiltEdgeHitTestResult(result, position - inside),
      position: inside,
    );
  }
}

class TiltEdgeHitTestResult extends BoxHitTestResult {
  TiltEdgeHitTestResult(super.result, this.viewportDelta) : super.wrap();

  final Offset viewportDelta;
}
