import 'dart:async';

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
    this.onPlay,
    this.holdFocus,
  });

  static bool blocksInput(BuildContext context) =>
      context
          .findAncestorStateOfType<_FirstUseGestureGuideState>()
          ?._inputLocked ??
      false;

  final UsageGuideIntro intro;
  final bool enabled;
  final Duration duration;
  final Widget Function(BuildContext, GestureGuideAnimation? preview) builder;
  final Future<void> Function(Future<void> cancelled)? holdFocus;

  /// The future completes when the guide ends or is interrupted.
  final void Function(Animation<double> gesture, Future<void> stopped)? onPlay;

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
  Completer<void>? _stopSignal;
  bool? _eligible;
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
    FocusManager.instance.addEarlyKeyEventHandler(_handleKeyEvent);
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
    setState(() => _eligible = eligible);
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
    _schedule();
  }

  void _schedule() {
    if (!_canPlay) {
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
    setState(() => _playing = true);
    unawaited(_run());
  }

  Future<void> _run() async {
    final stopped = _stopSignal = Completer<void>();
    try {
      widget.onPlay?.call(_preview.gesture, stopped.future);
      if (widget.holdFocus case final hold?) {
        _animation.value = 0;
        await _animation
            .animateTo(_gestureEnd, duration: _totalDuration - _focusDuration)
            .orCancel;
        if (stopped.isCompleted) return;
        await hold(stopped.future);
        if (stopped.isCompleted) return;
        await _animation.forward().orCancel;
      } else {
        await _animation.forward(from: 0).orCancel;
      }
      if (mounted) {
        _eligible = false;
        unawaited(UsageGuidePreference.markIntroSeen(widget.intro));
        _stop();
      }
    } on TickerCanceled {
      // A stopped or disposed guide has already released its animation.
    } catch (_) {
      if (mounted) {
        _eligible = false;
        _stop();
      }
      rethrow;
    } finally {
      if (!stopped.isCompleted) stopped.complete();
    }
  }

  KeyEventResult _handleKeyEvent(KeyEvent _) =>
      _inputLocked ? KeyEventResult.handled : KeyEventResult.ignored;

  void _stop() {
    if (!_playing) return;
    if (_stopSignal?.isCompleted == false) _stopSignal!.complete();
    _stopSignal = null;
    _animation.stop();
    setState(() => _playing = false);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKeyEvent);
    _startTimer?.cancel();
    if (_stopSignal?.isCompleted == false) _stopSignal!.complete();
    UsageGuidePreference.introReset.removeListener(_onIntroReset);
    _lifecycle.dispose();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _inputLocked = _playing || (_eligible != false && _canShowGuide);
    return PopScope(
      canPop: !_inputLocked,
      child: OverlayPortal(
        controller: _inputBarrier,
        overlayChildBuilder: (_) => _inputLocked
            ? const BlockSemantics(
                child: AbsorbPointer(child: SizedBox.expand()),
              )
            : const SizedBox.shrink(),
        child: widget.builder(context, _playing ? _preview : null),
      ),
    );
  }
}
