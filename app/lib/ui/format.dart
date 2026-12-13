import '../core/photo.dart';

String formatBytes(int bytes) {
  if (bytes < 1000) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var v = bytes / 1000;
  var u = 0;
  while (v >= 1000 && u < units.length - 1) {
    v /= 1000;
    u++;
  }
  return '${v >= 100 ? v.round() : v.toStringAsFixed(1)} ${units[u]}';
}

String formatCount(int n, String one, [String? many]) => '${formatNumber(n)} ${n == 1 ? one : (many ?? '${one}s')}';

/// 12,345
String formatNumber(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String formatDate(DateTime d) {
  final now = DateTime.now();
  final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  final day = '${d.day} ${_months[d.month - 1]}';
  return d.year == now.year ? '$day · $hm' : '$day ${d.year} · $hm';
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// When a group was taken, e.g. "Sat 6 Jul 2024 · 16:06–16:08"; null when
/// none of its photos has a trustworthy date.
String? groupTime(PhotoGroup g) {
  final t = [for (final p in g.photos) if (p.timeReliable && p.takenAt != null) p.takenAt!]..sort();
  if (t.isEmpty) return null;
  final a = t.first, b = t.last;
  final day = '${_days[a.weekday - 1]} ${a.day} ${_months[a.month - 1]} ${a.year}';
  if (a.year != b.year || a.month != b.month || a.day != b.day) {
    return '$day · ${_hm(a)} – ${b.day} ${_months[b.month - 1]} · ${_hm(b)}';
  }
  return _hm(a) == _hm(b) ? '$day · ${_hm(a)}' : '$day · ${_hm(a)}–${_hm(b)}';
}

/// The first trustworthy date of a group, short: "6 Jul · 16:06".
String? groupDate(PhotoGroup g) {
  for (final p in g.photos) {
    if (p.timeReliable && p.takenAt != null) return formatDate(p.takenAt!);
  }
  return null;
}
