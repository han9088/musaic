// 文件职责：保留原平面画布并在曲面状态接管绘制与投影命中。
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../album_grid_snapshot.dart';
import 'curved_wall_artwork.dart';
import 'curved_wall_controller.dart';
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
    required this.onLongPress,
    this.selected,
    this.selectedCover,
    this.hidden,
  });

  final CurvedWallController wall;
  final Widget flat;
  final Object artworkKey;
  final CurvedWallArtwork Function() createArtwork;
  final WallAlbum Function(AlbumGridCell) albumAt;
  final ValueChanged<AlbumGridCell> onSelect;
  final void Function(AlbumGridCell, LongPressStartDetails) onLongPress;
  final AlbumGridCell? selected;
  final Widget? selectedCover;
  final AlbumGridCell? hidden;

  @override
  State<CurvedWallView> createState() => _CurvedWallViewState();
}

class _CurvedWallViewState extends State<CurvedWallView> {
  static Future<ui.FragmentProgram>? _program;
  ui.FragmentShader? _shader;
  CurvedWallArtwork? _artwork;

  @override
  void initState() {
    super.initState();
    widget.wall.active.addListener(_toggleArtwork);
    widget.wall.visible.addListener(_setVisible);
    _toggleArtwork();
    if (ui.ImageFilter.isShaderFilterSupported) unawaited(_prepareShader());
  }

  Future<void> _prepareShader() async {
    try {
      final program = await (_program ??= ui.FragmentProgram.fromAsset(
        'shaders/curved_wall_focus.frag',
      ));
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (_) {
      // 不支持滤镜或着色器装载失败时沿用同一网格的加权采样。
    }
  }

  void _toggleArtwork() {
    if (widget.wall.active.value) {
      _artwork ??= widget.createArtwork();
      _setVisible();
    } else {
      _releaseArtwork();
    }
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
      oldWidget.wall.active.removeListener(_toggleArtwork);
      oldWidget.wall.visible.removeListener(_setVisible);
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
    widget.wall.active.removeListener(_toggleArtwork);
    widget.wall.visible.removeListener(_setVisible);
    _releaseArtwork();
    final shader = _shader;
    if (shader != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => shader.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.wall.active,
    builder: (context, active, flat) => Stack(
      fit: StackFit.expand,
      children: [
        Offstage(offstage: active, child: flat),
        if (active)
          if (_artwork case final artwork?) _curved(context, artwork),
      ],
    ),
    child: widget.flat,
  );

  Widget _curved(BuildContext context, CurvedWallArtwork artwork) {
    final wall = widget.wall;
    return LayoutBuilder(
      builder: (_, constraints) {
        final size = constraints.biggest;
        AlbumGridCell? cellAt(Offset position) {
          if (!wall.canSelect || size.isEmpty) return null;
          return CurvedWallProjection(wall, size).hit(position);
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (event) {
                if (cellAt(event.localPosition) case final cell?) {
                  widget.onSelect(cell);
                }
              },
              onLongPressStart: (event) {
                if (cellAt(event.localPosition) case final cell?) {
                  widget.onLongPress(cell, event);
                }
              },
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: CurvedWallPainter(
                    wall: wall,
                    artwork: artwork,
                    albumAt: widget.albumAt,
                    dpr: MediaQuery.devicePixelRatioOf(context),
                    shader: _shader,
                    hidden: widget.hidden,
                  ),
                ),
              ),
            ),
            if (widget.selectedCover != null)
              AnimatedBuilder(
                animation: wall,
                child: widget.selectedCover,
                builder: (_, child) {
                  if (!wall.canSelect ||
                      widget.selected == null ||
                      size.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  final projection = CurvedWallProjection(wall, size);
                  final rect = CurvedWallProjection.boundsOf(
                    projection.corners(widget.selected!),
                  );
                  if (!rect.isFinite ||
                      !rect.overlaps(projection.clip) ||
                      rect.height < 12) {
                    return const SizedBox.shrink();
                  }
                  return ClipRect(
                    clipper: _WallClipper(projection.clip),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Transform.translate(
                        offset: rect.topLeft,
                        child: SizedBox.fromSize(size: rect.size, child: child),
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

class _WallClipper extends CustomClipper<Rect> {
  const _WallClipper(this.rect);
  final Rect rect;
  @override
  Rect getClip(Size size) => rect;
  @override
  bool shouldReclip(_WallClipper oldClipper) => rect != oldClipper.rect;
}
