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
  static const _steadyAngle = .24 * math.pi / 180;
  static const _holdRadius = .65 * math.pi / 180;
  static const _settledAngle = .10 * math.pi / 180;
  static const _calibrationTolerance = 2 * math.pi / 180;
  Offset? _candidate;
  int _stableSamples = 0;
  int _calibrationSamples = 0;
  Offset? _neutral;
  Offset _smoothedTarget = Offset.zero;
  Offset _filtered = Offset.zero;
  Offset? _previousTilt;
  DateTime? _lastSampleTime;
  Offset _steady = Offset.zero;
  Offset _meanTilt = Offset.zero;
  Offset? _heldPose = Offset.zero;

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
    // Predict both screen axes from the gyro, then correct both towards gravity.
    // Without a fresh rotation sample this is an accelerometer low-pass filter.
    final step = _rotationStep(time, rotation);
    final previous = _previousTilt;
    _previousTilt = tilt;
    // A sudden change in apparent gravity with no matching rotation is often a
    // shake. Give it less weight until the readings agree or the grip settles.
    final error = previous == null
        ? 0.0
        : (tilt - previous - step).distanceSquared;
    const tolerance = 1.2 * math.pi / 180;
    final weight = .105 + .315 / (1 + error / (tolerance * tolerance));
    _smoothedTarget = Offset.lerp(_smoothedTarget + step, tilt, weight)!;
    _filtered = Offset.lerp(_filtered + step, _smoothedTarget, weight)!;

    _stabilizeHand();
    final target = _steady * .626;
    final normalizedAngle = target.distance / maxAngle;
    return target / math.sqrt(1 + normalizedAngle * normalizedAngle);
  }

  void _stabilizeHand() {
    final trend = _filtered - _meanTilt;
    _meanTilt += trend * .14;

    // Measure tremor around the physical grip. The displayed angle trails it
    // slightly during motion, so using that angle as the center is asymmetric.
    final held = _heldPose;
    if (held != null &&
        (_smoothedTarget - held).distanceSquared <= _holdRadius * _holdRadius) {
      if (_steady != Offset.zero &&
          _meanTilt.distanceSquared <= _settledAngle * _settledAngle &&
          _filtered.distanceSquared <= _steadyAngle * _steadyAngle) {
        _steady = Offset.zero;
        _heldPose = Offset.zero;
      }
      return;
    }
    _heldPose = trend.distanceSquared <= _settledAngle * _settledAngle
        ? _meanTilt
        : null;

    final delta = _filtered - _steady;
    final distance = delta.distance;
    if (_filtered.distance <= _steadyAngle) {
      _steady = Offset.zero;
    } else if (distance > _steadyAngle + .0003) {
      _steady = _filtered - delta * (_steadyAngle / distance);
    }
  }

  Offset _rotationStep(DateTime? time, GyroscopeEvent? rotation) {
    final last = _lastSampleTime;
    _lastSampleTime = time;
    if (rotation == null || last == null || time == null) return Offset.zero;
    final dt = time.difference(last).inMicroseconds / 1e6;
    if (dt <= 0 ||
        dt > .2 ||
        time.difference(rotation.timestamp).inMilliseconds.abs() >= 100) {
      return Offset.zero;
    }
    final rate = Offset(rotation.x, rotation.y);
    return rate.isFinite && rate.distanceSquared > .025 * .025
        ? rate * dt
        : Offset.zero;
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
      _resetTracking();
    } else if (_neutral == null) {
      // During a long rotation start following after about half a second,
      // but only commit the neutral pose once the hand has settled.
      _calibrationSamples++;
      if (_calibrationSamples == 16) _neutral = angles;
    }
  }

  static Offset _relativeAngles(Offset angles, Offset reference) {
    // Resolve the gravity displacement on the tangent plane at the neutral
    // grip. Its length is the physical angle for axial and diagonal leans alike.
    final pitch = angles.dx - reference.dx;
    final side = math.sin(angles.dy);
    final forward = math.cos(angles.dy) * math.cos(pitch);
    final sinReference = math.sin(reference.dy);
    final cosReference = math.cos(reference.dy);
    final tangent = Offset(
      math.cos(angles.dy) * math.sin(pitch),
      sinReference * forward - cosReference * side,
    );
    final length = tangent.distance;
    final dot = sinReference * side + cosReference * forward;
    if (length == 0) return Offset.zero;
    return tangent * (math.atan2(length, dot) / length);
  }

  /// 移除、清理或重置相关状态与资源，用于专辑墙无限画布的布局、视口与交互状态。
  void reset() {
    _candidate = null;
    _stableSamples = 0;
    _calibrationSamples = 0;
    _neutral = null;
    _resetTracking();
  }

  void _resetTracking() {
    _lastSampleTime = null;
    _steady = Offset.zero;
    _meanTilt = Offset.zero;
    _heldPose = Offset.zero;
    _previousTilt = null;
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
    this.freezeSensor = false,
    this.enabled = true,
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
  final bool freezeSensor;
  final bool enabled;
  final bool sensorEnabled;
  final ValueChanged<Matrix4?>? onProjection;

  @override
  State<PortraitTilt> createState() => _PortraitTiltState();
}

