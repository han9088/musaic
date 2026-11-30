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
      _liftDepth = math.min(10.5, _frontDepth + 8 * wall.tileWorld),
      _inwardBend = .6 * wall.progress * wall.progress * (1 - wall.progress),
      _upperCompression = _compressionAt(wall.progress) / size.height,
      flat = wall.flatProjection();

  static const bend = .85;
  static const h = 2.65;
  static const b = 5.0;
  static const sideBend = .065 * bend;
  static const maxDepth = 65.0;
  static const _near = 1.25;
  static const _fadeStart = 22.0;
  static const _fadeEnd = 43.0;
  static const _maxTiles = 3000;
  static final _frontDepth = depthAt((1 - .045) / .92);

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
  final double _liftDepth;
  final double _inwardBend;
  final double _upperCompression;
  late final Rect _flatLiftBounds = MatrixUtils.inverseTransformRect(
    flat,
    clip.inflate(albumGridExtent * wall.zoom * (albumGridLiftScale - 1)),
  );
  late final double distantLiftOpacity = 1 - smooth(.55, .92, progress);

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

  Offset _curvedPoint(double row, double column) {
    final x = column * albumGridExtent;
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
    return Offset(
      size.width / 2 + focal * a,
      wallTop + horizon + focal * (q + sideBend * a * a),
    );
  }

  Offset point(double row, double column) {
    if (progress == 1) return _curvedPoint(row, column);
    final plane = MatrixUtils.transformPoint(
      flat,
      Offset(column * albumGridExtent, row * albumGridExtent),
    );
    if (progress == 0) return plane;

    final base = Offset.lerp(plane, _curvedPoint(row, column), progress)!;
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

  Matrix4? selectedCoverTransform(AlbumGridCell cell, double lift) {
    final face = corners(cell);
    if (lift > 0) {
      final morph = smooth(0, 1, progress);
      if (morph < 1) {
        final rect = albumGridRect(cell);
        final outset = albumGridExtent * (albumGridLiftScale - 1) * lift / 2;
        final (base, raised) = (rect, rect.inflate(outset));
        final baseCorners = [
          base.topLeft,
          base.topRight,
          base.bottomRight,
          base.bottomLeft,
        ];
        final raisedCorners = [
          raised.topLeft,
          raised.topRight,
          raised.bottomRight,
          raised.bottomLeft,
        ];
        // Project the same center scale as the flat cover, including sensor tilt.
        for (var i = 0; i < face.length; i++) {
          final delta =
              MatrixUtils.transformPoint(flat, raisedCorners[i]) -
              MatrixUtils.transformPoint(flat, baseCorners[i]);
          face[i] += delta * (1 - morph);
        }
      }
      if (morph > 0) {
        final uprightLift = lift * _liftProximity(cell);
        if (uprightLift > 0 && progress == 1) {
          _raiseTopEdge(cell, face, uprightLift);
        } else if (uprightLift > 0) {
          final (row, column) = cell;
          final curved = [
            _curvedPoint(row.toDouble(), column.toDouble()),
            _curvedPoint(row.toDouble(), column + 1.0),
            _curvedPoint(row + 1.0, column + 1.0),
            _curvedPoint(row + 1.0, column.toDouble()),
          ];
          final top = (curved[0], curved[1]);
          _raiseTopEdge(cell, curved, uprightLift);
          face[0] += (curved[0] - top.$1) * morph;
          face[1] += (curved[1] - top.$2) * morph;
        }
      }
    }

    final bounds = boundsOf(face);
    // 整张封面离开视口后才停止绘制。
    if (!bounds.isFinite || bounds.isEmpty || !bounds.overlaps(clip)) {
      return null;
    }
    return _coverMatrix(face);
  }

  void _raiseTopEdge(AlbumGridCell cell, List<Offset> face, double lift) {
    final topDepth = depth(cell.$1.toDouble()).clamp(_near, maxDepth);
    final hingeDepth = depth(cell.$1 + 1.0).clamp(_near, maxDepth);
    final center = Offset(size.width / 2, wallTop + horizon);
    final centerX = (Offset.lerp(face[2], face[3], .5)!.dx - center.dx) / focal;
    // 用底边中点处的曲面法线决定立起的方向。底边两端沿用画布的投影。
    final slopeX = 2 * sideBend * centerX;
    final bendDepth = hingeDepth + b;
    final slopeZ =
        -bend * b / (bendDepth * bendDepth) - sideBend * centerX * centerX;
    final angle = lift * math.pi / 2;
    final alongWall = math.cos(angle);
    final rise =
        wall.tileWorld *
        math.sin(angle) /
        math.sqrt(1 + slopeX * slopeX + slopeZ * slopeZ);
    final liftedDepth = math.max(
      _near,
      hingeDepth + (topDepth - hingeDepth) * alongWall + rise * slopeZ,
    );

    for (var i = 0; i < 2; i++) {
      final top = face[i] - center;
      final base = face[3 - i] - center;
      // 在相机空间抬起上沿，再透视投影。抬起前四角与原磁贴重合。
      face[i] =
          center +
          Offset(
                base.dx * hingeDepth + focal * rise * slopeX,
                base.dy * hingeDepth +
                    (top.dy * topDepth - base.dy * hingeDepth) * alongWall -
                    focal * rise,
              ) /
              liftedDepth;
    }
  }

  // 将方形 Widget 映射到封面四角，让封面、按钮和命中测试共用透视。
  static Matrix4? _coverMatrix(List<Offset> face) {
    final [tl, tr, br, bl] = face;
    final right = tr - br;
    final bottom = bl - br;
    final delta = tl - tr + br - bl;
    final det = right.dx * bottom.dy - bottom.dx * right.dy;
    if (det.abs() < 1e-8) return null;
    final gx = (delta.dx * bottom.dy - bottom.dx * delta.dy) / det;
    final gy = (right.dx * delta.dy - delta.dx * right.dy) / det;
    final x = (tr * (1 + gx) - tl) / albumGridExtent;
    final y = (bl * (1 + gy) - tl) / albumGridExtent;
    return Matrix4.identity()
      ..setEntry(0, 0, x.dx)
      ..setEntry(0, 1, y.dx)
      ..setEntry(0, 3, tl.dx)
      ..setEntry(1, 0, x.dy)
      ..setEntry(1, 1, y.dy)
      ..setEntry(1, 3, tl.dy)
      ..setEntry(3, 0, gx / albumGridExtent)
      ..setEntry(3, 1, gy / albumGridExtent);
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
    final visible = clip;
    var count = 0;
    for (final cell in _candidateTiles(_fadeEnd)) {
      final box = boundsOf(corners(cell));
      if (!box.isFinite || !box.overlaps(visible)) continue;
      if (progress == 1 && box.height < .15) continue;
      yield (cell, box.intersect(visible));
      if (++count == _maxTiles) return;
    }
  }

  bool canLift(AlbumGridCell cell) => depth(cell.$1 + .5) < _liftDepth;

  double _liftProximity(AlbumGridCell cell) =>
      1 - smooth(_liftDepth - wall.tileWorld, _liftDepth, depth(cell.$1 + .5));

  double selectionOpacity(AlbumGridCell cell) {
    if (canLift(cell)) return 1;
    if (distantLiftOpacity == 0) return 0;
    return _flatLiftBounds.overlaps(albumGridRect(cell))
        ? distantLiftOpacity
        : 0;
  }

  Iterable<(AlbumGridCell, Matrix4, double)> raisedCovers(
    bool Function(AlbumGridCell) matches,
    double lift,
  ) sync* {
    // 过渡时也保留远处浮起的封面，让它们逐步回到地板。
    for (final cell in _candidateTiles(_liftDepth)) {
      if (!matches(cell)) continue;
      final opacity = selectionOpacity(cell);
      if (opacity == 0) continue;
      final transform = selectedCoverTransform(cell, lift);
      if (transform != null) yield (cell, transform, opacity);
    }
  }

  Iterable<AlbumGridCell> _candidateTiles(double farDepth) sync* {
    final centerCol = wall.anchor.dx / albumGridExtent;
    final flatY = size.height * .7 / (wall.zoom * albumGridExtent);
    final nearRow = rowAnchor + (zAnchor - _near) / wall.tileWorld + 2;
    final farRow = rowAnchor + (zAnchor - farDepth) / wall.tileWorld - 1;
    final first = (progress == 1 ? farRow : math.min(farRow, rowAnchor - flatY))
        .floor();
    final last =
        (progress == 1 ? nearRow : math.max(nearRow, rowAnchor + flatY)).ceil();
    // 逐行按当前投影的横向密度裁剪，先保留近处大封面。
    for (var row = last; row >= first; row--) {
      final z = depth(row.toDouble()).clamp(_near, maxDepth);
      final scale = (1 - progress) * wall.zoom + progress * focal * units / z;
      final halfWidth = size.width * .67 / (albumGridExtent * scale) + 2;
      final left = (centerCol - halfWidth).floor();
      final right = (centerCol + halfWidth).ceil();
      for (var col = left; col <= right; col++) {
        yield (row, col);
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
}
