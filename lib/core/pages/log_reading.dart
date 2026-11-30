/// What a page says while new dive logs are read for the first time
/// (spec §10.132): how many of how many, and the time left once it can
/// be told. Pure Dart.
library;

/// How long a read must have gone on before the time left is told: the
/// first logs are not a fair measure.
const logReadingEstimateAfter = Duration(seconds: 3);

/// "Reading new dive logs: 1240 of 5000 (about 2 min left)"; without the
/// time left early on, and "Reading new dive logs…" before the count is
/// known ([total] 0).
String logReadingText(int done, int total, Duration elapsed) {
  if (total <= 0) {
    return 'Reading new dive logs…';
  }
  final count = 'Reading new dive logs: $done of $total';
  final left = logReadingLeft(done, total, elapsed);
  if (left == null) {
    return count;
  }
  final minutes = (left.inSeconds / 60).round();
  return left.inSeconds < 60
      ? '$count (less than a minute left)'
      : '$count (about $minutes min left)';
}

/// The time the rest will take at the pace so far; `null` before it can
/// be told (nothing done yet, or too early).
Duration? logReadingLeft(int done, int total, Duration elapsed) {
  if (done <= 0 || done >= total || elapsed < logReadingEstimateAfter) {
    return null;
  }
  return Duration(
    microseconds: (elapsed.inMicroseconds / done * (total - done)).round(),
  );
}

/// What the Color page's caption says meanwhile: "Reading the dive logs:
/// 1240 of 5000…", or without the count before it is known.
String logReadingCaption(int done, int total) => total <= 0
    ? 'Reading the dive logs…'
    : 'Reading the dive logs: $done of $total…';
