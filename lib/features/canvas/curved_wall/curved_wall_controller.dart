// 文件职责：复用首页帧时钟驱动曲面拖拽、吸附及滚动。
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../album_grid_snapshot.dart';

enum _WallDrag { enter, exit, intro }

class CurvedWallController extends ChangeNotifier {
  CurvedWallController(this.transform);

  // 手势参数独立于 HTML 的视觉参数。
  static const _maxSettle = .36;
  static const _velocityLookAhead = .19;
  static const _edgePull = 24.0;
  static const _maxControlDrop = 14.0;
  static const scrollSpeed = .55;
  static const referenceTile = 1.2;

  final TransformationController transform;
  final active = ValueNotifier(false);
  final visible = ValueNotifier(false);
  final controlDrop = ValueNotifier(0.0);
  Size viewport = Size.zero;
  Matrix4? tilt;
  Matrix4? flatAtEntry;
  Offset anchor = Offset.zero;
  Offset _entryAnchor = Offset.zero;
  Tween<Offset>? _focus;
  double _focusElapsed = 0;
  double zoom = 1;
  double progress = 0;
  int scrollRows = 0;
  double scrollRemainder = 0;

  bool _available = false;
  _WallDrag? _drag;
  bool _previewingExit = false;
  bool _flatScrollCommitted = false;
  double _dragDelta = 0;
  double _dragOrigin = 0;
  double? _target;
  double _settleOrigin = 0;
  double _settleElapsed = 0;
  double _settleDuration = _maxSettle;
  double _releaseSlope = 0;
  Duration? _previousTick;

  double get tileWorld => referenceTile * zoom;
  double get scrollScene =>
      (scrollRows + scrollRemainder / tileWorld) * albumGridExtent;
  Offset get sceneCenter => anchor - Offset(0, scrollScene);
  Offset get _flatTranslation => _entryAnchor - anchor + Offset(0, scrollScene);
  bool get canPull =>
      !active.value && _available && visible.value && !viewport.isEmpty;
  bool get isExpanded => progress == 1 && _drag == null && _target == null;
  bool get canSelect => isExpanded && visible.value;
  bool get isPreviewingExit => _previewingExit && !_flatScrollCommitted;

  void configure(Size size, Matrix4? projection) {
    viewport = size;
    tilt = projection;
  }

  void setAvailability({required bool available, required bool visible}) {
    if (this.visible.value != visible) _previousTick = null;
    _available = available;
    this.visible.value = visible;
    if (!visible) {
      endPull(null);
      endExit(null);
    }
  }

  double get _pullTravel => math.max(1.0, viewport.height * .5 - _dragOrigin);
  double get _exitTravel => math.max(1.0, viewport.height * .5);

  bool beginPull([double initialDelta = 0]) {
    if (!canPull) return false;
    final matrix = transform.value;
    zoom = matrix.getColumn(0).length;
    anchor = transform.toScene(viewport.center(Offset.zero));
    _entryAnchor = anchor;
    flatAtEntry = _projectFlat(matrix);
    _flatScrollCommitted = false;
    scrollRows = 0;
    scrollRemainder = 0;
    _dragDelta = 0;
    _dragOrigin = initialDelta;
    _drag = _WallDrag.enter;
    active.value = true;
    return true;
  }

  Matrix4 _projectFlat(Matrix4 matrix) =>
      tilt == null ? matrix.clone() : (tilt!.clone()..multiply(matrix));

  Matrix4 flatProjection() {
    if (_flatScrollCommitted) return _projectFlat(transform.value);
    final delta = _flatTranslation;
    return flatAtEntry!.clone()..translateByDouble(delta.dx, delta.dy, 0, 1);
  }

  void centerOn(Offset scenePoint, {required bool animate}) {
    if (!active.value || _previewingExit || _flatScrollCommitted) return;
    final target = scenePoint + Offset(0, scrollScene);
    _focus = null;
    if (animate && (target - anchor).distanceSquared > 1) {
      _focus = Tween(begin: anchor, end: target);
      _focusElapsed = 0;
    } else {
      anchor = target;
      notifyListeners();
    }
  }

  void updatePull(double logicalDelta) {
    if (_drag != _WallDrag.enter) return;
    _dragDelta = logicalDelta;
    _setProgress((logicalDelta - _dragOrigin) / _pullTravel);
  }

  Future<void> previewIntro(
    Animation<double> opening,
    Future<void> stopped,
  ) async {
    var ownsPull = false;
    void update() {
      if (opening.value == 0) {
        if (ownsPull && _drag == _WallDrag.intro) returnToFlat();
        return;
      }
      if (!ownsPull) {
        if (!beginPull()) return;
        _drag = _WallDrag.intro;
        ownsPull = true;
      }
      if (_drag == _WallDrag.intro) _setProgress(opening.value);
    }

    opening.addListener(update);
    await stopped;
    opening.removeListener(update);
    if (ownsPull && _drag == _WallDrag.intro) returnToFlat();
  }

