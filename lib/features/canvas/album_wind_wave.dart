// 文件职责：让可见画布逐排掀起封面，并在波峰更新专辑格位。
import 'dart:math' as math;

import '../artwork/presentation/album_color_family.dart';
import 'album_grid_snapshot.dart';
import 'album_tile_motion_artwork.dart';

typedef _Album = Map<String, dynamic>;

class AlbumWindWave {
  AlbumWindWave._(this._tiles, this._covers);

  static const _travel = 1.12;
  static const _stepsPerSecond = 120;
  static const _crossfade = .09;

  final Map<AlbumGridCell, _WaveTile> _tiles;
  final Set<AlbumTileMotionCover> _covers;
  int _lastFrameUs = 0;
  int _elapsedUs = 0;
  int _step = 0;

  double get _age => _step / _stepsPerSecond;

  static AlbumWindWave? prepare({
    required List<AlbumGridCell> visible,
    required Iterable<Map<String, dynamic>> candidates,
    required Map<String, dynamic> Function(AlbumGridCell) albumAt,
    required Object Function(Map<String, dynamic>) albumKey,
    required AlbumColorFamily? Function(Map<String, dynamic>) familyOf,
    required AlbumTileMotionCover? Function(Map<String, dynamic>) borrowCover,
    required bool Function(AlbumGridCell) isProtected,
    required math.Random random,
  }) {
    if (visible.isEmpty) return null;
    var (firstRow, firstColumn) = visible.first;
    var (lastRow, lastColumn) = visible.first;
    for (final (row, column) in visible) {
      firstRow = math.min(firstRow, row);
      lastRow = math.max(lastRow, row);
      firstColumn = math.min(firstColumn, column);
      lastColumn = math.max(lastColumn, column);
    }
    final rows = lastRow - firstRow + 1;
    final columns = lastColumn - firstColumn + 1;
    final visibleAssets = {for (final cell in visible) albumAt(cell)['asset']};
    final unique = <Object, _Album>{};
    for (final album in candidates) {
      unique.putIfAbsent(albumKey(album), () => album);
    }
    final pool = [
      for (final album in unique.values)
        (
          album: album,
          family: familyOf(album),
          asset: album['asset'],
          key: albumKey(album),
        ),
    ]..shuffle(random);
    final planned = <AlbumGridCell, _Album>{};
    final uses = <Object, int>{};
    final borrowed = <_Album, AlbumTileMotionCover?>{};
    AlbumTileMotionCover? coverOf(_Album album) => borrowed.containsKey(album)
        ? borrowed[album]
        : borrowed[album] = borrowCover(album);

    final tiles = <AlbumGridCell, _WaveTile>{};
    var retained = <AlbumTileMotionCover>{};
    try {
      for (final cell in visible) {
        if (isProtected(cell)) continue;
        final front = albumAt(cell);
        final before = coverOf(front);
        if (before == null) continue;
        final frontKey = albumKey(front);
        final frontFamily = familyOf(front);
        final neighborAssets = {
          for (final neighbor in adjacentAlbumGridCells(cell))
            (planned[neighbor] ?? albumAt(neighbor))['asset'],
        };
        var bestCost = double.infinity;
        _Album? replacement;
        AlbumTileMotionCover? after;
        for (final next in pool) {
          if (next.key == frontKey || next.asset == front['asset']) continue;
          final cost =
              _colorDistance(frontFamily, next.family) +
              (visibleAssets.contains(next.asset) ? 2 : 0) +
              (neighborAssets.contains(next.asset) ? 16 : 0) +
              (uses[next.key] ?? 0) * 4;
          if (cost >= bestCost) continue;
          final cover = coverOf(next.album);
          if (cover == null) continue;
          bestCost = cost;
          replacement = next.album;
          after = cover;
        }
        if (replacement != null) {
          planned[cell] = replacement;
          uses.update(
            albumKey(replacement),
            (count) => count + 1,
            ifAbsent: () => 1,
          );
        }
        final row = cell.$1 - firstRow;
        final column = cell.$2 - firstColumn;
        final x = (column + .5) / columns;
        final y = (row + .5) / rows;
        final side = 2 * x - 1;
        final delay = row / math.max(1, rows - 1) * _travel + .07 * side * side;
        final seed = math.sin((row * columns + column + 1) * 91.73) * 42183.37;
        final strength = 1.24 + .12 * (seed - seed.floor());
        tiles[cell] = _WaveTile(
          before: before,
          after: after,
          replacement: replacement,
          delay: delay,
          strength: strength,
          lightAngle: -.18 + .4 * math.sin(4 * x - 2 * y),
        );
      }
      if (tiles.isEmpty) return null;
      retained = {
        for (final tile in tiles.values) ...[
          tile.before,
          if (tile.after != null) tile.after!,
        ],
      };
      return AlbumWindWave._(tiles, retained);
    } finally {
      for (final cover in borrowed.values) {
        if (cover != null && !retained.contains(cover)) cover.release();
      }
    }
  }

