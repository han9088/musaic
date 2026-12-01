String formatByteSize(int bytes) {
  assert(bytes >= 0);
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  var size = bytes.toDouble();
  var unit = 0;
  while (size >= 999.95 && unit < units.length - 1) {
    size /= 1000;
    unit++;
  }
  final tenths = (size * 10).round();
  final precision = tenths % 10 == 0 ? 0 : 1;
  return '${(tenths / 10).toStringAsFixed(precision)} ${units[unit]}';
}
