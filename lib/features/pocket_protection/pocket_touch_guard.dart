import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:proximity_sensor/proximity_sensor.dart';

class PocketTouchGuard extends StatefulWidget {
  const PocketTouchGuard({
    super.key,
    required this.enabled,
    required this.child,
    this.proximityEvents = _proximityEvents,
  });

  static bool get isSupportedPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static Future<bool> isSensorAvailable() async {
    if (!isSupportedPlatform) return false;
    try {
      return await ProximitySensor.isProximitySensorAvailable();
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('Could not check proximity sensor: ${error.code}');
      return false;
    }
  }

  static Stream<bool> _proximityEvents() async* {
    if (await isSensorAvailable()) {
      yield* ProximitySensor.events.map((event) => event == 1);
    }
  }

  final bool enabled;
  final Widget child;
  final Stream<bool> Function() proximityEvents;

  @override
  State<PocketTouchGuard> createState() => _PocketTouchGuardState();
}

class _PocketTouchGuardState extends State<PocketTouchGuard> {
  final _activePointers = <int>{};
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<bool>? _subscription;
  bool _covered = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: _updateMonitoring);
    _updateMonitoring(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didUpdateWidget(PocketTouchGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) {
      _updateMonitoring(WidgetsBinding.instance.lifecycleState);
    }
  }

  void _updateMonitoring(AppLifecycleState? state) {
    final visible =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (widget.enabled && visible) {
      _subscription ??= widget.proximityEvents().listen(
        _setCovered,
        onError: (Object error) {
          debugPrint('Proximity sensor stopped: ${error.runtimeType}');
          _setCovered(false);
        },
        onDone: () => _setCovered(false),
        cancelOnError: true,
      );
    } else {
      unawaited(_subscription?.cancel());
      _subscription = null;
      _activePointers.clear();
      _setCovered(false);
    }
  }

  void _setCovered(bool covered) {
    if (_covered == covered) return;
    if (covered) {
      for (final pointer in _activePointers) {
        GestureBinding.instance.cancelPointer(pointer);
      }
      _activePointers.clear();
    }
    setState(() => _covered = covered);
  }

  void _trackPointer(PointerDownEvent event) {
    if (_covered) {
      GestureBinding.instance.cancelPointer(event.pointer);
    } else {
      _activePointers.add(event.pointer);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _PocketPointerListener(
    covered: _covered,
    onPointerDown: widget.enabled ? _trackPointer : null,
    onPointerUp: (event) => _activePointers.remove(event.pointer),
    onPointerCancel: (event) => _activePointers.remove(event.pointer),
    child: widget.child,
  );
}

/// Allows touches on this surface while the proximity sensor reports near.
class PocketTouchExemption extends MetaData {
  const PocketTouchExemption({
    super.key,
    required bool enabled,
    required super.child,
  }) : super(metaData: enabled ? PocketTouchExemption : null);
}

class _PocketPointerListener extends Listener {
  const _PocketPointerListener({
    required this.covered,
    required super.onPointerDown,
    required super.onPointerUp,
    required super.onPointerCancel,
    required super.child,
  });

  final bool covered;

  @override
  _RenderPocketPointerListener createRenderObject(BuildContext context) =>
      _RenderPocketPointerListener()
        ..covered = covered
        ..onPointerDown = onPointerDown
        ..onPointerUp = onPointerUp
        ..onPointerCancel = onPointerCancel;

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderPocketPointerListener renderObject,
  ) {
    super.updateRenderObject(context, renderObject);
    renderObject.covered = covered;
  }
}

class _RenderPocketPointerListener extends RenderPointerListener {
  bool _covered = false;
  set covered(bool value) {
    if (_covered == value) return;
    _covered = value;
    markNeedsSemanticsUpdate();
  }

  bool _hitsExemption(BoxHitTestResult result) => result.path.any(
    (entry) =>
        entry.target is RenderMetaData &&
        (entry.target as RenderMetaData).metaData == PocketTouchExemption,
  );

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (onPointerDown == null) return super.hitTest(result, position: position);
    if (!size.contains(position)) return false;
    if (_covered) {
      // Probe the visible target before adding anything to the real event path.
      final probe = BoxHitTestResult();
      if (!hitTestChildren(probe, position: position) ||
          !_hitsExemption(probe)) {
        return true;
      }
      return hitTestChildren(result, position: position);
    }
    final hit = hitTestChildren(result, position: position);
    // Only protected touches enter the set that can be cancelled on coverage.
    if (hit && !_hitsExemption(result)) {
      result.add(BoxHitTestEntry(this, position));
    }
    return hit;
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.isBlockingUserActions = _covered;
  }
}
