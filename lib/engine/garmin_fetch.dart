/// "Fetch from Garmin" (roadmap v0.2.0 A1 and A2, spec §10.128): the
/// account's dives listed, those whose log is not kept yet downloaded and
/// kept, and Garmin's name of every dive remembered anew.
library;

import 'package:uwmedia_app/core/garmin/garmin_personal.dart';
import 'package:uwmedia_app/engine/garmin_client.dart';
import 'package:uwmedia_app/engine/log_store.dart';

/// The name the Garmin key is kept under in the system's store.
const garminKeySecret = 'garmin_personal_api_key';

/// The pause between two downloads, and what a fetch does when Garmin
/// asks to wait (HTTP 429): it waits [garminWait] and tries the same
/// dive again, [garminWaits] times at most. (Owner's first fetch,
/// 2026-11-29: Garmin asked to wait after a hundred downloads in a row.)
const garminPause = Duration(seconds: 1);
const garminWait = Duration(seconds: 20);
const garminWaits = 9;

/// A test's own pause between downloads, in place of [garminPause] where
/// a page fetches.
Duration? garminPauseForTests;

/// How many dives a fetch takes between two readings of the Dive Logs
/// list, which fills in as a long fetch goes on.
const garminListEvery = 50;

/// What a fetch did.
class GarminFetched {
  /// The dives Garmin lists.
  int listed = 0;

  /// The logs kept now.
  final List<String> kept = [];

  /// Dives whose log was kept already.
  int had = 0;

  /// Dives logged by hand at Garmin: no profile, not fetched.
  int manual = 0;

  /// Dives whose file held no log the app reads.
  int unread = 0;

  /// Dives older than the period fetched: not fetched.
  int older = 0;

  /// Why it ended early, `null` when it went through.
  String? stopped;

  /// What to say to the user.
  String get summary {
    String dives(int n) => '$n dive${n == 1 ? '' : 's'}';
    return [
      if (stopped == null)
        'Garmin lists ${dives(listed)}: ${kept.length} fetched'
      else
        '${kept.length} fetched',
      if (had > 0) ', $had kept already',
      if (manual > 0) ', $manual logged by hand left out',
      if (unread > 0) ', $unread with no log the app reads',
      if (older > 0) ', $older older not fetched',
      '.',
      if (stopped != null) ' $stopped',
    ].join();
  }
}

/// Fetches with [client] and [key] into [store] the dives that began at
/// [since] or later (all of them without it), the newest first; Garmin's
/// list of every dive is remembered ([LogStore.setGarminList]).
/// [onProgress] is told before each download (which of how many) and
/// [onWaiting] while Garmin has asked to wait; [stop] is asked before
/// each and during a rest, and ends the fetch when it says true. What is
/// kept stays kept when Garmin refuses on the way.
Future<GarminFetched> fetchGarminDives({
  required GarminClient client,
  required String key,
  required LogStore store,
  DateTime? since,
  void Function(int done, int total)? onProgress,
  void Function(int done, int total, int seconds)? onWaiting,
  bool Function()? stop,
  Duration pause = garminPause,
  Duration wait = garminWait,
  Future<void> Function(Duration)? sleep,
}) async {
  final result = GarminFetched();
  final List<GarminDive> dives;
  try {
    dives = await client.dives(key);
  } on GarminException catch (e) {
    return result..stopped = e.message;
  }
  result.listed = dives.length;
  store.setGarminList(dives);
  // Garmin's names as they are now: a name changed there since the last
  // fetch is taken, a name of a dive no longer listed stays.
  final names = store.garminNames();
  for (final dive in dives) {
    if (dive.name.isNotEmpty) {
      names[garminLogName(dive.id)] = dive.name;
    }
  }
  store.setGarminNames(names);
  final wanted = <GarminDive>[];
  for (final dive in dives) {
    final start = dive.start;
    if (dive.manual) {
      result.manual++;
    } else if (store.has(garminLogName(dive.id))) {
      result.had++;
    } else if (since != null && (start == null || start.isBefore(since))) {
      result.older++;
    } else {
      wanted.add(dive);
    }
  }
  // The newest first: a fetch that is stopped, or that Garmin ends, has
  // the dives most likely wanted (a fetch later goes on with the rest,
  // the kept ones skipped). Garmin's own order where the time is not
  // said.
  final order = {for (final (i, dive) in wanted.indexed) dive: i};
  wanted.sort((a, b) {
    final (x, y) = (a.startLocal, b.startLocal);
    if (x != null && y != null && x != y) {
      // "2026-05-02 11:06:58": the text sorts as the time.
      return y.compareTo(x);
    }
    if ((x == null) != (y == null)) {
      return x == null ? 1 : -1;
    }
    return order[a]!.compareTo(order[b]!);
  });
  return _download(
    [for (final dive in wanted) dive.id],
    result,
    client: client,
    key: key,
    store: store,
    onProgress: onProgress,
    onWaiting: onWaiting,
    stop: stop,
    pause: pause,
    wait: wait,
    sleep: sleep,
  );
}

