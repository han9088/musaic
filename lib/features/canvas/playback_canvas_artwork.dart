import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../services/music/mobile_media_session.dart';

/// Keeps a still of the visible canvas available to the system media session.
class PlaybackCanvasArtwork extends StatefulWidget {
  const PlaybackCanvasArtwork({
    super.key,
    required this.session,
    required this.appearance,
    required this.child,
  });

  final MobileMediaSession session;
  final Object appearance;
  final Widget child;

  @override
  State<PlaybackCanvasArtwork> createState() => _PlaybackCanvasArtworkState();
}

class _PlaybackCanvasArtworkState extends State<PlaybackCanvasArtwork> {
  final _key = GlobalKey();
  late final AppLifecycleListener _lifecycle;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.session.track.addListener(_schedule);
    _lifecycle = AppLifecycleListener(
      onResume: _schedule,
      onInactive: _beforeLock,
    );
    _schedule();
  }

  @override
  void didUpdateWidget(PlaybackCanvasArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session != oldWidget.session) {
      oldWidget.session.track.removeListener(_schedule);
      widget.session.track.addListener(_schedule);
    }
    if (widget.session != oldWidget.session ||
        widget.appearance != oldWidget.appearance) {
      _schedule();
    }
  }

  void _beforeLock() {
    if (widget.session.track.value != null) unawaited(_capture(++_generation));
  }

  void _schedule() {
    final generation = ++_generation;
    final binding = WidgetsBinding.instance;
    if (widget.session.track.value == null ||
        binding.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    binding.addPostFrameCallback((_) {
      if (mounted && generation == _generation) unawaited(_capture(generation));
    });
    binding.ensureVisualUpdate();
  }

  Future<void> _capture(int generation) async {
    final ref = widget.session.track.value;
    final boundary =
        _key.currentContext?.findRenderObject() as _CanvasBoundary?;
    if (ref == null || boundary == null) return;
    ui.Image? image;
    try {
      image = await boundary.capture();
      if (image == null || !mounted || generation != _generation) return;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null || !mounted || generation != _generation) return;
      final artwork = await widget.session.cacheArtwork(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      if (artwork != null && mounted && generation == _generation) {
        widget.session.setArtwork(ref, artwork);
      }
    } catch (error) {
      debugPrint('Could not capture lock screen artwork: ${error.runtimeType}');
    } finally {
      image?.dispose();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.session.track.removeListener(_schedule);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ArtworkBoundary(key: _key, child: widget.child);
}

class _ArtworkBoundary extends RepaintBoundary {
  const _ArtworkBoundary({super.key, required super.child});

  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) =>
      _CanvasBoundary();
}

class _CanvasBoundary extends RenderRepaintBoundary {
  Future<ui.Image?> capture() async {
    final painted = layer;
    if (painted is! OffsetLayer ||
        !painted.attached ||
        !hasSize ||
        size.isEmpty) {
      return null;
    }
    final side = size.shortestSide;
    final square = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side,
      height: side,
    );
    return painted.toImage(square, pixelRatio: 512 / side);
  }
}
