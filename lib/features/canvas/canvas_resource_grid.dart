import 'dart:math' as math;

Object canvasArtworkKey(Map<String, dynamic> resource) =>
    (resource['asset'] ?? resource['id']) as Object? ?? resource;

/// Assign one checkerboard half by coordinate, then choose each remaining
/// cell from the slots left by its four neighbors. Either half can be read
/// directly, even when none of the surrounding cells have been mounted.
int canvasResourceSlot(int row, int column, int count) {
  if (count <= 2) return count == 2 ? (row + column) & 1 : 0;
  // A small palette reserves one choice for the second half of the board.
  final seedCount = count < 5 ? count - 1 : count;
  if ((row + column).isEven) return _coordinateHash(row, column) % seedCount;

  final up = _coordinateHash(row - 1, column) % seedCount;
  final down = _coordinateHash(row + 1, column) % seedCount;
  final left = _coordinateHash(row, column - 1) % seedCount;
  final right = _coordinateHash(row, column + 1) % seedCount;
  var slot = _coordinateHash(row, column) % count;
  // At most four consecutive slots can be excluded.
  while (slot == up || slot == down || slot == left || slot == right) {
    slot++;
    if (slot == count) slot = 0;
  }
  return slot;
}

int _coordinateHash(int row, int column, [int salt = 0]) {
  const mask = 0x7fffffff;
  // Products stay below 2^53 so VM and web keep the same integer precision.
  var hash =
      (((row & mask) * 0x1f123) ^ ((column & mask) * 0x19d33) ^ salt) & mask;
  hash = ((hash ^ (hash >>> 16)) * 0x45d9) & mask;
  hash = ((hash ^ (hash >>> 13)) * 0x45d9) & mask;
  return hash ^ (hash >>> 16);
}

int _organizedRowStride(int count) {
  if (count <= 3) return 1;
  final offset = 8 % count;
  return offset >= 2 && offset <= count - 2 ? 8 : math.sqrt(count).ceil();
}

class CanvasResourceGrid {
  CanvasResourceGrid(List<Map<String, dynamic>> resources) {
    final byArtwork = <Object, List<Map<String, dynamic>>>{};
    for (final resource in resources) {
      (byArtwork[canvasArtworkKey(resource)] ??= []).add(resource);
    }
    _groups = byArtwork.values.toList(growable: false);
    _organizedStride = _organizedRowStride(_groups.length);
  }

  late final List<List<Map<String, dynamic>>> _groups;
  late final int _organizedStride;

  int _anchoredSlot = -1;
  int _originalSlot = -1;

  bool anchor(
    int row,
    int column,
    Map<String, dynamic> resource, {
    required bool colorOrganized,
  }) {
    final key = canvasArtworkKey(resource);
    final slot = _groups.indexWhere(
      (group) => canvasArtworkKey(group.first) == key,
    );
    if (slot == -1) return false;
    _originalSlot = _slotAt(row, column, colorOrganized);
    _anchoredSlot = slot;
    return true;
  }

  int _slotAt(int row, int column, bool colorOrganized) => colorOrganized
      ? (row * _organizedStride + column) % _groups.length
      : canvasResourceSlot(row, column, _groups.length);

  Map<String, dynamic> at(int row, int column, {bool colorOrganized = false}) {
    final slot = _slotAt(row, column, colorOrganized);
    // Swap slots everywhere so anchoring a cover cannot create a new collision.
    final group =
        _groups[slot == _originalSlot
            ? _anchoredSlot
            : slot == _anchoredSlot
            ? _originalSlot
            : slot];
    if (group.length == 1) return group.first;
    return group[_coordinateHash(row, column, 0x6ce5d293) % group.length];
  }
}
