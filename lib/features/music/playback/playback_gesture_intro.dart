import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../storage/settings/usage_guide_preference.dart';
import '../../../ui/bottom_sheet/bottom_sheet.dart';
import '../../../ui/widgets/guide_touch_indicator.dart';
import '../../onboarding/first_use_gesture_guide.dart';
import '../../onboarding/gesture_guide_spotlight.dart';
import 'now_playing_controls.dart';

class PlaybackGestureIntro extends StatelessWidget {
  const PlaybackGestureIntro({
    super.key,
    required this.enabled,
    required this.builder,
    this.sheetDetent,
    this.buildSheet,
    this.previewFloor,
  }) : assert((sheetDetent == null) == (buildSheet == null));

  final bool enabled;
  final BottomSheetDetentFraction? sheetDetent;
  final Widget Function()? buildSheet;
  final void Function(Animation<double> opening, Future<void> stopped)?
  previewFloor;
  final Widget Function(BuildContext, Animation<PlaybackPullPreview>? preview)
  builder;

  @override
  Widget build(BuildContext context) {
    final detent =
        buildSheet != null && BottomSheetScope.maybeOf(context) != null
        ? sheetDetent
        : null;
    final floor = previewFloor;
    final duration = _PullTimeline.durationFor(
      hasFloor: floor != null,
      hasSheet: detent != null,
    );
    return FirstUseGestureGuide(
      intro: UsageGuideIntro.playback,
      enabled: enabled,
      duration: duration,
      onPlay: floor == null
          ? null
          : (gesture, stopped) => floor(
              gesture.drive(_PullTimeline.floorMotion(duration)),
              stopped,
            ),
      holdFocus: detent == null
          ? null
          : (cancelled) =>
                _showSheet(DeskBottomSheet.of(context), detent, cancelled),
      builder: (context, intro) => builder(
        context,
        intro?.gesture.drive(
          _PullTimeline(
            AppLocalizations.of(context),
            intro,
            detent,
            duration,
            floor != null,
          ),
        ),
      ),
    );
  }

  Future<void> _showSheet(
    DeskBottomSheet host,
    BottomSheetDetentFraction detent,
    Future<void> cancelled,
  ) async {
    if (host.isPresented) return;
    final release = Completer<void>();
    final dismissed = Completer<void>();
    Timer? hold;

    void beginClosing() {
      if (!release.isCompleted) release.complete();
    }

    final id = host.present(
      ExcludeSemantics(child: AbsorbPointer(child: buildSheet!())),
      BottomSheetOptions(
        mode: BottomSheetMode.push,
        pushDirection: PushDirection.bottom,
        snapPoints: [detent],
        index: 0,
        enableDynamicSizing: false,
        enableContentPanningGesture: false,
        showHandle: true,
        onChange: (_) {
          if (!release.isCompleted) {
            hold ??= Timer(const Duration(milliseconds: 1200), beginClosing);
          }
        },
        onDismiss: dismissed.complete,
      ),
    );

    await Future.any([release.future, dismissed.future, cancelled]);
    beginClosing();
    hold?.cancel();
    if (dismissed.isCompleted || host.topSheetId != id) return;
    if (host.topSheetController == null) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (host.topSheetId != id) return;
    host.dismiss(id);
    await Future.any([dismissed.future, cancelled]);
  }
}

class _PullTimeline extends Animatable<PlaybackPullPreview> {
  _PullTimeline(
    this.l10n,
    this.intro,
    this.detent,
    this.duration,
    this.hasFloor,
  );

