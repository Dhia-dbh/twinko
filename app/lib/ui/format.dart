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

/// One line of context for a group, e.g. "Burst · 12 May · 14:03".
String describeGroup(PhotoGroup g) {
  final reason = switch (g.reason) {
    GroupReason.burst => 'Taken together',
    GroupReason.lookalike => 'Look-alikes',
    GroupReason.copy => 'Copies',
  };
  final first = g.photos.first;
  final when = first.timeReliable && first.takenAt != null ? ' · ${formatDate(first.takenAt!)}' : '';
  return '$reason · ${g.photos.length} photos$when';
}
