// 文件职责：保留原平面画布并在曲面状态接管绘制与投影命中。
import 'package:flutter/widgets.dart';

import '../album_grid_snapshot.dart';
import 'curved_wall_artwork.dart';
import 'curved_wall_controller.dart';
import 'curved_wall_exit_gesture.dart';
import 'curved_wall_painter.dart';
import 'curved_wall_projection.dart';

class CurvedWallView extends StatefulWidget {
  const CurvedWallView({
    super.key,
    required this.wall,
    required this.flat,
    required this.artworkKey,
    required this.createArtwork,
    required this.albumAt,
    required this.onSelect,
    required this.onDismiss,
    required this.onLongPress,
    required this.buildSelectedCover,
    this.matchesSelection,
    this.selectionLift = const AlwaysStoppedAnimation(1.0),
    this.selectionClosing = false,
    this.hidden,
  });

  final CurvedWallController wall;
  final Widget flat;
  final Object artworkKey;
  final CurvedWallArtwork Function() createArtwork;
  final WallAlbum Function(AlbumGridCell) albumAt;
  final ValueChanged<AlbumGridCell> onSelect;
  final VoidCallback onDismiss;
  final void Function(AlbumGridCell, LongPressStartDetails) onLongPress;
  final bool Function(WallAlbum)? matchesSelection;
  final Widget Function(AlbumGridCell) buildSelectedCover;
  final Animation<double> selectionLift;
  final bool selectionClosing;
  final AlbumGridCell? hidden;

  @override
  State<CurvedWallView> createState() => _CurvedWallViewState();
}

class _CurvedWallViewState extends State<CurvedWallView> {
  CurvedWallArtwork? _artwork;
  bool _reduceMotion = false;
  final _surfaceReveal = ValueNotifier(0.0);

  @override
  void initState() {
    super.initState();
    widget.wall.addListener(_updateReveal);
    widget.wall.active.addListener(_toggleArtwork);
    widget.wall.visible.addListener(_setVisible);
    _toggleArtwork();
  }

  void _toggleArtwork() {
    if (widget.wall.active.value) {
      _artwork ??= widget.createArtwork();
      _setVisible();
    } else {
      _releaseArtwork();
    }
    _updateReveal();
  }

  void _updateReveal() {
    final wall = widget.wall;
    // 两个表面接缝只占最初几个逻辑像素，封面开始明显移动前结束叠绘。
    // 退出预览由曲面保留滚动位置，直到确认退出才交给平面画布。
    _surfaceReveal.value = !wall.active.value
        ? 0
        : _reduceMotion || wall.isPreviewingExit
        ? 1
        : CurvedWallProjection.smooth(0, .018, wall.progress);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _updateReveal();
  }

  void _setVisible() => _artwork?.setEnabled(widget.wall.visible.value);

  void _releaseArtwork() {
    final previous = _artwork;
    if (previous == null) return;
    _artwork = null;
    previous.setEnabled(false);
    // 当前 painter 仍监听资源直到本帧提交完毕。
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  @override
  void didUpdateWidget(CurvedWallView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wall != widget.wall) {
      oldWidget.wall.removeListener(_updateReveal);
      oldWidget.wall.active.removeListener(_toggleArtwork);
      oldWidget.wall.visible.removeListener(_setVisible);
      widget.wall.addListener(_updateReveal);
      widget.wall.active.addListener(_toggleArtwork);
      widget.wall.visible.addListener(_setVisible);
    }
    if (oldWidget.wall != widget.wall ||
        oldWidget.artworkKey != widget.artworkKey) {
      _releaseArtwork();
      _toggleArtwork();
    }
  }