  static const playback = Duration(milliseconds: 3600);
  static const _moveSpotlight = Duration(milliseconds: 520);
  static final _floorStart = playback + _moveSpotlight;
  static const floor = Duration(milliseconds: 3150);
  static const _dragDown = Interval(.10, .35, curve: Curves.easeInOut);
  static const _releaseDown = Interval(.38, .45);
  static const _swipeUp = Duration(milliseconds: 540);
  static Duration durationFor({
    required bool hasFloor,
    required bool hasSheet,
  }) =>
      playback +
      (hasFloor || hasSheet ? _moveSpotlight : Duration.zero) +
      (hasFloor ? floor : Duration.zero) +
      (hasFloor && hasSheet
          ? const Duration(milliseconds: 200)
          : Duration.zero) +
      (hasSheet ? _swipeUp : Duration.zero);
  final Duration duration;
  final bool hasFloor;
  late final _horizontalEnd = playback.inMilliseconds / duration.inMilliseconds;
  late final _settingsStart = hasFloor ? _floorStart + floor : playback;
  late final _expandStart =
      _settingsStart.inMilliseconds / duration.inMilliseconds;
  late final _swipeStart =
      (duration - _swipeUp).inMilliseconds / duration.inMilliseconds;

  static double _floorPhase(double t, Duration duration) =>
      ((t * duration.inMilliseconds - _floorStart.inMilliseconds) /
              floor.inMilliseconds)
          .clamp(0.0, 1.0);

  static Animatable<double> floorMotion(Duration duration) =>
      TweenSequence<double>([
        TweenSequenceItem(tween: ConstantTween(0.0), weight: 21),
        TweenSequenceItem(
          tween: Tween(begin: 0.0, end: 1.0).chain(_ease),
          weight: 24,
        ),
        TweenSequenceItem(tween: ConstantTween(1.0), weight: 33),
        TweenSequenceItem(
          tween: Tween(begin: 1.0, end: 0.0).chain(_ease),
          weight: 18,
        ),
        TweenSequenceItem(tween: ConstantTween(0.0), weight: 4),
      ]).chain(
        CurveTween(
          curve: Interval(
            _floorStart.inMilliseconds / duration.inMilliseconds,
            (_floorStart + floor).inMilliseconds / duration.inMilliseconds,
          ),
        ),
      );

  late final _spotlightReady =
      _floorStart.inMilliseconds / duration.inMilliseconds;

  bool _showFloor(double t) =>
      hasFloor && t >= _spotlightReady && t < _expandStart;

  late final _expansion = intro.gesture.drive(
    CurveTween(
      curve: Interval(
        _horizontalEnd,
        _spotlightReady,
        curve: Curves.easeInOutCubic,
      ),
    ),
  );

