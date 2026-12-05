import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../services/music/music_models.dart';
import '../canvas/curved_wall/curved_wall_controller.dart';
import '../canvas/curved_wall/curved_wall_projection.dart';
import '../music/playback/album_playback.dart';
import 'ttml_lyrics.dart';
import 'lyrics_viewport.dart';

class CoverFloorLyricsView extends StatefulWidget {
  const CoverFloorLyricsView({
    super.key,
    required this.wall,
    required this.playback,
    this.enabled = true,
    this.lyrics,
    this.matchesTrack,
  });

  final CurvedWallController wall;
  final AlbumPlayback playback;
  final bool enabled;
  final TtmlLyrics? lyrics;
  final bool Function(MusicReference track)? matchesTrack;

  @override
  State<CoverFloorLyricsView> createState() => _CoverFloorLyricsViewState();
}

class _CoverFloorLyricsViewState extends State<CoverFloorLyricsView>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController.unbounded(vsync: this)
    ..addListener(_updateCue);
  final _position = ValueNotifier(Duration.zero);
  MusicPlayback? _sample;
  ({MusicReference? track, TtmlLyrics lyrics, LyricCue cue})? _focus;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _listen(widget);
    _sync();
  }

  void _listen(CoverFloorLyricsView view) {
    view.playback.timeline.addListener(_sync);
    view.wall.controlDrop.addListener(_sync);
    view.wall.visible.addListener(_sync);
  }

  void _unlisten(CoverFloorLyricsView view) {
    view.playback.timeline.removeListener(_sync);
    view.wall.controlDrop.removeListener(_sync);
    view.wall.visible.removeListener(_sync);
  }

  @override
  void didUpdateWidget(CoverFloorLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playback != oldWidget.playback ||
        widget.wall != oldWidget.wall) {
      _unlisten(oldWidget);
      _listen(widget);
    }
    if (widget.lyrics != oldWidget.lyrics ||
        widget.matchesTrack != oldWidget.matchesTrack ||
        widget.playback != oldWidget.playback) {
      _sample = null;
    }
    _sync();
  }

  void _sync() {
    final sample = widget.playback.timeline.value;
    final lyrics = widget.lyrics;
    if (!widget.enabled ||
        !widget.wall.visible.value ||
        widget.wall.progress != 1 ||
        lyrics == null ||
        lyrics.lines.isEmpty ||
        sample == null ||
        sample.currentItem == null ||
        (widget.matchesTrack?.call(sample.currentItem!) == false) ||
        !(sample.status == MusicPlaybackStatus.playing ||
            sample.status == MusicPlaybackStatus.paused ||
            sample.status == MusicPlaybackStatus.buffering)) {
      _clock.stop();
      _sample = null;
      if (_visible) setState(() => _visible = false);
      return;
    }
    if (identical(_sample, sample)) return;
    final previous = _sample;
    _sample = sample;
    final playing =
        sample.status == MusicPlaybackStatus.playing &&
        sample.isPlaying &&
        !sample.isBuffering;
    final time = playing
        ? sample.position + widget.playback.elapsedSincePositionReport
        : sample.position;
    final end = sample.duration;
    final target = end != null && end > Duration.zero ? end : lyrics.duration;
    final position = target > Duration.zero && time > target ? target : time;
    final micros = position.inMicroseconds.toDouble();
    final offset = micros - _clock.value;
    final continuous =
        playing &&
        _clock.isAnimating &&
        previous?.currentItem == sample.currentItem &&
        previous?.duration == sample.duration &&
        sample.position >= previous!.position &&
        offset.abs() < 120000;
    if (continuous && offset.abs() < 20000) return;
    // A slightly early or late native report changes the rate briefly. Pause,
    // buffering and seeks still take effect at the reported position immediately.
    if (!continuous) _clock.value = micros;
    if (playing && lyrics.isSynced && target > position) {
      _clock.animateWith(
        _PlaybackSweep(
          start: _clock.value,
          correction: continuous ? offset : 0,
          end: target.inMicroseconds.toDouble(),
        ),
      );
    }
  }

  void _updateCue() {
    final lyrics = widget.lyrics!;
    final elapsed = math.max(0, _clock.value.round());
    final time = Duration(microseconds: elapsed);
    final cue = lyrics.at(time);
    _position.value = time;
    final focus = (track: _sample?.currentItem, lyrics: lyrics, cue: cue);
    if (!_visible || _focus != focus) {
      setState(() {
        _visible = true;
        _focus = focus;
      });
    }
  }

  @override
  void dispose() {
    _unlisten(widget);
    _clock.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focus = _focus;
    if (focus == null) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.topCenter,
      child: FractionallySizedBox(
        widthFactor: 1,
        heightFactor: CurvedWallProjection.wallTopFraction,
        child: SafeArea(
          bottom: false,
          child: IgnorePointer(
            ignoring: !_visible,
            child: TweenAnimationBuilder<double>(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
              tween: Tween(begin: 0, end: _visible ? 1 : 0),
              builder: (_, alpha, child) => alpha == 0
                  ? const SizedBox.shrink()
                  : Opacity(opacity: alpha, child: child),
              child: LyricsViewport(
                key: ValueKey((focus.track, focus.lyrics)),
                lyrics: focus.lyrics,
                index: focus.cue.index,
                activeLines: focus.cue.active,
                position: _position,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Media time in microseconds. Small corrections settle over 320 ms, without
/// moving the current frame backwards or waiting for another transport sample.
class _PlaybackSweep extends Simulation {
  _PlaybackSweep({
    required this.start,
    required this.correction,
    required this.end,
  });
  final double start;
  final double correction;
  final double end;
  static const _settleSeconds = .32;
  static const _rate = Duration.microsecondsPerSecond;

  @override
  double x(double time) {
    final u = (time / _settleSeconds).clamp(0.0, 1.0);
    return math.min(
      end,
      start + time * _rate + correction * u * u * (3 - 2 * u),
    );
  }

  @override
  double dx(double time) {
    if (isDone(time)) return 0;
    final u = (time / _settleSeconds).clamp(0.0, 1.0);
    return _rate + correction * 6 * u * (1 - u) / _settleSeconds;
  }

  @override
  bool isDone(double time) => x(time) >= end;
}
