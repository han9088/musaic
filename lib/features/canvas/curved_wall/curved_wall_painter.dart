// 文件职责：批量绘制曲面网格，在同一个效果缓冲上完成景深采样。
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show Listenable;
import 'package:flutter/rendering.dart';

import '../album_grid_snapshot.dart';
import 'curved_wall_artwork.dart';
import 'curved_wall_controller.dart';
import 'curved_wall_projection.dart';

class CurvedWallPainter extends CustomPainter {
  CurvedWallPainter({
    required this.wall,
    required this.artwork,
    required this.albumAt,
    required this.dpr,
    required this.shader,
    required this.hidden,
  }) : super(repaint: Listenable.merge([wall, artwork]));

  final CurvedWallController wall;
  final CurvedWallArtwork artwork;
  final WallAlbum Function(AlbumGridCell) albumAt;
  final double dpr;
  final ui.FragmentShader? shader;
  final AlbumGridCell? hidden;
  final _textures = <WallTexture, _Mesh>{};
  final _spare = <_Mesh>[];
  final _empty = _Mesh();
  final _background = Paint()..color = const Color(0xff000000);
  final _placeholder = Paint()..color = const Color(0xff161616);
  static final _samples = <(double, double, double)>[
    (0, 0, .16),
    for (var i = 0; i < 6; i++)
      (math.cos(i * math.pi / 3) * .60, math.sin(i * math.pi / 3) * .60, .10),
    for (var i = 0; i < 6; i++)
      (
        math.cos((i + .5) * math.pi / 3) * 1.25,
        math.sin((i + .5) * math.pi / 3) * 1.25,
        .04,
      ),
  ];
  ui.ImageFilter? _filter;

  @override
  void paint(Canvas canvas, Size size) {
    if (!wall.active.value || wall.flatAtEntry == null || size.isEmpty) return;
    final projection = CurvedWallProjection(wall, size);
    for (final mesh in _textures.values) {
      mesh.reset();
      _spare.add(mesh);
    }
    _textures.clear();
    _empty.reset();
    artwork.beginFrame();
    for (final (cell, bounds) in projection.visibleTiles()) {
      if (cell == hidden) continue;
      final art = artwork.textureFor(albumAt(cell), bounds.longestSide);
      final mesh = art == null
          ? _empty
          : _textures.putIfAbsent(
              art.texture,
              () => _spare.isEmpty ? _Mesh() : _spare.removeLast(),
            );
      // 相邻格使用同样的边界采样，避免不同细分密度留下裂缝。
      mesh.add(projection, cell, art?.source ?? Rect.zero, 3);
    }

    // 用三档稳定的图层边界，展开到位只分配下半屏。
    final layerTop = wall.progress == 1
        ? projection.wallTop
        : wall.progress >= .5
        ? projection.wallTop * .5
        : 0.0;
    final layer = Rect.fromLTWH(0, 0, size.width, size.height - layerTop);
    final filter = wall.progress > 0 ? _focusFilter(size, layerTop) : null;
    if (filter != null) {
      canvas.save();
      canvas.translate(0, layerTop);
      canvas.saveLayer(layer, Paint()..imageFilter = filter);
      canvas.drawRect(layer, _background);
      canvas.translate(0, -layerTop);
    }
    canvas.save();
    canvas.clipRect(projection.clip, doAntiAlias: false);
    if (filter == null) canvas.drawRect(projection.clip, _background);
    if (filter != null || wall.progress == 0) {
      _draw(canvas, 0, 0, 1, additive: false);
    } else {
      // 无滤镜着色器时，以网格半径反向偏移近似逐像素采样，共用同一组纹理。
      for (final (x, y, weight) in _samples) {
        _draw(canvas, x, y, weight, additive: true);
      }
    }
    canvas.restore();
    if (filter != null) {
      canvas.restore();
      canvas.restore();
    }
    artwork.finishFrame();
  }

  ui.ImageFilter? _focusFilter(Size size, double layerTop) {
    final shader = this.shader;
    if (shader == null) return null;
    final layerHeight = size.height - layerTop;
    final scale = math.min(
      dpr,
      math.min(1.5, math.min(1200 / size.width, 1000 / layerHeight)),
    );
    // Impeller 的矩阵滤镜与自定义滤镜组合在部分后端不能正确缩放输入。
    // 物理分辨率超出预算时直接在网格上采样，避免分配超预算的效果缓冲。
    if (dpr > scale) return null;
    shader
      ..setFloat(2, size.width)
      ..setFloat(3, size.height)
      ..setFloat(4, wall.progress)
      ..setFloat(5, layerTop);
    return _filter ??= ui.ImageFilter.shader(
      shader,
      filterQuality: FilterQuality.low,
    );
  }