  static final _ease = CurveTween(curve: Curves.easeInOutCubic);
  static final _drag = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 12),
    TweenSequenceItem(
      tween: Tween(begin: 0.0, end: -64.0).chain(_ease),
      weight: 8,
    ),
    TweenSequenceItem(
      tween: Tween(begin: -64.0, end: 0.0).chain(_ease),
      weight: 10,
    ),
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 15),
    TweenSequenceItem(
      tween: Tween(begin: 0.0, end: 84.0).chain(_ease),
      weight: 13,
    ),
    TweenSequenceItem(tween: ConstantTween(84.0), weight: 24),
    TweenSequenceItem(
      tween: Tween(begin: 84.0, end: 0.0).chain(_ease),
      weight: 14,
    ),
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 4),
  ]);

  final AppLocalizations l10n;
  final GestureGuideAnimation intro;
  final BottomSheetDetentFraction? detent;

  Widget _decorateTarget(Widget target) => GestureGuideSpotlight(
    opacity: intro.opacity,
    focus: intro.focus,
    padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 3),
    foreground: _showFloor(intro.gesture.value) ? _floorTouch : null,
    expansion: detent == null
        ? null
        : (progress: _expansion, shape: _sheetShape),
    caption: AnimatedBuilder(
      animation: intro.gesture,
      builder: (_, _) {
        final caption = _showFloor(intro.gesture.value)
            ? l10n.usageGuidePullDownForFloor
            : detent != null && intro.gesture.value >= _expandStart
            ? l10n.usageGuideSwipeUpForSettings
            : l10n.usageGuidePlaybackControls;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Text(caption, key: ValueKey(caption)),
        );
      },
    ),
    child: target,
  );

  RRect _sheetShape(Size viewport) {
    final top = getDetentTranslateY(detent!, viewport.height, 0);
    return RRect.fromRectAndRadius(
      Rect.fromLTRB(0, top, viewport.width, viewport.height),
      const Radius.circular(kBottomSheetCornerRadius),
    );
  }

  Widget _floorTouch(BuildContext context, Rect capsule) {
    final phase = _floorPhase(intro.gesture.value, duration);
    final opacity =
        const Interval(0, .04).transform(phase) *
        (1 - _releaseDown.transform(phase));
    if (opacity == 0) return const SizedBox.shrink();
    const radius = GuideTouchIndicator.diameter / 2;
    final start = capsule.center.dy - capsule.height * .2;
    final bottom =
        MediaQuery.sizeOf(context).height -
        math.max(10.0, MediaQuery.viewPaddingOf(context).bottom / 2) -
        radius;
    final travel = (bottom - start).clamp(0.0, 80.0);
    return Positioned(
      left: capsule.center.dx - radius,
      top: start + travel * _dragDown.transform(phase) - radius,
      child: Opacity(
        opacity: opacity,
        child: const GuideTouchIndicator(
          key: ValueKey('playback-intro-touch'),
          overArtwork: true,
        ),
      ),
    );
  }

  @override
  PlaybackPullPreview transform(double timeline) {
    if (_showFloor(timeline)) {
      final phase = _floorPhase(timeline, duration);
      return (
        drag: Offset(
          0,
          26 * _dragDown.transform(phase) * (1 - _releaseDown.transform(phase)),
        ),
        title: null,
        icon: null,
        decorateTarget: _decorateTarget,
        indicator: null,
      );
    }
    if (detent != null && timeline >= _expandStart) {
      final progress = Interval(_swipeStart, 1).transform(timeline);
      final lift = _ease.transform((progress / 0.78).clamp(0.0, 1.0));
      final release = ((progress - 0.78) / 0.22).clamp(0.0, 1.0);
      return (
        drag: Offset(0, -145 * lift * (1 - release)),
        title: null,
        icon: null,
        decorateTarget: _decorateTarget,
        indicator: progress > 0 && progress < 1
            ? _touch(
                Offset(0, -88 * lift),
                opacity: 1 - release,
                overArtwork: hasFloor,
              )
            : null,
      );
    }
    final progress = (timeline / _horizontalEnd).clamp(0.0, 1.0);
    final drag = _drag.transform(progress);
    final (title, icon) = switch (drag) {
      < 0 => (l10n.musicPreviousTrack, PhosphorIcons.skipBackFill),
      > 0 when progress >= 0.64 => (
        l10n.usageGuideDragFastForward,
        PhosphorIcons.fastForwardFill,
      ),
      > 0 => (l10n.musicNextTrack, PhosphorIcons.skipForwardFill),
      _ => (null, null),
    };
    final shortTouch = progress >= 0.08 && progress < 0.20;
    final longTouch = progress >= 0.41 && progress < 0.82;
    return (
      drag: Offset(drag, 0),
      title: title,
      icon: icon,
      decorateTarget: _decorateTarget,
      indicator: shortTouch || longTouch
          ? _touch(Offset((shortTouch ? -42 : 42) + drag / 3, 0))
          : null,
    );
  }

  Widget _touch(
    Offset offset, {
    double opacity = 1,
    bool overArtwork = false,
  }) => Center(
    child: Transform.translate(
      offset: offset,
      child: Opacity(
        opacity: opacity,
        child: GuideTouchIndicator(
          key: const ValueKey('playback-intro-touch'),
          overArtwork: overArtwork,
        ),
      ),
    ),
  );
}