  void endPull(double? velocity) {
    if (_drag != _WallDrag.enter) return;
    _drag = null;
    final travel = _pullTravel;
    final projected = progress + (velocity ?? 0) * _velocityLookAhead / travel;
    // 胶囊靠近屏幕底边，允许有明确下拉距离的短行程从平面吸附展开。
    final shortPull = _dragDelta >= _edgePull && (velocity ?? 0) >= -100;
    final target = velocity != null && (projected >= .5 || shortPull)
        ? 1.0
        : 0.0;
    _settleTo(target, velocity ?? 0, travel);
  }

  bool beginExit() {
    if (!canSelect || viewport.isEmpty) return false;
    _focus = null;
    _drag = _WallDrag.exit;
    _previewingExit = true;
    return true;
  }

  void updateExit(double delta) {
    if (_drag != _WallDrag.exit) return;
    _setProgress(1 + delta / _exitTravel);
  }

  void endExit(double? velocity) {
    if (_drag != _WallDrag.exit) return;
    _drag = null;
    final travel = _exitTravel;
    final projected = progress + (velocity ?? 0) * _velocityLookAhead / travel;
    final committed = velocity != null && (progress == 0 || projected <= .5);
    _settleTo(committed ? 0 : 1, velocity ?? 0, travel);
  }

  void close() {
    if (!active.value || _target == 0) return;
    _focus = null;
    _drag = null;
    _settleTo(0, 0, _pullTravel);
  }

  void _settleTo(double target, double velocity, double travel) {
    if (target == progress) {
      if (target == 0) {
        returnToFlat();
      } else {
        _previewingExit = false;
      }
      return;
    }
    _settleOrigin = progress;
    _target = target;
    // Prepare the real canvas before it starts showing through the floor.
    if (target == 0) _commitFlatScroll();
    _settleElapsed = 0;
    final distance = (target - progress).abs();
    _settleDuration = math.min(
      _maxSettle,
      math.max(.085, distance * travel / math.max(800, velocity.abs())),
    );
    // Match release velocity at the join and arrive with zero velocity.
    // Slopes in [0, 3] keep the cubic monotonic even after a fast flick.
    _releaseSlope =
        (velocity * _settleDuration / (travel * (target - _settleOrigin)))
            .clamp(0.0, 3.0);
  }

  void advance(Duration elapsed) {
    if (!visible.value || !active.value) {
      _previousTick = null;
      return;
    }
    final prev = _previousTick;
    _previousTick = elapsed;
    if (prev == null || _drag != null) return;
    final dt = (elapsed - prev).inMicroseconds / 1000000;
    if (dt <= 0) return;
    if (_target case final target?) {
      if (target == 0 && progress == 0) {
        returnToFlat();
        return;
      }
      _settleElapsed += dt;
      final t = (_settleElapsed / _settleDuration).clamp(0.0, 1.0);
      if (t == 1) {
        if (target == 0) {
          // Paint the rolled canvas flat before handing off to its normal
          // renderer. Both renderers use the committed scroll and tilt.
          _setProgress(0);
        } else {
          _target = null;
          _previewingExit = false;
          _setProgress(1);
        }
      } else {
        final remaining = 1 - t;
        final fraction =
            t * t * (3 - 2 * t) + _releaseSlope * t * remaining * remaining;
        _setProgress(_settleOrigin + (target - _settleOrigin) * fraction);
      }
    } else if (progress == 1 && _focus != null) {
      _focusElapsed += dt;
      final t = (_focusElapsed / .32).clamp(0.0, 1.0);
      anchor = _focus!.transform(Curves.easeOutCubic.transform(t));
      if (t == 1) _focus = null;
      notifyListeners();
    } else if (progress == 1) {
      // 相位留在一格内。长时间滚动以整数行推进，避免浮点误差累积。
      scrollRemainder += scrollSpeed * math.min(dt, .05);
      if (scrollRemainder >= tileWorld) {
        scrollRemainder -= tileWorld;
        scrollRows++;
      }
      notifyListeners();
    }
  }

  void _setProgress(double value) {
    final next = value.clamp(0.0, 1.0);
    if (next == progress) return;
    progress = next;
    controlDrop.value = next * _maxControlDrop;
    notifyListeners();
  }

  void returnToFlat() {
    if (!active.value) return;
    _commitFlatScroll();
    _focus = null;
    _drag = null;
    _previewingExit = false;
    _target = null;
    _previousTick = null;
    progress = 0;
    controlDrop.value = 0;
    scrollRows = 0;
    scrollRemainder = 0;
    flatAtEntry = null;
    active.value = false;
    notifyListeners();
  }

  void _commitFlatScroll() {
    if (_flatScrollCommitted) return;
    _flatScrollCommitted = true;
    final delta = _flatTranslation;
    if (delta != Offset.zero) {
      final next = transform.value.clone()
        ..translateByDouble(delta.dx, delta.dy, 0, 1);
      transform.value = next;
    }
  }

  @override
  void dispose() {
    _drag = null;
    active.dispose();
    visible.dispose();
    controlDrop.dispose();
    super.dispose();
  }
}
