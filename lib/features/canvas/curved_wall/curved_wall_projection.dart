// 文件职责：在同一套格位坐标上计算平面、曲面投影和可见性。
import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show Matrix4;

import '../album_grid_snapshot.dart';
import 'curved_wall_controller.dart';

class CurvedWallProjection {
  CurvedWallProjection(this.wall, this.size)
    : progress = wall.progress,
      wallTop = size.height * .5,
      focal = size.height * .5 * .92,
      horizon = size.height * .5 * .045,
      units = wall.tileWorld / albumGridExtent,
      rowAnchor = wall.anchor.dy / albumGridExtent - wall.scrollRows,
      zAnchor = depthAt((.5 - .045) / .92),
      _inwardBend = .6 * wall.progress * wall.progress * (1 - wall.progress),
      _upperCompression = _compressionAt(wall.progress) / size.height,
      flat = (wall.flatAtEntry!.clone()
        ..translateByDouble(0, wall.scrollScene, 0, 1));

  static const bend = .85;
  static const h = 2.65;
  static const b = 5.0;
  static const sideBend = .065 * bend;
  static const maxDepth = 65.0;
  static const _near = 1.25;
  static const _fadeStart = 22.0;
  static const _fadeEnd = 43.0;
  static const _maxTiles = 3000;

  final CurvedWallController wall;
  final Size size;
  final double progress;
  final double wallTop;
  final double focal;
  final double horizon;
  final double units;
  final double rowAnchor;
  final double zAnchor;
  final Matrix4 flat;
  final double _inwardBend;
  final double _upperCompression;

  Rect get clip => Offset.zero & size;
  double depth(double row) =>
      zAnchor - (row - rowAnchor) * wall.tileWorld - wall.scrollRemainder;

  static double qAt(double z) => h / z - bend / (z + b);

  // 把上沿的下移分散到拖拽过程，后段的卷入逐渐放缓。
  static double _compressionAt(double p) =>
      4 * math.pow(p, .75).toDouble() / (1 - .9 * p);

  static double depthAt(double q) {
    final safe = math.max(.0001, q);
    final term = safe * b - h + bend;
    return math.min(
      maxDepth,
      2 * h * b / (math.sqrt(term * term + 4 * safe * h * b) + term),
    );
  }

  Offset point(double row, double column) {
    final x = column * albumGridExtent;
    final y = row * albumGridExtent;
    final z = depth(row);
    final safe = z.clamp(_near, maxDepth);
    final a = (x - wall.anchor.dx) * units / safe;
    // 近端越过画面后用切线延伸深度，保留顺序且不会穿过投影奇点。
    final q =
        qAt(safe) +
        (z < _near
            ? (_near - z) *
                  (h / (_near * _near) - bend / math.pow(_near + b, 2))
            : 0);
    final curve = Offset(
      size.width / 2 + focal * a,
      wallTop + horizon + focal * (q + sideBend * a * a),
    );
    if (progress == 1) return curve;
    final plane = MatrixUtils.transformPoint(flat, Offset(x, y));
    if (progress == 0) return plane;

    final base = Offset.lerp(plane, curve, progress)!;
    final distance = wallTop - base.dy;
    if (distance <= 0) return base;

    // 压缩随距离连续变化且始终保留行序；在中线处斜率和曲率接回原投影。
    final squeeze = distance * _upperCompression;
    final upperDistance = distance / math.sqrt(1 + squeeze * squeeze);
    final t = (upperDistance / wallTop).clamp(0.0, 1.0);
    final inward = _inwardBend * t * t * t * (10 + t * (6 * t - 15));
    final center = size.width / 2;
    return Offset(
      center + (base.dx - center) * (1 - inward),
      wallTop - upperDistance,
    );
  }

  List<Offset> corners(AlbumGridCell cell) {
    final (r, c) = cell;
    return [
      point(r.toDouble(), c.toDouble()),
      point(r.toDouble(), c + 1.0),
      point(r + 1.0, c + 1.0),
      point(r + 1.0, c.toDouble()),
    ];
  }

  static Rect boundsOf(List<Offset> corners) {
    var left = double.infinity;
    var top = double.infinity;
    var right = -double.infinity;
    var bottom = -double.infinity;
    for (final p in corners) {
      left = math.min(left, p.dx);
      top = math.min(top, p.dy);
      right = math.max(right, p.dx);
      bottom = math.max(bottom, p.dy);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  Iterable<(AlbumGridCell, Rect)> visibleTiles() sync* {
    final centerCol = wall.anchor.dx / albumGridExtent;
    final flatY = size.height * .7 / (wall.zoom * albumGridExtent);
    final nearRow = rowAnchor + (zAnchor - _near) / wall.tileWorld + 2;
    final farRow = rowAnchor + (zAnchor - _fadeEnd) / wall.tileWorld - 1;
    final first = (progress == 1 ? farRow : math.min(farRow, rowAnchor - flatY))
        .floor();
    final last =
        (progress == 1 ? nearRow : math.max(nearRow, rowAnchor + flatY)).ceil();
    final visible = clip;
    var count = 0;
    // 逐行按当前投影的横向密度裁剪，先保留近处大封面。
    for (var row = last; row >= first; row--) {
      final z = depth(row.toDouble()).clamp(_near, maxDepth);
      final scale = (1 - progress) * wall.zoom + progress * focal * units / z;
      final halfWidth = size.width * .67 / (albumGridExtent * scale) + 2;
      final left = (centerCol - halfWidth).floor();
      final right = (centerCol + halfWidth).ceil();
      for (var col = left; col <= right; col++) {
        final cell = (row, col);
        final box = boundsOf(corners(cell));
        if (!box.isFinite || !box.overlaps(visible)) continue;
        if (progress == 1 && box.height < .15) continue;
        yield (cell, box.intersect(visible));
        if (++count == _maxTiles) return;
      }
    }
  }

  AlbumGridCell? hit(Offset position) {
    if (progress != 1 || !clip.contains(position)) return null;
    final a = (position.dx - size.width / 2) / focal;
    final q = (position.dy - wallTop - horizon) / focal - sideBend * a * a;
    final z = depthAt(q);
    if (q <= 0 || z > _fadeEnd) return null;
    final row =
        rowAnchor + (zAnchor - z - wall.scrollRemainder) / wall.tileWorld;
    final col = (wall.anchor.dx + a * z / units) / albumGridExtent;
    return (row.floor(), col.floor());
  }

  static double smooth(double low, double high, double value) {
    final t = ((value - low) / (high - low)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  double light(double row, double x) {
    final z = depth(row).clamp(_near, maxDepth);
    final fade =
        (1 - smooth(_fadeStart, _fadeEnd, z)) * smooth(0, .035, qAt(z));
    final edge = smooth(.48, 1, (x / size.width * 2 - 1).abs());
    return 1 + progress * (fade * (1 - .19 * edge) - 1);
  }

  double blurRadius(double row, double x) {
    final z = depth(row).clamp(_near, maxDepth);
    final focus = 1 - smooth(1 / 22, 1 / 3.5, 1 / z);
    final side = .35 * smooth(.60, 1, (2 * x / size.width - 1).abs());
    final raw = 2.5 * (1 - (1 - .58 * focus) * (1 - side)) * progress;
    return raw / math.sqrt(1 + raw * raw / 9);
  }
}
