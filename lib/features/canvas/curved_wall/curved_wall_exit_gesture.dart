import 'package:flutter/gestures.dart';

import 'curved_wall_controller.dart';

/// Tracks a pair of touch pointers so a tap, long press or pinch can stay
/// independent of the floor's exit drag.
class CurvedWallExitGestureRecognizer extends OneSequenceGestureRecognizer {
  CurvedWallExitGestureRecognizer(this.wall)
    : super(supportedDevices: const {PointerDeviceKind.touch});

  final CurvedWallController wall;
  final _touches = <int, ({Offset origin, Offset position})>{};
  VelocityTracker? _velocity;
  bool _dragging = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (!wall.canSelect || _touches.length == 2) return;
    super.addAllowedPointer(event);
    final position = event.localPosition;
    _touches[event.pointer] = (origin: position, position: position);
    if (_touches.length == 2) {
      // Start measuring when both fingers are down.
      _touches.updateAll((_, touch) {
        return (origin: touch.position, position: touch.position);
      });
      _velocity = VelocityTracker.withKind(event.kind)
        ..addPosition(event.timeStamp, Offset.zero);
    }
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      final touch = _touches[event.pointer]!;
      _touches[event.pointer] = (
        origin: touch.origin,
        position: event.localPosition,
      );
      if (_touches.length != 2) return;
      final first = _touches.values.first;
      final second = _touches.values.last;
      final a = first.position - first.origin;
      final b = second.position - second.origin;
      final delta = (a + b) / 2;
      _velocity?.addPosition(event.timeStamp, delta);
      if (!_dragging && _movesUp(a) && _movesUp(b)) {
        if (!wall.beginExit()) {
          _finish();
          return;
        }
        _dragging = true;
        resolve(GestureDisposition.accepted);
      }
      if (_dragging) wall.updateExit(delta.dy);
    } else if (event is PointerUpEvent) {
      _finish(velocity: _velocity?.getVelocity().pixelsPerSecond.dy);
    } else if (event is PointerCancelEvent) {
      _finish();
    }
  }

  static bool _movesUp(Offset delta) =>
      -delta.dy >= kTouchSlop / 2 && -delta.dy > delta.dx.abs();

  void _finish({double? velocity}) {
    if (_touches.isEmpty) return;
    final pointers = _touches.keys.toList();
    _touches.clear();
    _velocity = null;
    resolve(GestureDisposition.rejected);
    for (final pointer in pointers) {
      stopTrackingPointer(pointer);
    }
    if (_dragging) {
      _dragging = false;
      wall.endExit(velocity);
    }
  }

  @override
  void rejectGesture(int pointer) => _finish();

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _finish();
    super.dispose();
  }

  @override
  String get debugDescription => 'cover floor two-finger exit';
}
