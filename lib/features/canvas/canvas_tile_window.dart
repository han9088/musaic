import 'package:flutter/widgets.dart';

import 'album_grid_snapshot.dart';

typedef CanvasTileBounds = ({int left, int right, int top, int bottom});
typedef _Album = Map<String, dynamic>;

/// A mounted copy may move to another cell showing the exact same album.
/// Pointer targets and animating covers keep their original cell.
class CanvasTileSlot {
  CanvasTileSlot(this.album);

  final key = UniqueKey();
  final _pointers = <int>{};
  Map<String, dynamic> album;
  late Positioned tile;
  Widget? artwork;
  bool get pressed => _pointers.isNotEmpty;
  void down(PointerDownEvent event) => _pointers.add(event.pointer);
  void up(PointerEvent event) => _pointers.remove(event.pointer);
}

class CanvasTileWindow {
  var _cells = <AlbumGridCell, CanvasTileSlot>{};
  var _spares = <_Album, CanvasTileSlot>{};
  var _order = <CanvasTileSlot>[];

  List<Widget> update({
    required CanvasTileBounds bounds,
    required Set<AlbumGridCell> changed,
    required bool refresh,
    required bool recycle,
    required Map<String, dynamic> Function(int, int) albumAt,
    required Positioned Function(CanvasTileSlot, int, int) build,
  }) {
    final (:left, :right, :top, :bottom) = bounds;
    final available = <_Album, List<CanvasTileSlot>>{};
    if (recycle && !refresh) {
      for (final slot in _spares.values) {
        (available[slot.album] ??= []).add(slot);
      }
      for (final entry in _cells.entries) {
        final (r, c) = entry.key;
        if (r >= top && r <= bottom && c >= left && c <= right) continue;
        final slot = entry.value;
        if (!slot.pressed) (available[slot.album] ??= []).add(slot);
      }
    }
    final next = <AlbumGridCell, CanvasTileSlot>{};
    final visibleAlbums = <_Album>{};
    for (var row = top; row <= bottom; row++) {
      for (var col = left; col <= right; col++) {
        final cell = (row, col);
        var slot = _cells[cell];
        if (slot == null || refresh || changed.contains(cell)) {
          final album = albumAt(row, col);
          if (slot == null) {
            final copies = available[album];
            slot = copies != null && copies.isNotEmpty
                ? copies.removeLast()
                : CanvasTileSlot(album);
          }
          if (refresh || !identical(slot.album, album)) {
            slot.artwork = null;
            slot.album = album;
          }
          slot.tile = build(slot, row, col);
        }
        next[cell] = slot;
        visibleAlbums.add(slot.album);
      }
    }
    // Keep at most one spare for a currently mounted album. A large library
    // cannot accumulate off-screen widgets or pin a hidden album's retries.
    final spares = <_Album, CanvasTileSlot>{};
    final positioned = {for (final slot in next.values) slot: slot.tile};
    for (final entry in available.entries) {
      if (spares.length == 64) break;
      if (entry.value.isEmpty || !visibleAlbums.contains(entry.key)) continue;
      final slot = entry.value.last;
      spares[entry.key] = slot;
      positioned[slot] = Positioned(
        key: slot.key,
        left: (right + 2) * albumGridExtent,
        top: top * albumGridExtent,
        width: albumGridExtent,
        height: albumGridExtent,
        child: slot.tile.child,
      );
    }
    _cells = next;
    _spares = spares;
    if (!recycle || refresh) {
      _order = positioned.keys.toList();
      return positioned.values.toList(growable: false);
    }
    final additions = positioned.keys.toSet();
    _order = [
      for (final slot in _order)
        if (additions.remove(slot)) slot,
      ...additions,
    ];
    return [for (final slot in _order) positioned[slot]!];
  }

  void clear() {
    _cells.clear();
    _spares.clear();
    _order.clear();
  }
}
