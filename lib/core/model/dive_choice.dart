/// Which log counts when two computers logged the same dive (roadmap
/// v0.2.0 A3, spec §10.129; owner, 2026-11-29): the user's order of
/// preference among the computers, and for a single dive the log the
/// user chose, which goes before the order. Pure Dart.
///
/// It is applied to the dives before [DiveManager.addDives], whose own
/// rule (the same dive in two formats: the richer copy) then works on
/// what is left, unchanged.
library;

import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/log_source.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

/// What the choice needs to know of a dive.
typedef DiveSpan = ({String file, DateTime start, int seconds, String device});

/// A computer's name as the order knows it: "Descent X50i" and
/// "descent_x50i" are one computer.
String deviceKey(String? device) =>
    (device ?? '').toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

/// What names one dive of one log among the user's choices.
String diveChoiceKey(String file, DateTime start) =>
    '$file|${formatNaive(start)}';

class DiveChoice {
  const DiveChoice({
    this.prefer = const [],
    this.use = const {},
    this.sources = const [],
  });

  /// Where the logs come from, in the user's order, the most wanted first
  /// ([LogSource.id]; owner, 2026-12-27; spec §10.280). Empty: no order.
  /// It comes after the computers' order: among the logs of a dive that
  /// still count, those of the source highest here count.
  final List<String> sources;

  /// This choice with another order of the computers, or of the sources.
  DiveChoice withOrder({List<String>? prefer, List<String>? sources}) =>
      DiveChoice(
        prefer: prefer ?? this.prefer,
        use: use,
        sources: sources ?? this.sources,
      );

  /// This choice with other dives chosen by hand.
  DiveChoice withUse(Set<String> use) =>
      DiveChoice(prefer: prefer, use: use, sources: sources);

  /// Where the source of the log [file] stands in the order; `null` when
  /// it is not in it.
  int? sourceRank(String file) {
    final at = sources.indexOf(logSourceOf(file).id);
    return at < 0 ? null : at;
  }

  /// The computers in the user's order, the most wanted first, as the
  /// logs name them. Empty: no order.
  final List<String> prefer;

  /// The dives the user chose by hand ([diveChoiceKey]).
  final Set<String> use;

  bool get isEmpty => prefer.isEmpty && use.isEmpty && sources.isEmpty;

  factory DiveChoice.fromJson(Object? json) {
    if (json is! Map) {
      return const DiveChoice();
    }
    List<String> strings(Object? value) => [
      if (value is List)
        for (final entry in value)
          if (entry is String) entry,
    ];
    return DiveChoice(
      prefer: strings(json['prefer']),
      use: strings(json['use']).toSet(),
      sources: strings(json['sources']),
    );
  }

  Map<String, Object?> toJson() => {
    'prefer': prefer,
    'use': use.toList()..sort(),
    if (sources.isNotEmpty) 'sources': sources,
  };

  /// Where [device] stands in the order; `null` when it is not in it.
  int? rank(String device) {
    final key = deviceKey(device);
    if (key.isEmpty) {
      return null;
    }
    final at = prefer.indexWhere((d) => deviceKey(d) == key);
    return at < 0 ? null : at;
  }
}

/// Whether two logs hold one dive seen by two computers: different
/// files, and the times under water shared for at least half of the
/// shorter one. (Two computers do not start at the same second, and need
/// not be of one maker.)
bool isOneDiveOnTwo(DiveSpan a, DiveSpan b) {
  if (a.file == b.file) {
    return false;
  }
  final aEnd = a.start.add(Duration(seconds: a.seconds));
  final bEnd = b.start.add(Duration(seconds: b.seconds));
  final from = a.start.isAfter(b.start) ? a.start : b.start;
  final to = aEnd.isBefore(bEnd) ? aEnd : bEnd;
  final shared = to.difference(from).inSeconds;
  final shorter = a.seconds < b.seconds ? a.seconds : b.seconds;
  return shorter > 0 && shared * 2 >= shorter;
}