/// 封装或定义纵向倾斜状态相关类型与行为，负责专辑墙无限画布的布局、视口与交互状态。
class _PortraitTiltState extends State<PortraitTilt>
    with WidgetsBindingObserver {
  static const _sampleWindow = Duration(milliseconds: 500);
  static const _followDuration = Duration(milliseconds: 172);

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
  Offset _renderedMotion = Offset.zero;
  bool _resumed = true;
  bool _motionAllowed = false;
  bool _unavailable = false;
  bool _routeCurrent = true;
  bool _covered = false;
  bool _sheetPresented = false;
  bool _waitingForMotionAfterReturn = false;
  BottomSheetSheetStore? _sheets;
  ValueListenable<bool>? _closingSheet;
  DiagnosticEvent? _lastSampleIssue;
  int _generation = 0;

  bool get _enabled => widget.enabled && widget.sensorEnabled && _motionAllowed;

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
    final snapshot = _sheets?.snapshot;
    final sheetPresented = snapshot?.isPresented == true;
    final closing = snapshot?.presentedSheetCount == 1
        ? snapshot?.topSheetController?.isClosing
        : null;
    if (closing != _closingSheet) {
      _closingSheet?.removeListener(_syncSheetTilt);
      _closingSheet = closing;
      closing?.addListener(_syncSheetTilt);
    }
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

  void _syncSheetTilt() {
    if (mounted && _target != Offset.zero) setState(() {});
  }

  @override
  void didUpdateWidget(covariant PortraitTilt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.events != widget.events ||
        oldWidget.rotations != widget.rotations ||
        oldWidget.enabled != widget.enabled ||
        oldWidget.sensorEnabled != widget.sensorEnabled) {
      _waitingForMotionAfterReturn = false;
      _stop();
      _unavailable = false;
      _canReconnect = true;
      _syncSensor();
    } else if (oldWidget.freezeSensor != widget.freezeSensor) {
      if (widget.freezeSensor) {
        _stop(holdPose: true);
      } else {
        _syncSensor();
      }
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
    if (widget.freezeSensor || _subscription != null || _unavailable) return;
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
      // The accelerometer also supports tracking on its own.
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
        if (!widget.paused && next != _target) _setTarget(next);
      },
      onError: (Object error, StackTrace stack) =>
          sensorUnavailable(error, stack),
      onDone: sensorUnavailable,
    );
    diagnosticLog.record(DiagnosticEvent.canvasTiltSubscribed);
    _watchSamples();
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
  void _stop({bool holdPose = false}) {
    _generation++;
    _sampleWatchdog?.cancel();
    _sampleWatchdog = null;
    _receivedEvent = false;
    _receivedUsableSample = false;
    _hasUsableSamples = false;
    _lastSampleIssue = null;
    _cancelSensors();
    if (holdPose) {
      // 锁定屏幕上已经显示的角度，包括跟随补间尚未走完的那一帧。
      _rotation = null;
      _target = _renderedMotion;
    } else {
      _resetTilt();
    }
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
    _closingSheet?.removeListener(_syncSheetTilt);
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
          // Level the canvas during the final sheet's exit. Its sensor reference
          // is rebased once the sheet is gone, with the canvas already at rest.
          tween: Tween(
            begin: Offset.zero,
            end: _closingSheet?.value == true ? Offset.zero : _target,
          ),
          duration: _enabled && _resumed && _hasUsableSamples
              ? _followDuration
              : Duration.zero,
          curve: Curves.easeOutCubic,
          child: _TiltHitArea(child: RepaintBoundary(child: widget.child)),
          builder: (context, motionAngle, child) {
            _renderedMotion = motionAngle;
            final angle = widget.enabled
                ? widget.baseAngle +
                      (widget.sensorEnabled ? motionAngle : Offset.zero)
                : Offset.zero;
            final projection = widget.enabled
                ? PortraitTilt.projection(angle, constraints.biggest)
                : Matrix4.identity();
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
                if (widget.enabled && !widget.sensorEnabled)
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
