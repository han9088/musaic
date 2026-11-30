// 文件职责：批量绘制曲面网格，及远景光照。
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
    required this.hidden,
    required this.matchesSelection,
  }) : super(repaint: Listenable.merge([wall, artwork]));

  final CurvedWallController wall;
  final CurvedWallArtwork artwork;
  final WallAlbum Function(AlbumGridCell) albumAt;
  final AlbumGridCell? hidden;
  final bool Function(WallAlbum)? matchesSelection;
  final _textures = <WallTexture, _Mesh>{};
  final _spare = <_Mesh>[];
  final _background = Paint()..color = const Color(0xff000000);

  @override
  void paint(Canvas canvas, Size size) {
    if (!wall.active.value || wall.flatAtEntry == null || size.isEmpty) return;
    final projection = CurvedWallProjection(wall, size);
    for (final mesh in _textures.values) {
      mesh.reset();
      _spare.add(mesh);
    }
    _textures.clear();
    artwork.beginFrame();
    // 抬起的封面由上层 Widget 绘制，原格露出画布底色。
    final matches = matchesSelection;
    for (final (cell, bounds) in projection.visibleTiles()) {
      if (cell == hidden) continue;
      final album = albumAt(cell);
      if (matches != null &&
          matches(album) &&
          projection.selectionOpacity(cell) == 1) {
        continue;
      }
      final art = artwork.textureFor(album, bounds.longestSide);
      final mesh = _textures.putIfAbsent(
        art.texture,
        () => _spare.isEmpty ? _Mesh() : _spare.removeLast(),
      );
      // 相邻格使用同样的边界采样，避免不同细分密度留下裂缝。
      mesh.add(projection, cell, art.source);
    }

    canvas.save();
    canvas.clipRect(projection.clip, doAntiAlias: false);
    canvas.drawRect(projection.clip, _background);
    _draw(canvas);
    canvas.restore();
    artwork.finishFrame();
  }

  void _draw(Canvas canvas) {
    for (final entry in _textures.entries) {
      entry.value.draw(canvas, entry.key.paint);
    }
  }

  @override
  bool shouldRepaint(CurvedWallPainter oldDelegate) =>
      oldDelegate.artwork != artwork ||
      oldDelegate.wall != wall ||
      oldDelegate.albumAt != albumAt ||
      oldDelegate.hidden != hidden ||
      oldDelegate.matchesSelection != matchesSelection;
}

class _Mesh {
  // Keep texture sampling identical on both sides of the mode handoff.
  static const _divisions = 3;

  Float32List _xy = Float32List(0);
  Float32List _uv = Float32List(0);
  Int32List _colors = Int32List(0);
  Uint16List _indices = Uint16List(0);
  int _count = 0;
  int _indexCount = 0;

  void reset() {
    _count = 0;
    _indexCount = 0;
  }

  void add(CurvedWallProjection projection, AlbumGridCell cell, Rect uv) {
    const divisions = _divisions;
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
        _colors[n] = 0xff000000 | (light * 0x010101);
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
    if (vertices > _colors.length) {
      final capacity = math.max(vertices, math.max(64, _colors.length * 2));
      _xy = Float32List(capacity * 2)..setAll(0, _xy);
      _uv = Float32List(capacity * 2)..setAll(0, _uv);
      _colors = Int32List(capacity)..setAll(0, _colors);
    }
    if (indices > _indices.length) {
      _indices = Uint16List(
        math.max(indices, math.max(128, _indices.length * 2)),
      )..setAll(0, _indices);
    }
  }

  void draw(Canvas canvas, Paint paint) {
    if (_count == 0) return;
    final mesh = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_xy, 0, _count * 2),
      textureCoordinates: Float32List.sublistView(_uv, 0, _count * 2),
      colors: Int32List.sublistView(_colors, 0, _count),
      indices: Uint16List.sublistView(_indices, 0, _indexCount),
    );
    canvas.drawVertices(mesh, BlendMode.modulate, paint);
    mesh.dispose();
  }
}