/// What the choice says of a list of dives.
typedef DiveChoices = ({
  /// For each dive, the dives that are the same dive in other logs (their
  /// places in the list); empty for a dive logged once.
  List<List<int>> others,

  /// For each dive that does not count, the place of the one that does.
  Map<int, int> lost,
});

/// The same-dive groups of [dives] and which of them [choice] puts
/// aside: in a group, the dive the user chose by hand counts alone;
/// without one, the dives of the computer highest in the order count
/// (when the group's computers are not all outside the order, or the
/// same), and among those the logs of the source highest in the order of
/// the sources. A group the choice says nothing of is left whole.
DiveChoices chooseDives(List<DiveSpan> dives, DiveChoice choice) {
  // Groups: dives joined by [isOneDiveOnTwo], through one another.
  final group = List<int>.generate(dives.length, (i) => i);
  int root(int i) => group[i] == i ? i : group[i] = root(group[i]);
  final byStart = List<int>.generate(dives.length, (i) => i)
    ..sort((a, b) => dives[a].start.compareTo(dives[b].start));
  for (final (n, i) in byStart.indexed) {
    final end = dives[i].start.add(Duration(seconds: dives[i].seconds));
    for (final j in byStart.skip(n + 1)) {
      if (dives[j].start.isAfter(end)) {
        break;
      }
      if (isOneDiveOnTwo(dives[i], dives[j])) {
        group[root(j)] = root(i);
      }
    }
  }
  final members = <int, List<int>>{};
  for (final i in Iterable<int>.generate(dives.length)) {
    (members[root(i)] ??= []).add(i);
  }
  final others = List<List<int>>.generate(dives.length, (_) => const []);
  final lost = <int, int>{};
  for (final all in members.values) {
    if (all.length < 2) {
      continue;
    }
    for (final i in all) {
      others[i] = [
        for (final j in all)
          if (j != i) j,
      ];
    }
    final byHand = all
        .where(
          (i) =>
              choice.use.contains(diveChoiceKey(dives[i].file, dives[i].start)),
        )
        .firstOrNull;
    if (byHand != null) {
      for (final i in all) {
        if (i != byHand) {
          lost[i] = byHand;
        }
      }
      continue;
    }
    final ranks = {for (final i in all) i: choice.rank(dives[i].device)};
    final best = ranks.values.nonNulls.fold<int?>(
      null,
      (a, b) => a == null || b < a ? b : a,
    );
    var counting = all;
    if (best != null) {
      final winner = all.firstWhere((i) => ranks[i] == best);
      for (final i in all) {
        if (ranks[i] != best) {
          lost[i] = winner;
        }
      }
      counting = [
        for (final i in all)
          if (ranks[i] == best) i,
      ];
    }
    // Among those that still count, the source highest in the user's
    // order (spec §10.280); a group whose sources are all outside the
    // order, or the same, is left as it is.
    if (choice.sources.isEmpty || counting.length < 2) {
      continue;
    }
    final from = {
      for (final i in counting) i: choice.sourceRank(dives[i].file),
    };
    final first = from.values.nonNulls.fold<int?>(
      null,
      (a, b) => a == null || b < a ? b : a,
    );
    if (first == null) {
      continue;
    }
    final taken = counting.firstWhere((i) => from[i] == first);
    for (final i in counting) {
      if (from[i] != first) {
        lost[i] = taken;
      }
    }
  }
  return (others: others, lost: lost);
}

DiveSpan diveSpanOf(Dive dive) => (
  file: dive.logFilename ?? dive.logPath ?? '',
  start: dive.startTime,
  seconds: dive.duration,
  device: dive.device ?? '',
);

/// [dives] without those [choice] puts aside, in their order.
List<Dive> chosenDives(List<Dive> dives, DiveChoice choice) {
  if (choice.isEmpty || dives.length < 2) {
    return dives;
  }
  final lost = chooseDives([for (final d in dives) diveSpanOf(d)], choice).lost;
  return [
    for (final (i, dive) in dives.indexed)
      if (!lost.containsKey(i)) dive,
  ];
}
