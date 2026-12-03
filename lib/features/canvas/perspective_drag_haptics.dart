import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pulsar_haptics/pulsar.dart';

/// Short pulses spaced along the pad's applied movement in logical pixels.
class PerspectiveDragHaptics {
  PerspectiveDragHaptics({required this.gridSpacing});

  final double gridSpacing;
  static const _minimumInterval = Duration(milliseconds: 35);
  final _composer = Pulsar().getRealtimeComposer();
  bool _enabled =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  bool _sending = false;
  Offset _remainder = Offset.zero;
  Duration? _lastPulse;

  void beginDrag() {
    _remainder = Offset.zero;
    _lastPulse = null;
  }

  void move(Offset delta, Duration? time) {
    if (!_enabled || delta == Offset.zero || time == null) return;
    _remainder += delta;
    final distance = _remainder.distance;
    // Upward strokes have closer ridges, even on motors with fixed sharpness.
    if (distance < gridSpacing * .4) return;
    final direction = _remainder / distance;
    final spacing = gridSpacing * (.5 + .1 * direction.dy);
    if (distance < spacing) return;
    _remainder = direction * (distance % spacing);

    // Consume skipped ridges so a fast swipe never queues feedback after lift.
    final last = _lastPulse;
    if (_sending || (last != null && time - last < _minimumInterval)) return;
    _lastPulse = time;
    unawaited(_pulse(direction));
  }

  Future<void> _pulse(Offset direction) async {
    _sending = true;
    try {
      // Right feels firmer, up feels sharper. Diagonals blend both qualities.
      await _composer.playDiscrete(
        .32 + .1 * direction.dx,
        .55 - .32 * direction.dy,
      );
    } on MissingPluginException {
      _enabled = false;
    } on PlatformException catch (error) {
      _enabled = false;
      debugPrint('Perspective drag haptics unavailable: ${error.code}');
    } finally {
      _sending = false;
    }
  }
}
