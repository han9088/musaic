// 文件职责：在同一套格位坐标上计算平面、曲面投影和可见性。
import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show Matrix4;

import '../../../ui/transitions/projected_quad.dart';
import '../album_grid_snapshot.dart';
import 'curved_wall_controller.dart';

class CurvedWallProjection {
  CurvedWallProjection(this.wall, this.size)
    : progress = wall.progress,
      wallTop = size.height * wallTopFraction,
      focal = size.height * .5 * .92,
      horizon = size.height * .5 * .045,
      units = wall.tileWorld / albumGridExtent,
      rowAnchor = wall.anchor.dy / albumGridExtent - wall.scrollRows,
      zAnchor = depthAt((.5 - .045) / .92),
      _liftDepth = math.min(10.5, _frontDepth + 8 * wall.tileWorld),
      flat = wall.flatProjection();

  static const wallTopFraction = .5;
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
  late final double _flatDepth = focal * units / wall.zoom;
  final _rows = <double, CurvedWallRow>{};
  late final double _bendSlope =
      .18 * math.pow(4 * progress * (1 - progress), 2);
  late final double _bendRadius = size.shortestSide * .42;
  late final Rect _flatLiftBounds = MatrixUtils.inverseTransformRect(
    flat,
    clip.inflate(albumGridExtent * wall.zoom * (albumGridLiftScale - 1)),
  );
  late final double distantLiftOpacity = 1 - smooth(.55, .92, progress);

  Rect get clip => Offset.zero & size;
  double depth(double row) =>
      zAnchor - (row - rowAnchor) * wall.tileWorld - wall.scrollRemainder;

  static double qAt(double z) => h / z - bend / (z + b);

  // 在相机空间混合两个端点，然后做一次透视除法。相邻行随同一张面倾斜。
  double _cameraDepth(double z) => (1 - progress) * _flatDepth + progress * z;

  double _perspectiveWeight(double z) => progress * z / _cameraDepth(z);

  static double depthAt(double q) {
    final safe = math.max(.0001, q);
    final term = safe * b - h + bend;
    return math.min(
      maxDepth,
      2 * h * b / (math.sqrt(term * term + 4 * safe * h * b) + term),
    );
  }

  CurvedWallRow rowAt(double row) => _rows[row] ??= _projectRow(row);

  CurvedWallRow _projectRow(double row) {
    final z = depth(row);
    final safe = z.clamp(_near, maxDepth);
    final q = qAt(safe);
    // 近端超出视口后沿切线延伸，避免透视奇点。
    final tangent = z < _near
        ? (_near - z) *
              (h / (_near * _near) - bend / ((_near + b) * (_near + b)))
        : 0.0;
    final fade = (1 - smooth(_fadeStart, _fadeEnd, safe)) * smooth(0, .035, q);
    return CurvedWallRow._(
      this,
      row * albumGridExtent,
      focal * units / safe,
      wallTop + horizon + focal * (q + tangent),
      _perspectiveWeight(safe),
      fade,
    );
  }

  Offset point(double row, double column) => rowAt(row).point(column);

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
          final upper = rowAt(row.toDouble());
          final lower = rowAt(row + 1.0);
          final curved = [
            upper.floorPoint(column.toDouble()),
            upper.floorPoint(column + 1.0),
            lower.floorPoint(column + 1.0),
            lower.floorPoint(column.toDouble()),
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
    return projectRectToQuad(const Size.square(albumGridExtent), (
      face[0],
      face[1],
      face[2],
      face[3],
    ));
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
    for (final (row, left, right) in _candidateRows(_fadeEnd)) {
      final top = rowAt(row.toDouble());
      final bottom = rowAt(row + 1.0);
      var topLeft = top.point(left.toDouble());
      var bottomLeft = bottom.point(left.toDouble());
      for (var col = left; col <= right; col++) {
        final topRight = top.point(col + 1.0);
        final bottomRight = bottom.point(col + 1.0);
        final box = Rect.fromPoints(
          topLeft,
          bottomLeft,
        ).expandToInclude(Rect.fromPoints(topRight, bottomRight));
        topLeft = topRight;
        bottomLeft = bottomRight;
        if (!box.isFinite || !box.overlaps(visible)) continue;
        if (progress == 1 && box.height < .15) continue;
        yield ((row, col), box.intersect(visible));
        if (++count == _maxTiles) return;
      }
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
    for (final (row, left, right) in _candidateRows(_liftDepth)) {
      for (var col = left; col <= right; col++) {
        final cell = (row, col);
        if (!matches(cell)) continue;
        final opacity = selectionOpacity(cell);
        if (opacity == 0) continue;
        final transform = selectedCoverTransform(cell, lift);
        if (transform != null) yield (cell, transform, opacity);
      }
    }
  }

  Iterable<(int, int, int)> _candidateRows(double farDepth) sync* {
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
      final scale = focal * units / _cameraDepth(z);
      final halfWidth = size.width * .67 / (albumGridExtent * scale) + 2;
      final left = (centerCol - halfWidth).floor();
      final right = (centerCol + halfWidth).ceil();
      yield (row, left, right);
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
}

/// One horizontal scanline of the cover mesh. Depth and lighting are shared
/// by every vertex on it, including the vertices used for visibility checks.
class CurvedWallRow {
  CurvedWallRow._(
    this._surface,
    this._sceneY,
    this._scale,
    this._floorY,
    this._weight,
    this._fade,
  );

  final CurvedWallProjection _surface;
  final double _sceneY;
  final double _scale;
  final double _floorY;
  final double _weight;
  final double _fade;

  Offset floorPoint(double column) {
    final dx = (column * albumGridExtent - _surface.wall.anchor.dx) * _scale;
    return Offset(
      _surface.size.width * .5 + dx,
      _floorY + CurvedWallProjection.sideBend / _surface.focal * dx * dx,
    );
  }

  Offset point(double column) {
    if (_surface.progress == 1) return floorPoint(column);
    final plane = MatrixUtils.transformPoint(
      _surface.flat,
      Offset(column * albumGridExtent, _sceneY),
    );
    if (_surface.progress == 0) return plane;

    final floor = floorPoint(column);
    final x = plane.dx + (floor.dx - plane.dx) * _weight;
    final y = plane.dy + (floor.dy - plane.dy) * _weight;
    final fromBottom = _surface.size.height - y;
    if (fromBottom <= 0) return Offset(x, y);

    // 以视口底边为弧顶切线。向远处逐渐凹入，底边的位移和斜率均为零。
    final sag =
        _surface._bendSlope *
        fromBottom *
        fromBottom /
        (fromBottom + _surface._bendRadius);
    return Offset(x, y + sag);
  }

  int colorAt(double x) {
    final edge = CurvedWallProjection.smooth(
      .48,
      1,
      (x / _surface.size.width * 2 - 1).abs(),
    );
    final light = 1 + _weight * (_fade * (1 - .19 * edge) - 1);
    final value = (255 * light).round().clamp(0, 255);
    return 0xff000000 | (value * 0x010101);
  }
}
