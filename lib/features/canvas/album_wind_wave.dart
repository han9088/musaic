// 文件职责：让可见画布逐排掀起封面，并在波峰更新专辑格位。
import 'dart:math' as math;

import '../artwork/presentation/album_color_family.dart';
import 'album_grid_snapshot.dart';
import 'album_tile_motion_artwork.dart';

typedef _Album = Map<String, dynamic>;

class AlbumWindWave {
  AlbumWindWave._(this._tiles, this._covers, this._end);

  static const _travel = 1.12;
  static const _edgeLagRows = 2.0;
  static const _pulse = .42;
  static const _settle = 1.2;
  static const _samplesPerSecond = 120;
  static const _crossfade = .09;
  static final _response = _sampleResponse();

  final Map<AlbumGridCell, _WaveTile> _tiles;
  final Set<AlbumTileMotionCover> _covers;
  final double _end;
  double _age = 0;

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
    final firstRow = visible.first.$1;
    final rowSpan = math.max(1, visible.last.$1 - firstRow);
    final rowDelay = _travel / rowSpan;
    // 用行距衡量弧度；手机封面行数少，直接沿用网页的 70ms 会看成一条直线。
    final edgeDelay = (rowDelay * _edgeLagRows).clamp(.07, .38);
    var firstColumn = visible.first.$2;
    var lastColumn = firstColumn;
    for (final (_, column) in visible) {
      firstColumn = math.min(firstColumn, column);
      lastColumn = math.max(lastColumn, column);
    }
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
    var lastDelay = 0.0;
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
        final side = columns == 1 ? 0.0 : 2 * column / (columns - 1) - 1;
        final delay = row * rowDelay + edgeDelay * side * side;
        final seed = math.sin((row * columns + column + 1) * 91.73) * 42183.37;
        final strength = 1.24 + .12 * (seed - seed.floor());
        tiles[cell] = _WaveTile(
          before: before,
          after: after,
          replacement: replacement,
          delay: delay,
          strength: strength,
        );
        lastDelay = math.max(lastDelay, delay);
      }
      if (tiles.isEmpty) return null;
      retained = {
        for (final tile in tiles.values) ...[
          tile.before,
          if (tile.after != null) tile.after!,
        ],
      };
      return AlbumWindWave._(tiles, retained, lastDelay + _settle);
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

  // 把 HTML 风动板的一次推力和弹簧回摆预采样，避免逐格逐帧积分。
  static ({List<double> angles, double crest}) _sampleResponse() {
    const step = 1 / _samplesPerSecond;
    final count = (_settle * _samplesPerSecond).round();
    final angles = List<double>.filled(count + 1, 0);
    var angle = 0.0;
    var velocity = 0.0;
    var crestIndex = 0;
    for (var i = 1; i <= count; i++) {
      final time = i * step;
      final force = time < _pulse ? math.sin(math.pi * time / _pulse) : 0.0;
      velocity += (116 * (force * force - angle) - 7.8 * velocity) * step;
      angle += velocity * step;
      final tail = ((time - 1) / (_settle - 1)).clamp(0.0, 1.0);
      angles[i] = angle * (1 - tail * tail * (3 - 2 * tail));
      if (angles[i] > angles[crestIndex]) crestIndex = i;
    }
    return (angles: angles, crest: crestIndex * step);
  }

  bool advance(
    Duration age, {
    required bool Function(AlbumGridCell, Map<String, dynamic>) replace,
  }) {
    _age = age.inMicroseconds / Duration.microsecondsPerSecond;
    for (final entry in _tiles.entries) {
      final tile = entry.value;
      final time = _age - tile.delay;
      tile.angle = _angleAt(time) * tile.strength;
      if (tile.passedCrest || time < _response.crest) continue;
      tile.passedCrest = true;
      if (tile.replacement case final album?) {
        tile.didReplace = replace(entry.key, album);
      }
    }
    return _age < _end;
  }

  static double _angleAt(double time) {
    if (time <= 0 || time >= _settle) return 0;
    final sample = time * _samplesPerSecond;
    final angles = _response.angles;
    final index = math.min(sample.floor(), angles.length - 2);
    final from = angles[index];
    return from + (angles[index + 1] - from) * (sample - index);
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
    )
    draw,
  ) {
    for (final entry in _tiles.entries) {
      final tile = entry.value;
      if (!tile.moving) continue;
      final mix = tile.didReplace
          ? ((_age - tile.delay - _response.crest) / _crossfade).clamp(0.0, 1.0)
          : 0.0;
      final face = mix == 1 ? tile.after! : tile.before;
      final overlay = mix > 0 && mix < 1 ? tile.after : null;
      draw(entry.key, face, tile.angle, overlay, mix);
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
  });

  final AlbumTileMotionCover before;
  final AlbumTileMotionCover? after;
  final _Album? replacement;
  final double delay;
  final double strength;
  double angle = 0;
  bool passedCrest = false;
  bool didReplace = false;

  bool get moving => angle.abs() > .003;
}
