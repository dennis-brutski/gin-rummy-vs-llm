/// 3 min 10 s, 1 h 2 min 5 s, 7 s.
String durationText(Duration d) {
  final h = d.inHours;
  final min = d.inMinutes % 60;
  final s = d.inSeconds % 60;
  return [
    if (h > 0) '$h h',
    if (h > 0 || min > 0) '$min min',
    '$s s',
  ].join(' ');
}

/// To the second under a minute, else to the minute: 56 min, 1 h 5 min.
String estimateText(Duration d) {
  if (d.inSeconds < 60) return '${d.inSeconds} s';
  final minutes = (d.inSeconds / 60).round();
  final h = minutes ~/ 60;
  return [if (h > 0) '$h h', '${minutes % 60} min'].join(' ');
}
