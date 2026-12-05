import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';

import 'ttml_lyrics.dart';
import 'timed_lyric_text.dart';

class LyricsViewport extends StatefulWidget {
  const LyricsViewport({
    super.key,
    required this.lyrics,
    required this.index,
    required this.activeLines,
    required this.position,
  });

  final TtmlLyrics lyrics;
  final int index;
  final Set<int> activeLines;
  final ValueListenable<Duration> position;

  @override
  State<LyricsViewport> createState() => _LyricsViewportState();
}

class _LyricsViewportState extends State<LyricsViewport> {
  ScrollController? _scroll;
  Timer? _resume;
  bool _browsing = false;
  int _pointers = 0;
  double _target = 0;
  Object? _measurement;
  List<double> _starts = const [];

  void _follow({required bool animate}) {
    final scroll = _scroll;
    if (!widget.lyrics.isSynced ||
        _browsing ||
        _pointers > 0 ||
        scroll == null ||
        !scroll.hasClients) {
      return;
    }
    final position = scroll.position;
    final target = _target.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final distance = (position.pixels - target).abs();
    if (distance < .5) return;
    if (!animate || MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(target);
    } else {
      var milliseconds = (500 + distance * .65).clamp(500, 850).round();
      final lines = widget.lyrics.lines;
      final current = widget.index;
      final time = widget.position.value;
      for (final boundary in [
        lines[current].end,
        if (current + 1 < lines.length) lines[current + 1].begin,
      ]) {
        if (boundary != null && boundary > time) {
          milliseconds = math.min(
            milliseconds,
            math.max(16, (boundary - time).inMilliseconds ~/ 2),
          );
        }
      }
      scroll.animateTo(
        target,
        duration: Duration(milliseconds: milliseconds),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  void _scheduleReturn() {
    _resume?.cancel();
    if (_pointers > 0 || !_browsing) return;
    _resume = Timer(const Duration(seconds: 4), () {
      _browsing = false;
      _follow(animate: true);
    });
  }

  bool _onScroll(ScrollNotification event) {
    if (event is ScrollStartNotification && event.dragDetails != null ||
        event is ScrollUpdateNotification && event.dragDetails != null) {
      _resume?.cancel();
      _browsing = true;
    } else if (event is ScrollEndNotification && _browsing) {
      _scheduleReturn();
    }
    return false;
  }

  void _release(PointerEvent event) {
    _pointers--;
    final scroll = _scroll;
    if (_pointers != 0 ||
        scroll == null ||
        !scroll.hasClients ||
        scroll.position.isScrollingNotifier.value) {
      return;
    }
    if (_browsing) {
      _scheduleReturn();
    } else {
      _follow(animate: true);
    }
  }

  @override
  void dispose() {
    _resume?.cancel();
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final inset = math.min(24.0, bounds.maxWidth * .12);
      final textWidth = bounds.maxWidth - 2 * inset;
      final size = math
          .min(textWidth * .067, bounds.maxHeight * .072)
          .clamp(18.0, 30.0);
      final style = Theme.of(context).textTheme.titleLarge!.copyWith(
        fontSize: size,
        height: 1.3,
        fontWeight: FontWeight.w600,
        letterSpacing: -.25,
      );
      final gap = size * .62;
      final subtitleStyle = style.copyWith(
        fontSize: size * .72,
        fontWeight: FontWeight.w400,
        color: const Color(0x99ffffff),
      );
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      final locale = Localizations.maybeLocaleOf(context);
      String? subtitle(LyricLine line) =>
          line.translationFor(locale?.toLanguageTag() ?? '') ??
          line.romanizations.values.firstOrNull;
      // The transcript is measured only when its text or layout changes.
      final measurement = (
        widget.lyrics,
        textWidth,
        style,
        scaler,
        direction,
        locale,
      );
      final resized = _measurement != measurement;
      if (resized) {
        _measurement = measurement;
        _starts = [0];
        final painter = TextPainter(
          textScaler: scaler,
          textDirection: direction,
          locale: locale,
        );
        for (final line in widget.lyrics.lines) {
          painter.text = TextSpan(text: line.text, style: style);
          painter.layout(maxWidth: textWidth);
          var height = painter.height.ceilToDouble();
          if (subtitle(line) case final secondary?) {
            painter.text = TextSpan(text: secondary, style: subtitleStyle);
            painter.layout(maxWidth: textWidth);
            height += painter.height.ceilToDouble() + 2;
          }
          _starts.add(_starts.last + height + gap);
        }
        painter.dispose();
      }
      final count = widget.lyrics.lines.length;
      final top = bounds.maxHeight * .14;
      double centerOf(int index) => (_starts[index] + _starts[index + 1]) / 2;
      final center = centerOf(widget.index);
      final travel = math.max(0.0, _starts.last + 2 * top - bounds.maxHeight);
      // A short transcript can almost fit on screen. Spread its available
      // travel over all lines instead of hitting the bottom halfway through.
      final target = count > 1 && travel < bounds.maxHeight
          ? travel *
                (center - centerOf(0)) /
                (centerOf(count - 1) - centerOf(0))
          : (top + center - bounds.maxHeight * .34).clamp(0.0, travel);
      if (_scroll == null) {
        _scroll = ScrollController(
          initialScrollOffset: target,
          keepScrollOffset: false,
        );
      } else if (_target != target || resized) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _target == target) _follow(animate: !resized);
        });
      }
      _target = target;
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          _pointers++;
          _resume?.cancel();
        },
        onPointerUp: _release,
        onPointerCancel: _release,
        onPointerSignal: (event) {
          if (event is PointerScrollEvent) {
            _browsing = true;
            _scheduleReturn();
          }
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Color(0x66ffffff),
                Colors.white,
                Colors.white,
                Color(0x66ffffff),
                Colors.transparent,
              ],
              stops: [0, .075, .19, .79, .925, 1],
            ).createShader(rect),
            child: ListView.builder(
              controller: _scroll,
              primary: false,
              hitTestBehavior: HitTestBehavior.translucent,
              padding: EdgeInsets.only(
                left: inset,
                right: inset,
                top: top,
                bottom: bounds.maxHeight * .14,
              ),
              itemCount: count,
              itemExtentBuilder: (index, _) =>
                  _starts[index + 1] - _starts[index],
              itemBuilder: (_, index) {
                final distance = (widget.index - index).abs();
                final line = widget.lyrics.lines[index];
                final active = widget.activeLines.contains(index);
                final color = active
                    ? Colors.white
                    : distance <= 1
                    ? const Color(0xAAFFFFFF)
                    : const Color(0x82FFFFFF);
                return IgnorePointer(
                  child: Semantics(
                    key: ValueKey(index),
                    selected: active,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedDefaultTextStyle(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 280),
                        style: style.copyWith(color: color),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (active && line.beats.isNotEmpty)
                              TimedLyricText(
                                line: line,
                                position: widget.position,
                              )
                            else
                              Text(line.text),
                            if (subtitle(line) case final secondary?)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(secondary, style: subtitleStyle),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
    },
  );
}
