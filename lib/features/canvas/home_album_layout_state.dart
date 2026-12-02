// 文件职责：专辑墙无限画布的布局、视口与交互状态。

import 'package:material_ui/material_ui.dart';

import 'album_grid_snapshot.dart';
import 'canvas_resource_grid.dart';

/// 封装或定义首页专辑布局状态相关类型与行为，负责专辑墙无限画布的布局、视口与交互状态。
class HomeAlbumLayoutState {
  AlbumGridSnapshot? snapshot;
  List<Map<String, dynamic>>? flowAlbums;
  final gridAlbums = <(int, int), Map<String, dynamic>>{};
  final collapseReplacements = <int, Map<String, dynamic>>{};
  final _motionAlbums = <(int, int), Map<String, dynamic>>{};
  int _gridGeneration = 0;
  int get gridGeneration => _gridGeneration;
  double flowPosition = 0;
  double flowTilt = 0;
  int gridOffset = 0;
  (int, int)? selectedAlbum;
  bool colorOrganized = false;
  List<Map<String, dynamic>>? _gridSource;
  CanvasResourceGrid? _resourceGrid;

  /// 执行当前模块中的专辑at操作，用于专辑墙无限画布的布局、视口与交互状态。
  Map<String, dynamic> albumAt(
    int row,
    int column,
    List<Map<String, dynamic>> albums,
  ) => _motionAlbums[(row, column)] ?? baseAlbumAt(row, column, albums);

  Map<String, dynamic> baseAlbumAt(
    int row,
    int column,
    List<Map<String, dynamic>> albums,
  ) {
    final grid = _gridFor(albums);
    return gridAlbums[(row, column)] ??
        grid.at(row, column, colorOrganized: colorOrganized);
  }

  CanvasResourceGrid _gridFor(List<Map<String, dynamic>> albums) {
    if (!identical(albums, _gridSource)) {
      final grid = CanvasResourceGrid(albums);
      if (gridAlbums.isNotEmpty) {
        final focus = gridAlbums.entries.single;
        final (row, column) = focus.key;
        if (!grid.anchor(
          row,
          column,
          focus.value,
          colorOrganized: colorOrganized,
        )) {
          gridAlbums.clear();
        }
      }
      _resourceGrid = grid;
      _gridSource = albums;
    }
    return _resourceGrid!;
  }

  void setMotionAlbum(
    (int, int) cell,
    Map<String, dynamic> album,
    List<Map<String, dynamic>> albums,
  ) {
    if (identical(album, baseAlbumAt(cell.$1, cell.$2, albums))) {
      _motionAlbums.remove(cell);
    } else {
      _motionAlbums[cell] = album;
    }
  }

  void resetGrid() {
    gridAlbums.clear();
    collapseReplacements.clear();
    _gridSource = null;
    _resourceGrid = null;
    clearMotionAlbums();
    _gridGeneration++;
  }

  void clearMotionAlbums() => _motionAlbums.clear();

  AlbumGridCell locateAlbum(
    Map<String, dynamic> album,
    List<Map<String, dynamic>> albums,
    Offset sceneCenter,
  ) {
    final center = (
      (sceneCenter.dy / albumGridExtent).floor(),
      (sceneCenter.dx / albumGridExtent).floor(),
    );
    var nearest = center;
    var nearestDistance = double.infinity;
    for (var radius = 1; radius <= 128; radius *= 2) {
      for (var row = center.$1 - radius; row <= center.$1 + radius; row++) {
        for (
          var column = center.$2 - radius;
          column <= center.$2 + radius;
          column++
        ) {
          final cell = (row, column);
          final distance =
              (albumGridRect(cell).center - sceneCenter).distanceSquared;
          if (distance < nearestDistance &&
              identical(albumAt(row, column, albums), album)) {
            nearest = cell;
            nearestDistance = distance;
          }
        }
      }
      // Any unsearched cell is at least this far from the viewport center.
      final reach = radius * albumGridExtent;
      if (nearestDistance <= reach * reach) return nearest;
    }
    if (nearestDistance.isFinite) return nearest;

    // A rare album can fall outside the search area in a large library.
    resetGrid();
    if (_gridFor(albums)
        .anchor(center.$1, center.$2, album, colorOrganized: colorOrganized)) {
      gridAlbums[center] = album;
    }
    return center;
  }

  /// 移除、清理或重置相关状态与资源，用于专辑墙无限画布的布局、视口与交互状态。
  void clear() {
    flowAlbums = null;
    resetGrid();
    snapshot = null;
    selectedAlbum = null;
    flowPosition = 0;
    flowTilt = 0;
    gridOffset = 0;
  }

  /// 准备并调度后续任务，用于专辑墙无限画布的布局、视口与交互状态。
  void prepareExpansion(
    List<Map<String, dynamic>>? albums,
    Size? size,
    Matrix4 transform, {
    List<Map<String, dynamic>>? canvasAlbums,
    double overscan = 0,
  }) {
    if (albums == null || albums.isEmpty || size == null) return;
    final next = AlbumGridSnapshot.capture(size, transform, overscan: overscan);
    if (next.cells.isEmpty) return;
    snapshot = next;
    collapseReplacements.clear();
    final visible = [
      for (final cell in next.cells)
        albumAt(cell.row, cell.column, canvasAlbums ?? albums),
    ];
    final visibleAlbums = visible.toSet();
    flowAlbums = [
      ...visible,
      ...albums.where((album) => !visibleAlbums.contains(album)),
    ];
    flowPosition = next.focus.toDouble();
    flowTilt = 0;
    gridOffset = 0;
  }

  /// 准备并调度后续任务，用于专辑墙无限画布的布局、视口与交互状态。
  void prepareCollapse(
    List<Map<String, dynamic>>? catalog,
    Size viewport,
    Matrix4 transform, {
    required String? playingAsset,
    required String? playingTitle,
    List<Map<String, dynamic>>? canvasAlbums,
    double overscan = 0,
  }) {
    final albums = flowAlbums ?? catalog;
    if (albums == null || albums.isEmpty) return;
    snapshot ??= AlbumGridSnapshot.capture(
      viewport,
      transform,
      overscan: overscan,
    );
    final captured = snapshot!;
    gridOffset = flowPosition.round() - captured.focus;
    resetGrid();
    selectedAlbum = null;
    if (captured.cells.isEmpty) return;

    final canvas = canvasAlbums ?? catalog ?? albums;
    if (canvas.isEmpty) return;
    final focus = captured.cells[captured.focus];
    final focusedResource = albums[flowPosition.round() % albums.length];
    final grid = _gridFor(canvas);
    if (grid.anchor(
      focus.row,
      focus.column,
      focusedResource,
      colorOrganized: colorOrganized,
    )) {
      // Preserve the exact item when multiple items have the focused artwork.
      gridAlbums[(focus.row, focus.column)] = focusedResource;
    }

    var playingDistance = double.infinity;
    for (var i = 0; i < captured.cells.length; i++) {
      final cell = captured.cells[i];
      final album = baseAlbumAt(cell.row, cell.column, canvas);
      if (!identical(album, albums[(i + gridOffset) % albums.length])) {
        collapseReplacements[i] = album;
      }
      if (album['asset'] == playingAsset && album['title'] == playingTitle) {
        final distance = (cell.rect.center - focus.rect.center).distanceSquared;
        if (distance < playingDistance) {
          playingDistance = distance;
          selectedAlbum = (cell.row, cell.column);
        }
      }
    }
  }
}
