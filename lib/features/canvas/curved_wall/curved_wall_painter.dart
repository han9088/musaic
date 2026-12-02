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
  static Uint16List _indices = Uint16List(0);
  int _count = 0;

  void reset() {
    _count = 0;
  }

  void add(CurvedWallProjection projection, AlbumGridCell cell, Rect uv) {
    const divisions = _divisions;
    final side = divisions + 1;
    final vertices = side * side;
    if (_count + vertices > 65535) return;
    _reserve(_count + vertices);

    final (row, col) = cell;
    for (var y = 0; y < side; y++) {
      final v = y / divisions;
      final scanline = projection.rowAt(row + v);
      for (var x = 0; x < side; x++) {
        final u = x / divisions;
        final point = scanline.point(col + u);
        final n = _count++;
        _xy[n * 2] = point.dx;
        _xy[n * 2 + 1] = point.dy;
        _uv[n * 2] = uv.left + u * uv.width;
        _uv[n * 2 + 1] = uv.top + v * uv.height;
        _colors[n] = scanline.colorAt(point.dx);
      }
    }
  }

  void _reserve(int vertices) {
    if (vertices <= _colors.length) return;
    final capacity = math.max(vertices, math.max(64, _colors.length * 2));
    _xy = Float32List(capacity * 2)..setAll(0, _xy);
    _uv = Float32List(capacity * 2)..setAll(0, _uv);
    _colors = Int32List(capacity)..setAll(0, _colors);
  }

  // 所有纹理批次使用同一套三角形连接关系，仅在格子数创新高时扩容。
  static Uint16List _tileIndices(int tiles) {
    const side = _divisions + 1;
    const perTile = _divisions * _divisions * 6;
    final needed = tiles * perTile;
    if (needed > _indices.length) {
      final capacity = math.min(
        65536 ~/ (side * side),
        math.max(tiles, math.max(4, 2 * _indices.length ~/ perTile)),
      );
      final next = Uint16List(capacity * perTile)..setAll(0, _indices);
      var index = _indices.length;
      for (var tile = index ~/ perTile; tile < capacity; tile++) {
        for (var y = 0; y < _divisions; y++) {
          for (var x = 0; x < _divisions; x++) {
            final a = tile * side * side + y * side + x;
            next[index++] = a;
            next[index++] = a + 1;
            next[index++] = a + side;
            next[index++] = a + 1;
            next[index++] = a + side + 1;
            next[index++] = a + side;
          }
        }
      }
      _indices = next;
    }
    return Uint16List.sublistView(_indices, 0, needed);
  }

  void draw(Canvas canvas, Paint paint) {
    if (_count == 0) return;
    final mesh = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_xy, 0, _count * 2),
      textureCoordinates: Float32List.sublistView(_uv, 0, _count * 2),
      colors: Int32List.sublistView(_colors, 0, _count),
      indices: _tileIndices(_count ~/ ((_divisions + 1) * (_divisions + 1))),
    );
    canvas.drawVertices(mesh, BlendMode.modulate, paint);
    mesh.dispose();
  }
}
