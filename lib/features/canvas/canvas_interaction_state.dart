// 文件职责：专辑墙无限画布的布局、视口与交互状态。

import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'canvas_drift.dart';

/// 封装或定义画布交互状态相关类型与行为，负责专辑墙无限画布的布局、视口与交互状态。
class CanvasInteractionState {
  CanvasInteractionState(this.drift);

  final CanvasDrift drift;
  bool touching = false;
  final _wavePlaying = ValueNotifier(false);
  bool _disposed = false;
  ValueListenable<bool> get wavePlaying => _wavePlaying;
  bool get waveZoomActive => _wavePlaying.value;
  set waveZoomActive(bool playing) {
    if (!_disposed) _wavePlaying.value = playing;
  }

  final pressedPointers = <int>{};
  bool _selectionPaused = false;
  bool _albumPopupOpen = false;
  Timer? _selectionResume;
  ({Offset from, Offset to, Duration start})? _focus;

  void centerOn(
    Offset cellCenter,
    Offset viewportCenter,
    TransformationController transform, {
    required bool animate,
  }) {
    final matrix = transform.value;
    final delta =
        viewportCenter - MatrixUtils.transformPoint(matrix, cellCenter);
    final from = Offset(matrix.entry(0, 3), matrix.entry(1, 3));
    final to = from + delta;
    final start = drift.lastTick;
    _focus = null;
    pauseForSelection();
    if (animate && start != null && delta.distanceSquared > 1) {
      _focus = (from: from, to: to, start: start);
    } else {
      _positionCanvas(transform, to);
    }
  }

  void advanceFocus(Duration elapsed, TransformationController transform) {
    final focus = _focus;
    if (focus == null) return;
    final progress = ((elapsed - focus.start).inMicroseconds / 320000).clamp(
      0.0,
      1.0,
    );
    _positionCanvas(
      transform,
      Offset.lerp(
        focus.from,
        focus.to,
        Curves.easeOutCubic.transform(progress),
      )!,
    );
    if (progress == 1) _focus = null;
  }

  void cancelFocus() => _focus = null;

  void _positionCanvas(TransformationController transform, Offset position) {
    transform.value = transform.value.clone()
      ..setEntry(0, 3, position.dx)
      ..setEntry(1, 3, position.dy);
  }

  bool get selectionPaused => _selectionPaused || _albumPopupOpen;

  set selectionPaused(bool paused) {
    _selectionResume?.cancel();
    _selectionResume = null;
    _selectionPaused = paused;
  }

  void pauseForSelection() {
    selectionPaused = true;
    _selectionResume = Timer(
      const Duration(seconds: 3),
      () => selectionPaused = false,
    );
  }

  void setAlbumPopupOpen(bool open) {
    _albumPopupOpen = open;
    if (open) selectionPaused = false;
  }

  void dispose() {
    _disposed = true;
    _wavePlaying.dispose();
    _selectionResume?.cancel();
  }

  /// 执行当前模块中的pointerdown操作，用于专辑墙无限画布的布局、视口与交互状态。
  void pointerDown(int pointer) {
    cancelFocus();
    pressedPointers.add(pointer);
  }

  /// 执行当前模块中的pointerup操作，用于专辑墙无限画布的布局、视口与交互状态。
  void pointerUp(int pointer) {
    pressedPointers.remove(pointer);
  }

  /// 执行当前模块中的交互start操作，用于专辑墙无限画布的布局、视口与交互状态。
  void interactionStart() {
    cancelFocus();
    touching = true;
    drift.velocity = Offset.fromDirection(drift.velocity.direction, 12);
  }

  /// 执行当前模块中的交互update操作，用于专辑墙无限画布的布局、视口与交互状态。
  void interactionUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount == 1 && details.focalPointDelta.distance > 0.1) {
      selectionPaused = false;
      drift.velocity = Offset.fromDirection(
        details.focalPointDelta.direction,
        12,
      );
    }
  }

  /// 执行当前模块中的交互end操作，用于专辑墙无限画布的布局、视口与交互状态。
  void interactionEnd(ScaleEndDetails details) {
    final velocity = details.velocity.pixelsPerSecond;
    if (velocity.distance > 12) {
      drift.velocity = Offset.fromDirection(
        velocity.direction,
        velocity.distance.clamp(12.0, 2400.0),
      );
    }
    touching = false;
  }

  /// 移除、清理或重置相关状态与资源，用于专辑墙无限画布的布局、视口与交互状态。
  void resetForLayoutChange() {
    touching = false;
    pressedPointers.clear();
    selectionPaused = false;
  }
}