  static double _colorDistance(AlbumColorFamily? a, AlbumColorFamily? b) {
    if (a == null || b == null) return 4;
    if (a == b) return 0;
    if (a.isNeutral || b.isNeutral) return 5;
    final difference = (a.hue - b.hue).abs();
    return math.min(difference, 360 - difference) / 24;
  }

  bool advance(
    Duration age, {
    required bool Function(AlbumGridCell, Map<String, dynamic>) replace,
  }) {
    // 与风动板共用固定步长；掉帧后也只追赶 50ms，避免跳过波头。
    final now = age.inMicroseconds;
    _elapsedUs += (now - _lastFrameUs).clamp(0, 50000);
    _lastFrameUs = now;
    final endStep =
        _elapsedUs * _stepsPerSecond ~/ Duration.microsecondsPerSecond;
    final time = endStep / _stepsPerSecond;
    var active = false;
    for (final entry in _tiles.entries) {
      final tile = entry.value;
      if (tile.settled) continue;
      final hadCrest = tile.crestTime != null;
      for (var i = _step + 1; i <= endStep; i++) {
        tile.step(i / _stepsPerSecond);
      }
      if (!hadCrest && tile.crestTime != null && tile.replacement != null) {
        tile.didReplace = replace(entry.key, tile.replacement!);
      }
      active = active || tile.hasVisibleMotionAt(time);
    }
    _step = endStep;
    return active;
  }

  bool hides(AlbumGridCell cell) => _tiles[cell]?.moving == true;

  bool skip(AlbumGridCell cell) => _tiles.remove(cell) != null;

  void paint(
    void Function(
      AlbumGridCell,
      AlbumTileMotionCover,
      double,
      AlbumTileMotionCover?,
      double,
      double,
    )
    draw,
  ) {
    for (final entry in _tiles.entries) {
      final tile = entry.value;
      if (!tile.moving) continue;
      final mix = tile.didReplace
          ? ((_age - tile.crestTime!) / _crossfade).clamp(0.0, 1.0)
          : 0.0;
      final face = mix == 1 ? tile.after! : tile.before;
      final overlay = mix > 0 && mix < 1 ? tile.after : null;
      draw(entry.key, face, tile.angle, overlay, mix, tile.lightChange);
    }
  }

  void release() {
    for (final cover in _covers) {
      cover.release();
    }
  }
}

class _WaveTile {
  _WaveTile({
    required this.before,
    required this.after,
    required this.replacement,
    required this.delay,
    required this.strength,
    required this.lightAngle,
  }) : restGlint = _glint(-lightAngle);

  final AlbumTileMotionCover before;
  final AlbumTileMotionCover? after;
  final _Album? replacement;
  final double delay;
  final double strength;
  final double lightAngle;
  final double restGlint;
  double angle = 0;
  double velocity = 0;
  double? crestTime;
  bool settled = false;
  bool didReplace = false;

  static const _pulse = .42;
  static const _stepSeconds = 1 / AlbumWindWave._stepsPerSecond;
  static const _maxAngle = 1.43;
  static const _flatAngle = .001;
  static const _visibleRecoil = .006; // 约 0.34°。

  bool get moving => angle.abs() >= _flatAngle;

  double get _recoilSquared => angle * angle + velocity * velocity / 116;

  // 波头经过所有格位、最后一排回摆也已肉眼难辨时即可放大。
  bool hasVisibleMotionAt(double time) =>
      time < delay + _pulse ||
      _recoilSquared >= _visibleRecoil * _visibleRecoil;

  // 仅把相对静止时的明暗变化叠在封面上，保留封面本色。
  double get lightChange =>
      (24 * (math.cos(angle) - 1) +
          29 * (_glint(angle - lightAngle) - restGlint)) /
      255;

  static double _glint(double angle) =>
      math.pow(math.max(0.0, math.cos(angle)), 24).toDouble();

  void step(double time) {
    final local = time - delay;
    if (local <= 0 || settled) return;
    final pulse = local < _pulse ? math.sin(math.pi * (local / _pulse)) : 0.0;
    final target = strength * pulse * pulse;
    final previousVelocity = velocity;
    velocity += (116 * (target - angle) - 7.8 * velocity) * _stepSeconds;
    final next = angle + velocity * _stepSeconds;
    angle = next.clamp(-_maxAngle, _maxAngle);
    if (angle != next) velocity = 0;
    if (crestTime == null && previousVelocity > 0 && velocity <= 0) {
      crestTime = time;
    }
    // 经过零点时还可能再次翻起，角度和速度都衰减后才结束。
    if (local >= _pulse && _recoilSquared < _flatAngle * _flatAngle * .9) {
      angle = velocity = 0;
      settled = true;
    }
  }
}
