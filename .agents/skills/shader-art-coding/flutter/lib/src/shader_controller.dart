import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

/// 保存时间和指针状态；动画帧只通知画布，不重建页面。
///
/// 每个自动播放的 ShaderSurface 使用独立控制器。若多个画布共享控制器，
/// 只能让一个画布负责推进时间，其余画布设置 animate: false。
class ShaderController extends ChangeNotifier {
  ShaderController({bool playing = true}) : _playing = playing;

  double _time = 0;
  int _frame = 0;
  bool _playing;
  Offset? _pointer;
  Offset? _pressOrigin;
  bool _pointerDown = false;

  double get time => _time;
  int get frame => _frame;
  bool get isPlaying => _playing;

  /// 坐标以左上角为原点，归一化到 0..1；绘制时转换为场景坐标。
  Offset? get pointer => _pointer;
  Offset? get pressOrigin => _pressOrigin;
  bool get isPointerDown => _pointerDown;

  void play() => _setPlaying(true);
  void pause() => _setPlaying(false);

  void _setPlaying(bool value) {
    if (_playing == value) return;
    _playing = value;
    notifyListeners();
  }

  /// 暂停、不可见或后台期间不累计时间，恢复时不会突然跳帧。
  void advance(Duration delta) {
    if (!_playing || delta <= Duration.zero) return;
    _time += delta.inMicroseconds / Duration.microsecondsPerSecond;
    _frame += 1;
    notifyListeners();
  }

  void reset({double time = 0}) {
    if (!time.isFinite || time < 0) {
      throw ArgumentError.value(time, 'time', 'Must be finite and nonnegative.');
    }
    _time = time;
    _frame = 0;
    notifyListeners();
  }

  /// 外部纹理或额外 uniform 改变时可主动重绘，时间保持不变。
  void repaint() => notifyListeners();

  /// 供自定义交互层使用；普通使用交给 ShaderSurface 的指针监听即可。
  void updatePointer(
    Offset normalizedPosition, {
    required bool isDown,
    bool beginPress = false,
  }) {
    final next = Offset(
      normalizedPosition.dx.clamp(0.0, 1.0).toDouble(),
      normalizedPosition.dy.clamp(0.0, 1.0).toDouble(),
    );
    if (_pointer == next && _pointerDown == isDown && !beginPress) return;
    _pointer = next;
    _pointerDown = isDown;
    if (beginPress) _pressOrigin = next;
    notifyListeners();
  }

  void releasePointer() {
    if (!_pointerDown) return;
    _pointerDown = false;
    notifyListeners();
  }

  void clearPointer() {
    _pointer = null;
    _pressOrigin = null;
    _pointerDown = false;
    notifyListeners();
  }
}