/// How far before a file's time Garmin's list is read back to when a
/// dive is looked for: a day, so that a camera's clock in another time
/// zone still falls inside.
const garminLookBack = Duration(days: 1);

/// Garmin's list read anew from the newest dive back to [garminLookBack]
/// before [earliest], and remembered: for a photo or video whose dive is
/// not in the list as kept, because no fetch was made here yet or the
/// dive is newer than the last one (owner, 2026-12-03; spec §10.151).
/// No log is downloaded. What the kept list has of older dives stays.
/// Gives how many dives Garmin listed; throws a [GarminException].
Future<int> lookForGarminDives({
  required GarminClient client,
  required String key,
  required LogStore store,
  required DateTime earliest,
}) async {
  final read = await client.dives(key, back: earliest.subtract(garminLookBack));
  final ids = {for (final dive in read) dive.id};
  store.setGarminList([
    ...read,
    for (final dive in store.garminList())
      if (!ids.contains(dive.id)) dive,
  ]);
  final names = store.garminNames();
  for (final dive in read) {
    if (dive.name.isNotEmpty) {
      names[garminLogName(dive.id)] = dive.name;
    }
  }
  store.setGarminNames(names);
  return read.length;
}

/// The dives [ids] fetched from Garmin and kept, in their order: the
/// ones a page's photos belong to that have no log here (owner,
/// 2026-11-30). As [fetchGarminDives] otherwise; Garmin's list is not
/// asked for.
Future<GarminFetched> fetchGarminIds({
  required GarminClient client,
  required String key,
  required LogStore store,
  required List<int> ids,
  void Function(int done, int total)? onProgress,
  void Function(int done, int total, int seconds)? onWaiting,
  bool Function()? stop,
  Duration pause = garminPause,
  Duration wait = garminWait,
  Future<void> Function(Duration)? sleep,
}) {
  final result = GarminFetched()..listed = ids.length;
  final wanted = <int>[];
  for (final id in ids) {
    if (store.has(garminLogName(id))) {
      result.had++;
    } else {
      wanted.add(id);
    }
  }
  return _download(
    wanted,
    result,
    client: client,
    key: key,
    store: store,
    onProgress: onProgress,
    onWaiting: onWaiting,
    stop: stop,
    pause: pause,
    wait: wait,
    sleep: sleep,
  );
}

Future<GarminFetched> _download(
  List<int> wanted,
  GarminFetched result, {
  required GarminClient client,
  required String key,
  required LogStore store,
  void Function(int done, int total)? onProgress,
  void Function(int done, int total, int seconds)? onWaiting,
  bool Function()? stop,
  required Duration pause,
  required Duration wait,
  Future<void> Function(Duration)? sleep,
}) async {
  final rest = sleep ?? Future<void>.delayed;
  bool stopped() => stop?.call() ?? false;
  // A rest in steps of a second at most, so that Stop is heard.
  Future<void> restFor(Duration time, [void Function(int left)? tell]) async {
    for (var left = time; left > Duration.zero && !stopped();) {
      tell?.call((left.inMilliseconds / 1000).ceil());
      final step = left > const Duration(seconds: 1)
          ? const Duration(seconds: 1)
          : left;
      await rest(step);
      left -= step;
    }
  }

  for (final (i, id) in wanted.indexed) {
    if (i > 0) {
      await restFor(pause);
    }
    var waits = 0;
    while (true) {
      if (stopped()) {
        result.stopped = 'Stopped: ${wanted.length - i} left to fetch.';
        return result;
      }
      onProgress?.call(i, wanted.length);
      try {
        final kept = store.importZip(await client.file(key, id));
        if (kept.isEmpty) {
          result.unread++;
        }
        result.kept.addAll(kept);
        break;
      } on GarminException catch (e) {
        // Asked to wait: a rest, then the same dive again.
        if (e.status == 429 && waits < garminWaits) {
          waits++;
          await restFor(
            wait,
            (left) => onWaiting?.call(i, wanted.length, left),
          );
          continue;
        }
        result.stopped = '${e.message} ${wanted.length - i} left to fetch.';
        return result;
      } on FormatException {
        result.unread++;
        break;
      }
    }
  }
  return result;
}
