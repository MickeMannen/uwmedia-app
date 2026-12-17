/// The dives a page or a run matches its files to, with only the matched
/// logs read in full (spec §10.132).
///
/// Every dive's start, end and computer come from the folders' indexes
/// (`log_index.dart`); the dive of a time is found there, and its log is
/// then parsed through the app's cache ([diveCache]). A diver's thousands
/// of dives are neither parsed nor held for the handful a page's files
/// belong to.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/dive_index.dart';
import 'package:uwmedia_app/engine/dive_cache.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/log_index.dart';

class DiveLibrary {
  DiveLibrary(this.index, this.tanks, {DiveCache? cache})
    : _cache = cache ?? diveCache;

  /// No dives at all.
  DiveLibrary.none() : this(DiveIndex(), TankConfig());

  /// [dives] read already (one log file opened on its own): held as
  /// they are, and found as the dives of an index are.
  factory DiveLibrary.ofDives(List<Dive> dives, TankConfig tanks) {
    final library = DiveLibrary(DiveIndex(), tanks);
    final seen = <String, int>{};
    final entries = <DiveEntry>[];
    for (final dive in dives) {
      final path = dive.logPath ?? dive.logFilename ?? '';
      final at = seen.update(path, (n) => n + 1, ifAbsent: () => 0);
      entries.add(DiveEntry.of(dive, path: path, at: at));
      library._held[(path, at)] = dive;
    }
    library.index.add(entries);
    return library;
  }

  final Map<(String, int), Dive> _held = {};

  final DiveIndex index;

  /// The tank names the logs are read with.
  final TankConfig tanks;
  final DiveCache _cache;

  bool get isEmpty => index.isEmpty;
  bool get isNotEmpty => index.isNotEmpty;

  /// The dive [timestamp] belongs to, without its samples
  /// ([DiveIndex.find]).
  DiveEntry? find(DateTime timestamp) => index.find(timestamp);

  /// The dive of [entry] read in full; `null` when its log is gone or
  /// no longer holds it.
  Future<Dive?> load(DiveEntry entry) async {
    if (_held[(entry.path, entry.at)] case final held?) {
      return held;
    }
    // Out of a large log the one dive by itself (spec §10.187).
    if (await _cache.one(entry, tanks) case final one?) {
      return one;
    }
    final dives = (await _cache.files([entry.path], tanks)).single.dives;
    if (dives == null) {
      return null;
    }
    if (entry.at < dives.length && dives[entry.at].startTime == entry.start) {
      return dives[entry.at];
    }
    return dives.where((dive) => dive.startTime == entry.start).firstOrNull;
  }

  /// The dive [timestamp] belongs to, read in full
  /// (`DiveManager.findDiveForTimestamp` of all the dives).
  Future<Dive?> diveAt(DateTime timestamp) async {
    final entry = find(timestamp);
    return entry == null ? null : load(entry);
  }
}

/// The dives to match to, what is to be said of the logs, and [all]:
/// every dive of every log in the files' order, before any is put aside.
typedef LoadedLibrary = ({
  DiveLibrary dives,
  List<String> messages,
  List<DiveEntry> all,

  /// How many of the files are logs the app reads.
  int logs,
});

/// The dives a run matches its files to: those of the logs kept in the
/// app ([kept], when there are any) and of the logs folder ([folder],
/// when one is set), as `loadDiveSources` gave them, without their
/// samples. Throws a [FormatException] for a folder that is set and not
/// there.
Future<LoadedLibrary> loadDiveLibrary(
  TankConfig tanks, {
  String? kept,
  String? folder,
  IndexProgress? onProgress,
}) async {
  final entries = <DiveEntry>[];
  final all = <DiveEntry>[];
  var logs = 0;
  final messages = <String>[];
  final set = folder != null && folder.trim().isNotEmpty;
  if (set && !FileSystemEntity.isDirectorySync(folder)) {
    throw FormatException('Log directory $folder not found.');
  }
  for (final dir in [
    if (kept != null && FileSystemEntity.isDirectorySync(kept)) kept,
    if (set) folder,
  ]) {
    // Every file but the hidden ones, by name: a log is told by what it
    // holds.
    final (:paths, entries: found) = await indexFolder(
      dir,
      tanks,
      dir == kept ? LogIndex.inFolder(dir) : LogIndex.cached(dir),
      onProgress: onProgress,
    );
    final ofDir = <DiveEntry>[];
    final times = diveTimesIn(dir);
    for (final path in paths) {
      final entry = found[path]!;
      ofDir.addAll(entryDives(path, entry, times));
      if (entry['log'] == true && !entry.containsKey('raw')) {
        logs++;
      }
      if (entry['raw'] case final String raw) {
        messages.add('Warning: ${p.basename(path)} could not be read ($raw)');
      }
    }
    // Where two computers logged one dive, the log the user wants (spec
    // §10.129): the folder's own choice.
    all.addAll(ofDir);
    entries.addAll(chosenEntries(ofDir, diveChoiceIn(dir)));
  }
  // And across the kept logs and the folder, the kept logs' choice.
  return (
    dives: DiveLibrary(
      DiveIndex()..add(
        kept == null ? entries : chosenEntries(entries, diveChoiceIn(kept)),
      ),
      tanks,
    ),
    messages: messages,
    all: all,
    logs: logs,
  );
}