  void _draw(
    Canvas canvas,
    double x,
    double y,
    double weight, {
    required bool additive,
  }) {
    final blend = additive ? BlendMode.plus : BlendMode.srcOver;
    _empty.draw(canvas, _placeholder..blendMode = blend, x, y, weight);
    for (final entry in _textures.entries) {
      entry.value.draw(
        canvas,
        entry.key.paint..blendMode = blend,
        x,
        y,
        weight,
      );
    }
  }

  @override
  bool shouldRepaint(CurvedWallPainter oldDelegate) =>
      oldDelegate.artwork != artwork ||
      oldDelegate.wall != wall ||
      oldDelegate.albumAt != albumAt ||
      oldDelegate.shader != shader ||
      oldDelegate.hidden != hidden ||
      oldDelegate.dpr != dpr;
}

class _Mesh {
  Float32List _xy = Float32List(0);
  Float32List _uv = Float32List(0);
  Float32List _radii = Float32List(0);
  Int32List _rgb = Int32List(0);
  Uint16List _indices = Uint16List(0);
  Float32List _sampleXY = Float32List(0);
  Int32List _sampleColors = Int32List(0);
  int _count = 0;
  int _indexCount = 0;

  void reset() {
    _count = 0;
    _indexCount = 0;
  }

  void add(
    CurvedWallProjection projection,
    AlbumGridCell cell,
    Rect uv,
    int divisions,
  ) {
    final side = divisions + 1;
    final vertices = side * side;
    final indices = divisions * divisions * 6;
    if (_count + vertices > 65535) return;
    _reserve(_count + vertices, _indexCount + indices);
    final start = _count;
    final (row, col) = cell;
    for (var y = 0; y < side; y++) {
      final v = y / divisions;
      for (var x = 0; x < side; x++) {
        final u = x / divisions;
        final point = projection.point(row + v, col + u);
        final light = (255 * projection.light(row + v, point.dx)).round().clamp(
          0,
          255,
        );
        final n = _count++;
        _xy[n * 2] = point.dx;
        _xy[n * 2 + 1] = point.dy;
        _uv[n * 2] = uv.left + u * uv.width;
        _uv[n * 2 + 1] = uv.top + v * uv.height;
        _radii[n] = projection.blurRadius(row + v, point.dx);
        _rgb[n] = light * 0x010101;
      }
    }
    for (var y = 0; y < divisions; y++) {
      for (var x = 0; x < divisions; x++) {
        final a = start + y * side + x;
        final b = a + 1;
        final c = a + side;
        final d = c + 1;
        _indices[_indexCount++] = a;
        _indices[_indexCount++] = b;
        _indices[_indexCount++] = c;
        _indices[_indexCount++] = b;
        _indices[_indexCount++] = d;
        _indices[_indexCount++] = c;
      }
    }
  }

  void _reserve(int vertices, int indices) {
    if (vertices > _rgb.length) {
      final capacity = math.max(vertices, math.max(64, _rgb.length * 2));
      _xy = Float32List(capacity * 2)..setAll(0, _xy);
      _uv = Float32List(capacity * 2)..setAll(0, _uv);
      _radii = Float32List(capacity)..setAll(0, _radii);
      _rgb = Int32List(capacity)..setAll(0, _rgb);
      _sampleXY = Float32List(capacity * 2);
      _sampleColors = Int32List(capacity);
    }
    if (indices > _indices.length) {
      _indices = Uint16List(
        math.max(indices, math.max(128, _indices.length * 2)),
      )..setAll(0, _indices);
    }
  }

  void draw(Canvas canvas, Paint paint, double x, double y, double weight) {
    if (_count == 0) return;
    final moved = x != 0 || y != 0;
    final alpha = (255 * weight).round() << 24;
    for (var i = 0; i < _count; i++) {
      _sampleColors[i] = alpha | _rgb[i];
      if (moved) {
        _sampleXY[i * 2] = _xy[i * 2] - x * _radii[i];
        _sampleXY[i * 2 + 1] = _xy[i * 2 + 1] - y * _radii[i];
      }
    }
    final mesh = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(moved ? _sampleXY : _xy, 0, _count * 2),
      textureCoordinates: Float32List.sublistView(_uv, 0, _count * 2),
      colors: Int32List.sublistView(_sampleColors, 0, _count),
      indices: Uint16List.sublistView(_indices, 0, _indexCount),
    );
    canvas.drawVertices(mesh, BlendMode.modulate, paint);
    mesh.dispose();
  }
}
