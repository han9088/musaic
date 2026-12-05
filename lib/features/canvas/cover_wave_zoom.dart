// 摇动期间使用临时视口，让相机绕屏幕中心缩放，保留用户原来的画布位置。
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

class CoverWaveZoom {
  CoverWaveZoom({
    required TickerProvider vsync,
    required Matrix4 original,
    required this.center,
  }) : _original = original.clone(),
       _logScaleRatio = math.log(_waveScale / original.getColumn(0).length),
       transform = TransformationController(original.clone()),
       _animation = AnimationController(
         vsync: vsync,
         duration: const Duration(milliseconds: 800),
       ) {
    _animation.addListener(_update);
  }

  static const _waveScale = .16;

  // 两程都从静止起步，在中段达到最快，再逐渐收稳。
  static const _curve = Cubic(.55, 0, .25, 1);
  final Offset center;
  final Matrix4 _original;
  final double _logScaleRatio;
  final TransformationController transform;
  final AnimationController _animation;
  bool _cancelled = false;

  Future<void> play(Future<void> Function() wave) async {
    if (_cancelled) return;
    final zoom = _logScaleRatio.abs() > 1e-6;
    try {
      if (zoom) await _animation.animateTo(1, curve: _curve).orCancel;
      if (_cancelled) return;
      await wave();
      if (zoom && !_cancelled) {
        await _animation.animateBack(0, curve: _curve).orCancel;
      }
    } on TickerCanceled {
      // 离开画布或应用进入后台。
    }
  }

  void _update() {
    // 按倍率的比例插值，缩小和放大时封面相对自身的大小变化有相同的节奏。
    final ratio = math.exp(_logScaleRatio * _animation.value);
    transform.value = Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..scaleByDouble(ratio, ratio, ratio, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1)
      ..multiply(_original);
  }

  void cancel() {
    _cancelled = true;
    _animation.stop();
  }

  void dispose() {
    _animation.dispose();
    transform.dispose();
  }
}
