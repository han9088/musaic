import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import '../../ui/transitions/source_tile_motion.dart';

class EmptyAlbumBackground extends StatefulWidget {
  const EmptyAlbumBackground({
    super.key,
    required this.cellSize,
    required this.paused,
    this.exitTimeline,
    this.exitMotions = const {},
  });

  final double cellSize;
  final bool paused;
  final AnimationController? exitTimeline;
  final Map<(int, int), SourceTileMotion> exitMotions;

  @override
  EmptyAlbumBackgroundState createState() => EmptyAlbumBackgroundState();
}

class EmptyAlbumBackgroundState extends State<EmptyAlbumBackground>
    with SingleTickerProviderStateMixin {
  final _elapsed = ValueNotifier(Duration.zero);
  final _direction = math.Random().nextDouble() * 2 * math.pi;
  late final _velocity =
      Offset(math.cos(_direction), math.sin(_direction)) * 22;
  late final Ticker _ticker = createTicker(
    (elapsed) => _elapsed.value = _segmentStart + elapsed,
  );
  Duration _segmentStart = Duration.zero;
  bool _moving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _moving = !MediaQuery.disableAnimationsOf(context);
    _syncTicker();
  }

  @override
  void didUpdateWidget(EmptyAlbumBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.paused != widget.paused) _syncTicker();
  }

  void _syncTicker() {
    if (!_moving || widget.paused) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _segmentStart = _elapsed.value;
      _ticker.start();
    }
  }

  ({Map<(int, int), SourceTileMotion> tiles, double durationMs}) planExit() {
    final viewport = context.size ?? Size.zero;
    final cells = <({int row, int column, Rect rect})>[];
    _grid.visitTiles(viewport, (row, column, rect, _) {
      cells.add((row: row, column: column, rect: rect));
    });
    return SourceTileMotion.exit(cells, viewport);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _elapsed.dispose();
    super.dispose();
  }

  _EmptyAlbumGrid get _grid => _EmptyAlbumGrid(
    _elapsed,
    cellSize: widget.cellSize,
    velocity: _velocity,
    moving: _moving,
    exitTimeline: widget.exitTimeline,
    exitMotions: widget.exitMotions,
  );

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _grid,
      willChange: (_moving && !widget.paused) || widget.exitTimeline != null,
    ),
  );
}

class _EmptyAlbumGrid extends CustomPainter {
  _EmptyAlbumGrid(
    this.elapsed, {
    required this.cellSize,
    required this.velocity,
    required this.moving,
    required this.exitTimeline,
    required this.exitMotions,
  }) : super(repaint: Listenable.merge([elapsed, exitTimeline]));

  final ValueListenable<Duration> elapsed;
  final double cellSize;
  final Offset velocity;
  final bool moving;
  final AnimationController? exitTimeline;
  final Map<(int, int), SourceTileMotion> exitMotions;

  void visitTiles(
    Size size,
    void Function(int row, int column, Rect rect, Color color) visit,
  ) {
    if (size.isEmpty) return;

    // Match the drift and brightness wave in web/index.html.
    final cell = cellSize;
    final period = cell * 2;
    final seconds = moving ? elapsed.value.inMicroseconds / 1000000 : 0.0;
    final left = (seconds * velocity.dx) % period - period;
    final top = (seconds * velocity.dy) % period - period;
    final waveY = size.height * (1 - math.cos(seconds * 2 * math.pi / 6.2)) / 2;
    for (var row = 0; top + row * cell < size.height; row++) {
      final y = top + row * cell;
      if (y + cell <= 0) continue;
      final distance = (y + cell / 2 - waveY).abs();
      final intensity = math.max(0.0, 1 - distance / (size.height * 0.28));
      final wave = intensity * intensity * (3 - 2 * intensity);
      final color = const Color(0xff202020)
          .withValues(alpha: moving ? 0.3 + 0.46 * wave : 0.36);
      for (
        var column = row.isOdd ? 1 : 0;
        left + column * cell < size.width;
        column += 2
      ) {
        final x = left + column * cell;
        if (x + cell > 0) {
          visit(row, column, Rect.fromLTWH(x, y, cell, cell), color);
        }
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final timeline = exitTimeline;
    final elapsedMs = timeline == null
        ? 0.0
        : timeline.value * timeline.duration!.inMilliseconds;
    final paint = Paint()..isAntiAlias = false;
    final centeredCell = Rect.fromCenter(
      center: Offset.zero,
      width: cellSize,
      height: cellSize,
    );

    canvas.save();
    canvas.clipRect(Offset.zero & size, doAntiAlias: false);
    canvas.drawColor(Colors.black, BlendMode.src);
    visitTiles(size, (row, column, rect, color) {
      if (timeline == null) {
        canvas.drawRect(rect, paint..color = color);
        return;
      }
      final motion = exitMotions[(row, column)];
      if (motion == null) return;
      if (elapsedMs <= motion.startMs) {
        canvas.drawRect(motion.rect, paint..color = color);
        return;
      }
      if (elapsedMs >= motion.startMs + tileOutDurationMs) return;
      final frame = motion.exitTransform(
        elapsedMs: elapsedMs,
        viewport: size,
        scale: 1,
        tileSize: cellSize,
      );
      canvas.save();
      canvas.translate(motion.rect.center.dx, motion.rect.center.dy);
      canvas.transform(frame.transform.storage);
      canvas.drawRect(
        centeredCell,
        paint..color = color.withValues(alpha: color.a * frame.alpha),
      );
      canvas.restore();
    });
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EmptyAlbumGrid oldDelegate) =>
      elapsed != oldDelegate.elapsed ||
      cellSize != oldDelegate.cellSize ||
      velocity != oldDelegate.velocity ||
      moving != oldDelegate.moving ||
      exitTimeline != oldDelegate.exitTimeline ||
      exitMotions != oldDelegate.exitMotions;
}
