import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../storage/settings/usage_guide_preference.dart';

typedef GestureGuideAnimation = ({
  Animation<double> opacity,
  Animation<double> focus,
  Animation<double> gesture,
});

/// Runs a first-use gesture preview once.
class FirstUseGestureGuide extends StatefulWidget {
  const FirstUseGestureGuide({
    super.key,
    required this.intro,
    required this.enabled,
    required this.duration,
    required this.builder,
    this.holdFocus,
    this.lockInput = false,
  });

  final UsageGuideIntro intro;
  final bool enabled;
  final Duration duration;
  final Widget Function(BuildContext, GestureGuideAnimation? preview) builder;
  final Future<void> Function(Future<void> cancelled)? holdFocus;
  final bool lockInput;

  @override
  State<FirstUseGestureGuide> createState() => _FirstUseGestureGuideState();
}

class _FirstUseGestureGuideState extends State<FirstUseGestureGuide>
    with SingleTickerProviderStateMixin {
  static const _focusDuration = Duration(milliseconds: 680);
  static const _fadeDuration = Duration(milliseconds: 220);
  late final _totalDuration = _focusDuration * 2 + widget.duration;
  late final _gestureStart =
      _focusDuration.inMilliseconds / _totalDuration.inMilliseconds;
  late final _gestureEnd = 1 - _gestureStart;
  late final _animation = AnimationController(
    vsync: this,
    duration: _totalDuration,
  );
  late final GestureGuideAnimation _preview = (
    opacity: _animation.drive(
      TweenSequence<double>([
        TweenSequenceItem(
          tween: Tween(
            begin: 0.0,
            end: 1.0,
          ).chain(CurveTween(curve: Curves.easeOut)),
          weight: _fadeDuration.inMilliseconds.toDouble(),
        ),
        TweenSequenceItem(
          tween: ConstantTween(1.0),
          weight: (_totalDuration - _fadeDuration * 2).inMilliseconds
              .toDouble(),
        ),
        TweenSequenceItem(
          tween: Tween(
            begin: 1.0,
            end: 0.0,
          ).chain(CurveTween(curve: Curves.easeOut.flipped)),
          weight: _fadeDuration.inMilliseconds.toDouble(),
        ),
      ]),
    ),
    focus: _animation.drive(
      TweenSequence<double>([
        TweenSequenceItem(
          tween: Tween(
            begin: 0.0,
            end: 1.0,
          ).chain(CurveTween(curve: Curves.easeOutCubic)),
          weight: _focusDuration.inMilliseconds.toDouble(),
        ),
        TweenSequenceItem(
          tween: ConstantTween(1.0),
          weight: widget.duration.inMilliseconds.toDouble(),
        ),
        TweenSequenceItem(
          tween: Tween(
            begin: 1.0,
            end: 0.0,
          ).chain(CurveTween(curve: Curves.easeOutCubic.flipped)),
          weight: _focusDuration.inMilliseconds.toDouble(),
        ),
      ]),
    ),
    gesture: _animation.drive(
      CurveTween(curve: Interval(_gestureStart, _gestureEnd)),
    ),
  );
  late final AppLifecycleListener _lifecycle;
  late final _inputBarrier = OverlayPortalController()..show();
  Timer? _startTimer;
  Completer<void>? _cancelFocusHold;
  bool? _eligible;
  final Set<int> _activePointers = {};
  bool _playing = false;
  bool _inputLocked = false;

  bool get _canShowGuide =>
      widget.enabled &&
      !MediaQuery.disableAnimationsOf(context) &&
      !MediaQuery.accessibleNavigationOf(context) &&
      (ModalRoute.isCurrentOf(context) ?? true);

  bool get _canPlay {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return _canShowGuide &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  @override
  void initState() {
    super.initState();
    if (widget.lockInput) {
      FocusManager.instance.addEarlyKeyEventHandler(_handleKeyEvent);
    }
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _schedule());
    UsageGuidePreference.introReset.addListener(_onIntroReset);
    unawaited(_restore());
  }

  Future<void> _restore() async {
    final revision = UsageGuidePreference.introReset.value;
    final eligible = await UsageGuidePreference.shouldPlayIntro(widget.intro);
    if (!mounted || revision != UsageGuidePreference.introReset.value) {
      return;
    }
    if (widget.lockInput) {
      setState(() => _eligible = eligible);
    } else {
      _eligible = eligible;
    }
    _schedule();
  }

  void _onIntroReset() {
    _startTimer?.cancel();
    _startTimer = null;
    _eligible = false;
    _stop();
    unawaited(_restore());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  @override
  void didUpdateWidget(FirstUseGestureGuide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lockInput != oldWidget.lockInput) {
      if (widget.lockInput) {
        FocusManager.instance.addEarlyKeyEventHandler(_handleKeyEvent);
      } else {
        FocusManager.instance.removeEarlyKeyEventHandler(_handleKeyEvent);
      }
    }
    _schedule();
  }

  void _schedule() {
    if (!_canPlay || _activePointers.isNotEmpty) {
      _startTimer?.cancel();
      _startTimer = null;
      _stop();
    } else if (_eligible == true && !_playing) {
      _startTimer ??= Timer(const Duration(milliseconds: 1800), _play);
    }
  }

  void _play() {
    _startTimer = null;
    if (_eligible != true || !_canPlay) return;
    if (!widget.lockInput) _markSeen();
    setState(() => _playing = true);
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      if (widget.holdFocus case final hold?) {
        final cancelled = _cancelFocusHold = Completer<void>();
        _animation.value = 0;
        await _animation
            .animateTo(_gestureEnd, duration: _totalDuration - _focusDuration)
            .orCancel;
        if (cancelled.isCompleted) return;
        await hold(cancelled.future);
        if (cancelled.isCompleted) return;
        await _animation.forward().orCancel;
      } else {
        await _animation.forward(from: 0).orCancel;
      }
      if (mounted) {
        if (_eligible == true) _markSeen();
        _stop();
      }
    } on TickerCanceled {
      // A stopped or disposed guide has already released its animation.
    } catch (_) {
      if (mounted && widget.lockInput) {
        _eligible = false;
        _stop();
      }
      rethrow;
    }
  }

  void _markSeen() {
    _eligible = false;
    unawaited(UsageGuidePreference.markIntroSeen(widget.intro));
  }

  KeyEventResult _handleKeyEvent(KeyEvent _) =>
      _inputLocked ? KeyEventResult.handled : KeyEventResult.ignored;

  void _interrupt() {
    _eligible = false;
    _startTimer?.cancel();
    _startTimer = null;
    _stop();
  }

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    _deferForInput();
  }

  void _handlePointerUp(PointerUpEvent event) {
    _activePointers.remove(event.pointer);
    _schedule();
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    _schedule();
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    _deferForInput();
    _schedule();
  }

  void _handlePointerPanZoomStart(PointerPanZoomStartEvent event) {
    _activePointers.add(event.pointer);
    _deferForInput();
  }

  void _handlePointerPanZoomEnd(PointerPanZoomEndEvent event) {
    _activePointers.remove(event.pointer);
    _schedule();
  }

  void _deferForInput() {
    _startTimer?.cancel();
    _startTimer = null;
    if (_playing) _interrupt();
  }

  void _stop() {
    if (!_playing) return;
    _cancelFocusHold?.complete();
    _cancelFocusHold = null;
    _animation.stop();
    setState(() => _playing = false);
  }

  @override
  void dispose() {
    if (widget.lockInput) {
      FocusManager.instance.removeEarlyKeyEventHandler(_handleKeyEvent);
    }
    _startTimer?.cancel();
    _cancelFocusHold?.complete();
    UsageGuidePreference.introReset.removeListener(_onIntroReset);
    _lifecycle.dispose();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(context, _playing ? _preview : null);
    _inputLocked =
        widget.lockInput && (_playing || (_eligible != false && _canShowGuide));
    if (widget.lockInput) {
      return PopScope(
        canPop: !_inputLocked,
        child: OverlayPortal(
          controller: _inputBarrier,
          overlayChildBuilder: (_) => _inputLocked
              ? const BlockSemantics(
                  child: AbsorbPointer(child: SizedBox.expand()),
                )
              : const SizedBox.shrink(),
          child: child,
        ),
      );
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerCancel,
      onPointerSignal: _handlePointerSignal,
      onPointerPanZoomStart: _handlePointerPanZoomStart,
      onPointerPanZoomEnd: _handlePointerPanZoomEnd,
      child: child,
    );
  }
}
