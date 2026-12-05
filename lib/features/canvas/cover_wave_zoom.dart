// 摇动期间使用临时视口，让相机绕屏幕中心缩放，保留用户原来的画布位置。
import 'package:flutter/widgets.dart';

class CoverWaveZoom {
  CoverWaveZoom({
    required TickerProvider vsync,
    required Matrix4 original,
    required this.center,
    required double minimumScale,
  }) : _original = original.clone(),
       _minimumRatio = minimumScale / original.getColumn(0).length,
       transform = TransformationController(original.clone()),
       _animation = AnimationController(
         vsync: vsync,
         duration: const Duration(milliseconds: 520),
       ) {
    _animation.addListener(_update);
  }

  // 两端速度为零，速度峰值靠前，两程都从各自的起点使用同一条曲线。
  static const _curve = Cubic(.22, 0, .16, 1);
  final Offset center;
  final Matrix4 _original;
  final double _minimumRatio;
  final TransformationController transform;
  final AnimationController _animation;
  bool _cancelled = false;

  Future<void> play(Future<void> Function() wave) async {
    if (_cancelled) return;
    final zoom = (_minimumRatio - 1).abs() > 1e-6;
    try {
      if (zoom) await _animation.animateTo(1, curve: _curve).orCancel;
      if (_cancelled) return;
      await wave();
      if (zoom && !_cancelled) {
        await _animation.animateBack(0, curve: _curve).orCancel;
      }
    } on TickerCanceled {
      // 手势接管、离开画布或关闭动态封面。
    }
  }

  void _update() {
    final ratio = 1 + (_minimumRatio - 1) * _animation.value;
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
