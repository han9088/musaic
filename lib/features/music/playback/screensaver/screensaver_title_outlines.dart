import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Rasters the boundary of filled text so hidden stroke edges don't show.
final class ScreensaverTitleOutlines {
  static const _pixelBudget = 6 * 1024 * 1024;
  static const _maxImagePixels = 2 * 1024 * 1024;
  static const _maxImageSide = 4096.0;

  final _entries = <TextPainter, _OutlineImage>{};
  final _paint = Paint()..filterQuality = FilterQuality.low;
  int _cachedPixels = 0;
  double _pixelRatio = 1;

  set pixelRatio(double value) {
    if (_pixelRatio == value) return;
    clear();
    _pixelRatio = value;
  }

  void paint(Canvas canvas, TextPainter title, Offset offset, double fontSize) {
    var entry = _entries.remove(title);
    if (entry == null) {
      entry = _rasterize(title, fontSize);
      while (_cachedPixels + entry.pixels > _pixelBudget &&
          _entries.isNotEmpty) {
        remove(_entries.keys.first);
      }
      _cachedPixels += entry.pixels;
    }
    _entries[title] = entry;
    canvas.drawImageRect(
      entry.image,
      Offset.zero &
          Size(entry.image.width.toDouble(), entry.image.height.toDouble()),
      entry.bounds.shift(offset),
      _paint,
    );
  }

  _OutlineImage _rasterize(TextPainter title, double fontSize) {
    final stroke = math.max(1.25, fontSize * 0.010);
    // Fallback fonts and accents can extend beyond the paragraph box.
    final padding = fontSize * 0.35 + stroke;
    final bounds = (Offset.zero & title.size).inflate(padding);
    final scale = math.min(
      _pixelRatio,
      math.min(
        _maxImageSide / bounds.longestSide,
        math.sqrt(_maxImagePixels / (bounds.width * bounds.height)),
      ),
    );
    final width = (bounds.width * scale).ceil();
    final height = (bounds.height * scale).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    final layerBounds = Offset.zero & Size(width / scale, height / scale);
    final origin = -bounds.topLeft;
    canvas.saveLayer(
      layerBounds,
      Paint()
        ..imageFilter = ui.ImageFilter.dilate(radiusX: stroke, radiusY: stroke),
    );
    title.paint(canvas, origin);
    canvas.restore();
    canvas.saveLayer(layerBounds, Paint()..blendMode = BlendMode.dstOut);
    title.paint(canvas, origin);
    canvas.restore();
    final picture = recorder.endRecording();
    try {
      return _OutlineImage(
        picture.toImageSync(width, height),
        layerBounds.shift(bounds.topLeft),
      );
    } finally {
      picture.dispose();
    }
  }

  void remove(TextPainter title) {
    final entry = _entries.remove(title);
    if (entry == null) return;
    _cachedPixels -= entry.pixels;
    entry.image.dispose();
  }

  void clear() {
    for (final entry in _entries.values) {
      entry.image.dispose();
    }
    _entries.clear();
    _cachedPixels = 0;
  }
}

final class _OutlineImage {
  const _OutlineImage(this.image, this.bounds);

  final ui.Image image;
  final Rect bounds;
  int get pixels => image.width * image.height;
}
