/// Dive log files on disk (Python `backends/log_viewer_backend.py`'s
/// `read_logs` and `log_files_in`): the logs of a folder, and every dive
/// of a set of files with a warning per file that gave none.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/dive_choice.dart';
import 'package:uwmedia_app/core/model/dive_times.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/core/parsers/subsurface_slice.dart';

/// The dives read and the warnings, one per file that could not be read
/// or held no dives.
typedef LogRead = ({List<Dive> dives, List<String> warnings});

/// What one file gave: its dives (none for a log without dives), `null`
/// for a file that is no log the app reads, or why it could not be read
/// ([reason] as a warning says it, [raw] the error as it stands).
typedef FileDives = ({List<Dive>? dives, String? reason, String? raw});

/// The dives of the log at [path], each knowing its file; [tanks] names
/// the tank sensors. Each dive at the time set for it by hand in its
/// folder ([diveTimesFile]); with [asLogged] as the computer logged it
/// (the logs' index, which keeps the computer's times).
FileDives parseLogFileAt(
  String path,
  TankConfig tanks, {
  bool asLogged = false,
}) {
  final List<Dive>? found;
  try {
    found = parseLogFile(path, File(path).readAsBytesSync(), tanks: tanks);
  } on Object catch (e) {
    return (dives: null, reason: _reason(e), raw: '$e');
  }
  if (found != null) {
    final name = p.basename(path);
    for (final dive in found) {
      if ((dive.logPath ?? '').isEmpty) {
        dive.logPath = path;
      }
      if ((dive.logFilename ?? '').isEmpty) {
        dive.logFilename = name;
      }
    }
    if (!asLogged) {
      applyDiveTimes(found, path);
    }
  }
  return (dives: found, reason: null, raw: null);
}

/// The file in a folder of logs that holds the dives' starts set by hand
/// (spec §10.153; hidden, so no log).
const diveTimesFile = '.dive_times.json';

/// From this size on a log is asked for one dive at a time
/// ([parseOneDiveAt]): a diver's whole log in one file.
const oneDiveFromBytes = 2 * 1000 * 1000;

/// The one dive of the log at [path] that starts at [start] (and, of
/// two that do, the one that ends at [end] with [samples] samples), read
/// without the file's other dives (`subsurfaceWithDive`, spec §10.187):
/// as [parseLogFileAt] gives it, in a fraction of the time for a log of
/// hundreds of dives. `null` when it cannot be had this way (another
/// format, a start set by hand, a small file): the whole file is read
/// then.
Dive? parseOneDiveAt(
  String path,
  TankConfig tanks, {
  required DateTime start,
  required DateTime end,
  required int samples,
}) {
  try {
    final file = File(path);
    if (file.lengthSync() < oneDiveFromBytes) {
      return null;
    }
    String two(int n) => n.toString().padLeft(2, '0');
    final cut = subsurfaceWithDive(
      file.readAsBytesSync(),
      '${start.year.toString().padLeft(4, '0')}-${two(start.month)}-'
          '${two(start.day)}',
      '${two(start.hour)}:${two(start.minute)}:${two(start.second)}',
    );
    if (cut == null) {
      return null;
    }
    final found = parseLogFile(path, cut, tanks: tanks);
    if (found == null) {
      return null;
    }
    final name = p.basename(path);
    for (final dive in found) {
      if ((dive.logPath ?? '').isEmpty) {
        dive.logPath = path;
      }
      if ((dive.logFilename ?? '').isEmpty) {
        dive.logFilename = name;
      }
    }
    applyDiveTimes(found, path);
    final starting = found.where((dive) => dive.startTime == start).toList();
    return starting
            .where(
              (dive) => dive.endTime == end && dive.waypoints.length == samples,
            )
            .firstOrNull ??
        starting.firstOrNull;
  } on Object {
    return null;
  }
}

final _timesRead = <String, (String, DiveTimes)>{};

/// The starts set by hand in [folder]; none when there is no such file.
/// Read again only when the file changed.
DiveTimes diveTimesIn(String folder) {
  final file = File(p.join(folder, diveTimesFile));
  final String mark;
  try {
    final stat = file.statSync();
    if (stat.type == FileSystemEntityType.notFound) {
      return const DiveTimes();
    }
    mark = '${stat.size}:${stat.modified.microsecondsSinceEpoch}';
  } on FileSystemException {
    return const DiveTimes();
  }
  if (_timesRead[file.path] case (final was, final times) when was == mark) {
    return times;
  }
  DiveTimes times;
  try {
    times = DiveTimes.fromJson(jsonDecode(file.readAsStringSync()));
  } on Object {
    times = const DiveTimes();
  }
  _timesRead[file.path] = (mark, times);
  return times;
}

/// [times] kept in [folder].
void writeDiveTimes(String folder, DiveTimes times) {
  Directory(folder).createSync(recursive: true);
  final target = p.join(folder, diveTimesFile);
  File('$target.new')
    ..writeAsStringSync(jsonEncode(times.toJson()), flush: true)
    ..renameSync(target);
  _timesRead.remove(target);
}