  @override
  void dispose() {
    widget.wall.removeListener(_updateReveal);
    widget.wall.active.removeListener(_toggleArtwork);
    widget.wall.visible.removeListener(_setVisible);
    _releaseArtwork();
    _surfaceReveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.wall.active,
    builder: (context, active, flat) {
      final artwork = _artwork;
      // 曲面先接着原画布绘制，避免刚切换时占位网格盖住整屏。
      return Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          ValueListenableBuilder<double>(
            valueListenable: _surfaceReveal,
            child: IgnorePointer(ignoring: active, child: flat),
            builder: (_, opacity, child) =>
                Offstage(offstage: active && opacity == 1, child: child),
          ),
          if (active && artwork != null)
            RawGestureDetector(
              key: ObjectKey(widget.wall),
              excludeFromSemantics: true,
              gestures: {
                CurvedWallExitGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      CurvedWallExitGestureRecognizer
                    >(
                      () => CurvedWallExitGestureRecognizer(widget.wall),
                      (_) {},
                    ),
              },
              child: _curved(artwork),
            ),
        ],
      );
    },
    child: widget.flat,
  );

  Widget _curved(CurvedWallArtwork artwork) {
    final wall = widget.wall;
    return LayoutBuilder(
      builder: (_, constraints) {
        final size = constraints.biggest;
        final matches = widget.matchesSelection;
        var mountedCovers = <AlbumGridCell, Widget>{};
        AlbumGridCell? cellAt(Offset position) {
          if (!wall.canSelect || size.isEmpty) return null;
          final projection = CurvedWallProjection(wall, size);
          final cell = projection.hit(position);
          return cell != null && projection.canLift(cell) ? cell : null;
        }

        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (event) {
                if (!wall.canSelect) return;
                if (matches != null && !widget.selectionClosing) {
                  widget.onDismiss();
                  return;
                }
                if (cellAt(event.localPosition) case final cell?) {
                  widget.onSelect(cell);
                }
              },
              onLongPressStart: (event) {
                if (cellAt(event.localPosition) case final cell?) {
                  widget.onLongPress(cell, event);
                }
              },
              child: ValueListenableBuilder<double>(
                valueListenable: _surfaceReveal,
                builder: (_, opacity, child) =>
                    Opacity(opacity: opacity, child: child),
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: CurvedWallPainter(
                      wall: wall,
                      artwork: artwork,
                      albumAt: widget.albumAt,
                      hidden: widget.hidden,
                      matchesSelection: matches,
                    ),
                  ),
                ),
              ),
            ),
            if (matches != null)
              AnimatedBuilder(
                animation: Listenable.merge([
                  wall,
                  wall.visible,
                  widget.selectionLift,
                ]),
                builder: (_, _) {
                  if (!wall.active.value ||
                      wall.flatAtEntry == null ||
                      size.isEmpty) {
                    mountedCovers.clear();
                    return const SizedBox.shrink();
                  }
                  final projection = CurvedWallProjection(wall, size);
                  final next = <AlbumGridCell, Widget>{};
                  final near = <Widget>[];
                  final far = <Widget>[];
                  for (final (cell, transform, _) in projection.raisedCovers(
                    (cell) => matches(widget.albumAt(cell)),
                    widget.selectionLift.value,
                  )) {
                    // 详情接管被点击的封面，其余副本保持立起。
                    if (cell == widget.hidden) continue;
                    final cover =
                        mountedCovers[cell] ?? widget.buildSelectedCover(cell);
                    next[cell] = cover;
                    (projection.canLift(cell) ? near : far).add(
                      Align(
                        key: ValueKey(cell),
                        alignment: Alignment.topLeft,
                        child: Transform(
                          transform: transform,
                          child: SizedBox.square(
                            dimension: albumGridExtent,
                            child: cover,
                          ),
                        ),
                      ),
                    );
                  }
                  mountedCovers = next;
                  // 所有副本滚出视口时只停止绘制，继续保留专辑的选中状态。
                  if (near.isEmpty && far.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return ClipRect(
                    child: IgnorePointer(
                      ignoring: widget.selectionClosing || !wall.canSelect,
                      child: Stack(
                        fit: StackFit.expand,
                        clipBehavior: Clip.none,
                        children: [
                          if (far.isNotEmpty)
                            Opacity(
                              opacity: projection.distantLiftOpacity,
                              child: Stack(
                                fit: StackFit.expand,
                                clipBehavior: Clip.none,
                                children: far.reversed.toList(),
                              ),
                            ),
                          ...near.reversed,
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
  }
}
