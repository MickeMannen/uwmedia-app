/// A dive's start set by hand, where the computer's clock was wrong (a
/// summer time not set, spec §10.153; owner, 2026-12-04). The log stays
/// as the computer wrote it: what is kept is how far the dive moves,
/// named by its file and the start the computer gave it, so that the
/// next download from the computer, which names its file by that start,
/// finds the dive kept and the correction goes on. Pure Dart.
library;

import 'package:uwmedia_app/core/model/dive_choice.dart';

class DiveTimes {
  const DiveTimes([this.seconds = const {}]);

  /// How many seconds each dive moves, by [diveChoiceKey] of its file and
  /// its start as logged.
  final Map<String, int> seconds;

  bool get isEmpty => seconds.isEmpty;

  /// How far the dive of [file] that the computer started at [logged]
  /// moves.
  Duration shiftOf(String file, DateTime logged) =>
      Duration(seconds: seconds[diveChoiceKey(file, logged)] ?? 0);

  /// With the dive of [file] logged at [logged] moved by [by]; nothing
  /// kept for it when [by] is zero.
  DiveTimes moved(String file, DateTime logged, Duration by) {
    final key = diveChoiceKey(file, logged);
    final next = {...seconds}..remove(key);
    if (by.inSeconds != 0) {
      next[key] = by.inSeconds;
    }
    return DiveTimes(next);
  }

  /// What is kept for the dives of [file], as text: different when one
  /// of them changed (for a cache of its parsed dives).
  String markOf(String file) {
    final prefix = '$file|';
    final mine = [
      for (final MapEntry(:key, :value) in seconds.entries)
        if (key.startsWith(prefix)) '$key=$value',
    ]..sort();
    return mine.join(',');
  }

  factory DiveTimes.fromJson(Object? json) {
    if (json is! Map) {
      return const DiveTimes();
    }
    return DiveTimes({
      for (final MapEntry(:key, :value) in json.entries)
        if (key is String && value is int && value != 0) key: value,
    });
  }

  Map<String, int> toJson() => {
    for (final key in seconds.keys.toList()..sort()) key: seconds[key]!,
  };
}
