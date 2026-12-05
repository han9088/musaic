// 非交互的浮起副本共用一张带封面、阴影和播放按钮的纹理。
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../music/playback/album_playback.dart';
import 'album_grid_snapshot.dart';

class FlatLiftedAlbumCopies extends StatefulWidget {
  const FlatLiftedAlbumCopies({
    super.key,
    required this.cells,
    required this.origin,
    required this.scale,
    required this.cover,
    required this.playback,
    required this.asset,
    required this.title,
  });

  final List<AlbumGridCell> cells;
  final Offset origin;
  final Animation<double> scale;
  final Widget cover;
  final AlbumPlayback? playback;
  final String asset;
  final String title;

  @override
  State<FlatLiftedAlbumCopies> createState() => _FlatLiftedAlbumCopiesState();
}

class _FlatLiftedAlbumCopiesState extends State<FlatLiftedAlbumCopies>
    with SingleTickerProviderStateMixin {
  static const _padding = 40.0;
  final _snapshot = SnapshotController()..allowSnapshotting = true;
  final _copies = _CopiesPainter();
  late final Ticker _loading = createTicker((_) => _snapshot.clear());
  (bool, bool, bool)? _chrome;

  @override
  void initState() {
    super.initState();
    widget.scale.addListener(_copies.repaint);
  }

  @override
  void didUpdateWidget(FlatLiftedAlbumCopies oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scale != widget.scale) {
      oldWidget.scale.removeListener(_copies.repaint);
      widget.scale.addListener(_copies.repaint);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _snapshot.clear();
  }

  @override
  void dispose() {
    widget.scale.removeListener(_copies.repaint);
    _loading.dispose();
    _snapshot.dispose();
    _copies.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _copies.update(widget.cells, widget.origin, widget.scale);
    return ListenableBuilder(
      listenable: widget.playback ?? const AlwaysStoppedAnimation(false),
      builder: (context, _) {
        final playback = widget.playback;
        final loading =
            playback?.showsAlbumLoading(widget.asset, widget.title) ?? false;
        final chrome = (
          playback?.supportsPlayback ?? false,
          playback?.isPlaying(widget.asset, widget.title) ?? false,
          loading,
        );
        if (_chrome != chrome) {
          _chrome = chrome;
          _snapshot.clear();
        }
        if (loading && !MediaQuery.disableAnimationsOf(context)) {
          if (!_loading.isActive) _loading.start();
        } else if (_loading.isActive) {
          _loading.stop();
        }
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              top: 0,
              width: albumGridExtent + 2 * _padding,
              height: albumGridExtent + 2 * _padding,
              child: SnapshotWidget(
                controller: _snapshot,
                painter: _copies,
                child: Padding(
                  padding: const EdgeInsets.all(_padding),
                  child: _SnapshotSource(
                    controller: _snapshot,
                    child: widget.cover,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

// An image may arrive after the first snapshot, or be replaced by a custom
// cover or Xerox rendition. Refresh only when the source itself needs paint.
class _SnapshotSource extends SingleChildRenderObjectWidget {
  const _SnapshotSource({required this.controller, required super.child});
  final SnapshotController controller;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSnapshotSource(controller);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSnapshotSource renderObject,
  ) {
    renderObject.controller = controller;
  }
}

class _RenderSnapshotSource extends RenderProxyBox {
  _RenderSnapshotSource(this.controller);
  SnapshotController controller;

  @override
  void markNeedsPaint() {
    super.markNeedsPaint();
    if (attached) controller.clear();
  }
}

class _CopiesPainter extends SnapshotPainter {
  late List<AlbumGridCell> _cells;
  late Offset _origin;
  late Animation<double> _scale;
  var _transforms = Float32List(0);
  var _rects = Float32List(0);
  final _paint = Paint()..filterQuality = FilterQuality.low;

  void update(
    List<AlbumGridCell> cells,
    Offset origin,
    Animation<double> scale,
  ) {
    _cells = cells;
    _origin = origin;
    _scale = scale;
    if (_transforms.length != 4 * cells.length) {
      _transforms = Float32List(4 * cells.length);
      _rects = Float32List(4 * cells.length);
    }
    repaint();
  }

  void repaint() => notifyListeners();

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {
    final scale = _scale.value;
    final left = albumGridExtent / 2 - size.width * scale / 2 - _origin.dx;
    final top = albumGridExtent / 2 - size.height * scale / 2 - _origin.dy;
    for (var i = 0; i < _cells.length; i++) {
      final (row, column) = _cells[i];
      final j = i * 4;
      _transforms[j] = scale / pixelRatio;
      _transforms[j + 2] = column * albumGridExtent + left;
      _transforms[j + 3] = row * albumGridExtent + top;
      _rects[j + 2] = sourceSize.width;
      _rects[j + 3] = sourceSize.height;
    }
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.drawRawAtlas(image, _transforms, _rects, null, null, null, _paint);
    canvas.restore();
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) {
    painter(context, offset);
  }

  @override
  bool shouldRepaint(_CopiesPainter oldDelegate) => oldDelegate != this;
}
