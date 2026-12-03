import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/music/music_models.dart';
import '../canvas/curved_wall/curved_wall_controller.dart';
import '../music/playback/album_playback.dart';
import 'demo_lyrics.dart';

class CoverFloorLyricsView extends StatelessWidget {
  const CoverFloorLyricsView({
    super.key,
    required this.wall,
    required this.playback,
  });

  final CurvedWallController wall;
  final AlbumPlayback playback;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // The control offset follows expansion without ticking during floor scrolling.
    listenable: Listenable.merge([wall.controlDrop, wall.visible]),
    builder: (_, _) {
      if (!wall.visible.value || wall.progress != 1) {
        return const SizedBox.shrink();
      }
      return IgnorePointer(
        child: Align(
          alignment: Alignment.topCenter,
          child: FractionallySizedBox(
            widthFactor: 1,
            heightFactor: .5,
            child: SafeArea(
              bottom: false,
              minimum: const EdgeInsets.symmetric(horizontal: 24),
              child: Center(child: _LyricLine(playback: playback)),
            ),
          ),
        ),
      );
    },
  );
}

class _LyricLine extends StatefulWidget {
  const _LyricLine({required this.playback});

  final AlbumPlayback playback;

  @override
  State<_LyricLine> createState() => _LyricLineState();
}

class _LyricLineState extends State<_LyricLine> {
  Timer? _timer;
  String? _line;

  @override
  void initState() {
    super.initState();
    widget.playback.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(_LyricLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playback == oldWidget.playback) return;
    oldWidget.playback.removeListener(_sync);
    widget.playback.addListener(_sync);
    _sync();
  }

  void _sync() {
    final position = switch (widget.playback.status) {
      MusicPlaybackStatus.playing ||
      MusicPlaybackStatus.paused ||
      MusicPlaybackStatus.buffering => widget.playback.currentPosition,
      _ => null,
    };
    if (position == null) {
      _timer?.cancel();
      _timer = null;
    } else {
      // AlbumPlayback intentionally omits position-only notifications.
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => _sync(),
      );
    }
    final line = position == null ? null : demoLyricAt(position);
    if (_line != line) setState(() => _line = line);
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.playback.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final line = _line;
    if (line == null) return const SizedBox.shrink();
    return Text(
      line,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.headlineSmall
          ?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
    );
  }
}