/// The [dives] of the log at [path], as the computer logged them, moved
/// to the starts set by hand in its folder.
void applyDiveTimes(List<Dive> dives, String path) {
  final times = diveTimesIn(p.dirname(path));
  if (times.isEmpty) {
    return;
  }
  final name = p.basename(path);
  for (final dive in dives) {
    dive.shiftTime(times.shiftOf(name, dive.startTime));
  }
}

/// What the files at [paths] gave, as [readLogs] says it: every dive, and
/// a warning per file that could not be read or held no dives.
LogRead logReadOf(List<String> paths, List<FileDives> files) {
  final dives = <Dive>[];
  final warnings = <String>[];
  for (final (i, file) in files.indexed) {
    final name = p.basename(paths[i]);
    final found = file.dives;
    if (file.reason != null) {
      warnings.add('$name: could not be read (${file.reason})');
    } else if (found == null) {
      warnings.add('$name: not a dive log UWMedia reads');
    } else if (found.isEmpty) {
      warnings.add('$name: no dives in the file');
    } else {
      dives.addAll(found);
    }
  }
  return (dives: dives, warnings: warnings);
}

/// Every dive of the files at [paths], each knowing its file; [tanks]
/// names the tank sensors.
LogRead readLogs(List<String> paths, TankConfig tanks) =>
    logReadOf(paths, [for (final path in paths) parseLogFileAt(path, tanks)]);

String _reason(Object e) => switch (e) {
  FormatException(:final message) => message,
  FileSystemException(:final message, :final osError) =>
    osError == null ? message : '$message: ${osError.message}',
  _ => '$e',
};

/// The file in a folder of logs that holds which log counts when two
/// computers logged the same dive (spec §10.129; hidden, so no log).
const diveChoiceFile = '.dive_choice.json';

/// The choice kept in [folder]; none when there is no such file.
DiveChoice diveChoiceIn(String folder) {
  try {
    return DiveChoice.fromJson(
      jsonDecode(File(p.join(folder, diveChoiceFile)).readAsStringSync()),
    );
  } on Object {
    return const DiveChoice();
  }
}

/// [choice] kept in [folder].
void writeDiveChoice(String folder, DiveChoice choice) {
  Directory(folder).createSync(recursive: true);
  final target = p.join(folder, diveChoiceFile);
  File('$target.new')
    ..writeAsStringSync(jsonEncode(choice.toJson()), flush: true)
    ..renameSync(target);
}

/// The log files of [folder] (not its subfolders, not hidden files), by
/// name whatever the case.
List<String> logFilesIn(String folder) {
  final found = <String>[];
  final away = mergedAwayIn(folder);
  for (final entry in Directory(folder).listSync()) {
    final name = p.basename(entry.path);
    if (entry is! File || name.startsWith('.') || away.contains(name)) {
      continue;
    }
    if (isLogFileAt(entry.path)) {
      found.add(entry.path);
    }
  }
  return sortLogFiles(found);
}

/// The hidden file of a folder of logs that names, for each log merged
/// there from two (spec §10.264), the two it was made of.
const mergedLogsFile = '.merged_dives.json';

/// The logs of [folder] that a merged log there stands for: kept, and
/// left out of every list of the folder's logs while that log is there.
/// Deleting the merged log lists them again.
Set<String> mergedAwayIn(String folder) {
  final file = File(p.join(folder, mergedLogsFile));
  if (!file.existsSync()) {
    return const {};
  }
  try {
    final merged = jsonDecode(file.readAsStringSync());
    if (merged is! Map<String, dynamic>) {
      return const {};
    }
    return {
      for (final MapEntry(:key, :value) in merged.entries)
        if (value is List && File(p.join(folder, key)).existsSync())
          ...value.whereType<String>(),
    };
  } on Object {
    // A file that cannot be read hides nothing.
    return const {};
  }
}

/// Remembers in [folder] that its log [merged] was made of the logs
/// [from], all three file names in the folder.
void recordMerged(String folder, String merged, List<String> from) {
  final file = File(p.join(folder, mergedLogsFile));
  var known = <String, dynamic>{};
  if (file.existsSync()) {
    try {
      known = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    } on Object {
      known = {};
    }
  }
  // Only what is still there is kept.
  known.removeWhere((name, _) => !File(p.join(folder, name)).existsSync());
  known[merged] = from;
  file.writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(known),
    flush: true,
  );
}

/// [paths] by their file names whatever the case, as [logFilesIn] gives
/// them.
List<String> sortLogFiles(List<String> paths) => paths
  ..sort(
    (a, b) =>
        p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()),
  );

/// Whether the file at [path] is a log the app reads, told by its name
/// and its first bytes.
bool isLogFileAt(String path) => isLogFile(path, _head(File(path)));

// The first bytes of a file, which tell an XML or CSV log from others.
Uint8List _head(File file) {
  try {
    final handle = file.openSync();
    try {
      return handle.readSync(logHeadSize);
    } finally {
      handle.closeSync();
    }
  } on FileSystemException {
    return Uint8List(0);
  }
}
