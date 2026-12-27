/// A file size the way every screen writes it: `471 KB`, `3.3 MB`, `2.0 GB`.
/// One decimal below ten, none above, so the digits stay as precise as useful.
String formatByteSize(int bytes) {
  if (bytes < 1024) return '${bytes < 0 ? 0 : bytes} B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  // 1023.6 KB would round to "1024 KB".
  while (value >= 1023.5 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value < 9.95 ? 1 : 0)} ${units[unit]}';
}
