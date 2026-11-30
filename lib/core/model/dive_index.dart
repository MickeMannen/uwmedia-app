/// The dives of the logs without their samples (spec §10.132): what tells
/// which dive a photo or a video belongs to, so that only the logs that
/// are matched are read in full. Pure Dart.
///
/// A diver's logs are thousands of dives over the years, and a page's
/// files belong to a handful of them. [DiveIndex] holds every dive's
/// start, end and computer, keeps one copy of a dive as
/// [DiveManager.addDives] does and finds the dive of a time as
/// [DiveManager.findDiveForTimestamp] does: a [DiveManager] given the same
/// dives in the same order answers the same.
library;

import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/dive_choice.dart';
import 'package:uwmedia_app/core/model/dive_manager.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

/// One dive of one log, without its samples.
class DiveEntry {
  const DiveEntry({
    required this.path,
    required this.at,
    required this.start,
    required this.end,
    required this.samples,
    this.logFormat,
    this.manufactor,
    this.device,
    this.maxDepth,
  });

  /// [dive] as the [at]th dive of the log at [path].
  DiveEntry.of(Dive dive, {required this.path, required this.at})
    : start = dive.startTime,
      end = dive.endTime,
      samples = dive.waypoints.length,
      logFormat = dive.logFormat,
      manufactor = dive.manufactor,
      device = dive.device,
      maxDepth = dive.maxDepth;

  /// The log file, and which of its dives this is (from 0).
  final String path;
  final int at;

  final DateTime start;
  final DateTime end;

  /// How many samples the dive has.
  final int samples;
  final String? logFormat;
  final String? manufactor;
  final String? device;

  /// The deepest the dive went, in metres; `null` when not known.
  final double? maxDepth;

  /// The log file's name, as [Dive.logFilename] has it.
  String get logFilename {
    final cut = path.lastIndexOf(RegExp(r'[/\\]'));
    return cut < 0 ? path : path.substring(cut + 1);
  }

  /// `end − start` in whole seconds, as [Dive.duration].
  int get duration => end.difference(start).inSeconds;

  DiveCopy get copy => (
    start: start,
    logFormat: logFormat,
    logPath: path,
    manufactor: manufactor,
    samples: samples,
  );

  DiveSpan get span => (
    file: logFilename,
    start: start,
    seconds: duration,
    device: device ?? '',
  );
}

/// [entries] without those [choice] puts aside, in their order: what
/// [chosenDives] does with the dives themselves.
List<DiveEntry> chosenEntries(List<DiveEntry> entries, DiveChoice choice) {
  if (choice.isEmpty || entries.length < 2) {
    return entries;
  }
  final lost = chooseDives([for (final e in entries) e.span], choice).lost;
  return [
    for (final (i, entry) in entries.indexed)
      if (!lost.containsKey(i)) entry,
  ];
}

class DiveIndex {
  /// The dives held, keyed by (start, end), in the order they were added.
  final Map<(DateTime, DateTime), DiveEntry> dives = {};

  bool get isEmpty => dives.isEmpty;
  bool get isNotEmpty => dives.isNotEmpty;

  // Where each held dive stands in the order added, and the held dives
  // by the minute they start in: the same dive in another log starts
  // within [sameDiveStartTolerance], so only the minutes around are
  // looked at (a diver's thousands of dives are not compared one by one).
  final Map<(DateTime, DateTime), int> _order = {};
  final Map<int, List<(DateTime, DateTime)>> _byMinute = {};
  int _added = 0;

  static final int _minute = sameDiveStartTolerance.inMicroseconds;
  static int _minuteOf(DateTime start) =>
      (start.microsecondsSinceEpoch / _minute).floor();

  /// Adds [entries], keeping one copy of a dive that is in several logs:
  /// the steps of [DiveManager.addDives].
  void add(List<DiveEntry> entries) {
    for (final entry in entries) {
      final same = _sameDiveKey(entry);
      if (same != null) {
        if (isPoorerCopy(entry.copy, dives[same]!.copy)) {
          continue;
        }
        _remove(same);
      }
      final key = (entry.start, entry.end);
      if (!dives.containsKey(key)) {
        _order[key] = _added++;
        (_byMinute[_minuteOf(entry.start)] ??= []).add(key);
      }
      dives[key] = entry;
    }
  }

  void _remove((DateTime, DateTime) key) {
    dives.remove(key);
    _order.remove(key);
    _byMinute[_minuteOf(key.$1)]?.remove(key);
  }

  /// The first dive, in the order added, with
  /// `start − 30 min ≤ timestamp ≤ end`
  /// ([DiveManager.findDiveForTimestamp]).
  DiveEntry? find(DateTime timestamp) {
    assert(timestamp.isUtc, naiveTimeMessage);
    for (final dive in dives.values) {
      final earliest = dive.start.subtract(beforeDiveWindow);
      if (!timestamp.isBefore(earliest) && !timestamp.isAfter(dive.end)) {
        return dive;
      }
    }
    return null;
  }

  /// The dive that starts nearest [timestamp], the first of two as near;
  /// `null` without a dive.
  DiveEntry? nearest(DateTime timestamp) {
    DiveEntry? best;
    for (final dive in dives.values) {
      if (best == null ||
          dive.start.difference(timestamp).abs() <
              best.start.difference(timestamp).abs()) {
        best = dive;
      }
    }
    return best;
  }

  // The first held dive, in the order added, that is [entry] in another
  // log ([isSameDive]).
  (DateTime, DateTime)? _sameDiveKey(DiveEntry entry) {
    final copy = entry.copy;
    final minute = _minuteOf(entry.start);
    (DateTime, DateTime)? first;
    for (final near in [minute - 1, minute, minute + 1]) {
      for (final key in _byMinute[near] ?? const <(DateTime, DateTime)>[]) {
        if ((first == null || _order[key]! < _order[first]!) &&
            isSameDive(copy, dives[key]!.copy)) {
          first = key;
        }
      }
    }
    return first;
  }
}
