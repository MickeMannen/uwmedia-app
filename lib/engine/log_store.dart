/// The dive logs kept in the app on a phone (spec §12.3): a phone has no
/// logs folder to point at, so picked logs are copied into the app's data
/// folder and the dives read from there. A Garmin "Export Original" zip is
/// unpacked to the logs inside it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/garmin/garmin_personal.dart';
import 'package:uwmedia_app/core/model/dive_manager.dart';
import 'package:uwmedia_app/core/model/dive_times.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/core/util/py_parse.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/log_index.dart';

export 'package:uwmedia_app/engine/log_index.dart' show logIndexFile;

/// The folder under the data folder that holds the logs.
const logStoreFolder = 'dive_logs';

/// What an import did: the logs kept, and the files that were not.
typedef LogImport = ({List<String> kept, List<String> refused});

/// What [done] says to the user: how many logs were kept, then each
/// refusal.
String importSummary(LogImport done) =>
    ['Kept ${done.kept.length} log(s).', ...done.refused].join(' ');

/// What the Dive Logs page says of one dive of a kept log. [copyOf] is
/// the log that holds the same dive when this one is its copy, which no
/// run takes ([DiveManager.addDives]).
typedef DiveSummary = ({
  String file,
  DateTime start,

  /// The start as the computer logged it; [start] where none was set by
  /// hand (spec §10.153).
  DateTime logged,
  int seconds,
  double maxDepth,
  String device,
  String? copyOf,
});

/// The dives of the kept logs as the page lists them, with a warning per
/// file that gave none.
typedef LogSummaries = ({List<DiveSummary> dives, List<String> warnings});

/// The file in the logs folder that remembers Garmin's name of each dive
/// fetched from it (hidden too).
const garminNamesFile = '.garmin_names.json';

/// The file in the logs folder that remembers Garmin's list of the
/// account's dives and how far back a fetch goes (hidden too).
const garminListFile = '.garmin_dives.json';

/// The file in the logs folder that remembers the newest dive taken from
/// each dive computer (hidden too).
const diveComputersFile = '.dive_computers.json';

/// The name of the log file of Garmin's activity [id]: what its zip
/// holds, fetched or exported by hand.
String garminLogName(int id) => '${id}_ACTIVITY.fit';

class LogStore {
  LogStore(this.folder);

  /// Where the logs are kept (created when needed).
  final Directory folder;

  /// The log files kept, by name.
  List<String> files() =>
      folder.existsSync() ? logFilesIn(folder.path) : <String>[];

  /// Every dive of the kept logs, with a warning per file that gave none
  /// (see [readLogs]).
  LogRead dives(TankConfig tanks) => readLogs(files(), tanks);

  /// The dives of the kept logs for the page's list. A log is parsed
  /// once: what the list says of it is remembered in [logIndexFile] with
  /// the file's size and time, and read from there until the file changes
  /// (`log_index.dart`).
  LogSummaries summaries(TankConfig tanks) {
    final paths = files();
    return _summariesOf(
      paths,
      indexLogs(paths, tanks, _index),
      diveTimesIn(folder.path),
    );
  }

  /// [summaries], the logs not yet known parsed on other isolates,
  /// several at once, with [onProgress] told how far it is.
  Future<LogSummaries> summariesOffThread(
    TankConfig tanks, {
    IndexProgress? onProgress,
  }) async {
    final (:paths, :entries) = await indexFolder(
      folder.path,
      tanks,
      _index,
      logsOnly: true,
      onProgress: onProgress,
    );
    return _summariesOf(paths, entries, diveTimesIn(folder.path));
  }

  LogIndex get _index => LogIndex.inFolder(folder.path);

  static LogSummaries _summariesOf(
    List<String> paths,
    Map<String, Map<String, dynamic>> entries,
    DiveTimes times,
  ) {
    final dives = <DiveSummary>[];
    final copies = <DiveCopy>[];
    final warnings = <String>[];
    for (final path in paths) {
      final entry = entries[path]!;
      final name = p.basename(path);
      for (final (i, found) in entryDives(path, entry, times).indexed) {
        final dive =
            (entry['dives'] as List<dynamic>)[i] as Map<String, dynamic>;
        dives.add((
          file: name,
          start: found.start,
          logged: parseNaive(dive['start'] as String),
          seconds: dive['seconds'] as int,
          maxDepth: (dive['max_depth'] as num).toDouble(),
          device: dive['device'] as String,
          copyOf: null,
        ));
        copies.add(found.copy);
      }
      if (entry['warning'] case final String warning) {
        warnings.add(warning);
      }
    }
    return (dives: _copiesMarked(dives, copies), warnings: warnings);
  }

  // The same dive in two logs is one dive: the copy a run would not take
  // says which log holds the dive, by the steps of DiveManager.addDives.
  static List<DiveSummary> _copiesMarked(
    List<DiveSummary> dives,
    List<DiveCopy> copies,
  ) {
    final held = <(DateTime, int), int>{};
    final keptAs = <int, int>{};
    // Where each held key stands in the order held, and the keys by the
    // minute they start in: the same dive in another log starts within
    // [sameDiveStartTolerance], so only the minutes around are compared
    // (thousands of dives one with another took most of a second).
    final order = <(DateTime, int), int>{};
    final byMinute = <int, List<(DateTime, int)>>{};
    final minute = sameDiveStartTolerance.inMicroseconds;
    int minuteOf(DateTime start) =>
        (start.microsecondsSinceEpoch / minute).floor();
    var added = 0;
    for (final i in Iterable<int>.generate(dives.length)) {
      // The first held dive, in the order held, that is this one.
      final at = minuteOf(copies[i].start);
      (DateTime, int)? same;
      for (final near in [at - 1, at, at + 1]) {
        for (final key in byMinute[near] ?? const <(DateTime, int)>[]) {
          if ((same == null || order[key]! < order[same]!) &&
              isSameDive(copies[i], copies[held[key]!])) {
            same = key;
          }
        }
      }
      if (same != null) {
        final other = held[same]!;
        if (isPoorerCopy(copies[i], copies[other])) {
          keptAs[i] = other;
          continue;
        }
        held.remove(same);
        order.remove(same);
        byMinute[minuteOf(same.$1)]!.remove(same);
        keptAs[other] = i;
      }
      final key = (dives[i].start, dives[i].seconds);
      if (held[key] case final replaced?) {
        keptAs[replaced] = i;
      } else {
        order[key] = added++;
        (byMinute[minuteOf(key.$1)] ??= []).add(key);
      }
      held[key] = i;
    }
    int kept(int i) => keptAs[i] == null ? i : kept(keptAs[i]!);
    return [
      for (final (i, dive) in dives.indexed)
        keptAs.containsKey(i)
            ? (
                file: dive.file,
                start: dive.start,
                logged: dive.logged,
                seconds: dive.seconds,
                maxDepth: dive.maxDepth,
                device: dive.device,
                copyOf: dives[kept(i)].file,
              )
            : dive,
    ];
  }

  /// The logs among [paths] copied in (a zip's logs unpacked); a file of
  /// the same name is replaced.
  LogImport import(List<String> paths) {
    folder.createSync(recursive: true);
    final kept = <String>[];
    final refused = <String>[];
    for (final path in paths) {
      final name = p.basename(path);
      try {
        if (p.extension(name).toLowerCase() == '.zip') {
          final inside = _unzip(path);
          if (inside.isEmpty) {
            refused.add('$name: no dive logs in the zip');
          }
          kept.addAll(inside);
        } else {
          final bytes = File(path).readAsBytesSync();
          if (!isLogFile(name, bytes)) {
            refused.add('$name: not a dive log UWMedia reads');
            continue;
          }
          kept.add(_keep(_logName(name, bytes), bytes));
        }
      } on FileSystemException catch (e) {
        refused.add('$name: ${e.message}');
      } on FormatException catch (e) {
        refused.add('$name: ${e.message}');
      }
    }
    return (kept: kept, refused: refused);
  }

  /// The logs of a zip in memory ([bytes], as Garmin gives a dive) kept;
  /// their names. Throws a [FormatException] when it is no zip.
  List<String> importZip(List<int> bytes) {
    folder.createSync(recursive: true);
    return _unzipped(bytes);
  }

  /// Whether a log named [name] is kept.
  bool has(String name) => File(p.join(folder.path, name)).existsSync();

  /// The dives' starts set by hand (spec §10.153).
  DiveTimes diveTimes() => diveTimesIn(folder.path);

  /// The dive of [file] that the computer started at [logged] moved by
  /// [by] (from that start: zero puts it back).
  void setDiveTime(String file, DateTime logged, Duration by) =>
      writeDiveTimes(folder.path, diveTimes().moved(file, logged, by));

  /// A log written by the app itself ([text], under [name]) kept; a log
  /// of that name is replaced.
  String keepText(String name, String text) {
    folder.createSync(recursive: true);
    return _keep(name, utf8.encode(text));
  }

  File get _computersFile => File(p.join(folder.path, diveComputersFile));

  /// The newest dive taken from each dive computer, by what the system
  /// knows the computer by: its fingerprint, as libdivecomputer names a
  /// dive (hexadecimal). A download asks only for newer ones.
  Map<String, String> diveComputerMarks() {
    try {
      final json = jsonDecode(_computersFile.readAsStringSync());
      if (json is Map<String, dynamic>) {
        return {
          for (final entry in json.entries)
            if (entry.value is String) entry.key: entry.value as String,
        };
      }
    } on Object {
      // None yet, or damaged: every dive is asked for.
    }
    return {};
  }

  void setDiveComputerMark(String computer, String fingerprint) {
    final marks = diveComputerMarks()..[computer] = fingerprint;
    try {
      folder.createSync(recursive: true);
      File('${_computersFile.path}.new')
        ..writeAsStringSync(jsonEncode(marks), flush: true)
        ..renameSync(_computersFile.path);
    } on FileSystemException {
      return;
    }
  }

  File get _garminFile => File(p.join(folder.path, garminNamesFile));

  /// What Garmin calls each dive fetched from it, by the dive's log file
  /// ("25016435428_ACTIVITY.fit": "Phi Phi Islands, Koh Bida Nok").
  Map<String, String> garminNames() {
    try {
      final json = jsonDecode(_garminFile.readAsStringSync());
      if (json is Map<String, dynamic>) {
        return {
          for (final entry in json.entries)
            if (entry.value is String) entry.key: entry.value as String,
        };
      }
    } on Object {
      // None yet, or damaged: no names.
    }
    return {};
  }

  /// [names] remembered in place of the names before.
  void setGarminNames(Map<String, String> names) {
    try {
      folder.createSync(recursive: true);
      final fresh = File('${_garminFile.path}.new')
        ..writeAsStringSync(jsonEncode(names), flush: true);
      fresh.renameSync(_garminFile.path);
    } on FileSystemException {
      return;
    }
  }

  File get _garminListFile => File(p.join(folder.path, garminListFile));

  /// Garmin's list of the account's dives as the last fetch read it (each
  /// dive's number, name, start and length, not its log); none before.
  List<GarminDive> garminList() {
    try {
      final json = jsonDecode(_garminListFile.readAsStringSync());
      if (json is Map<String, dynamic> && json['dives'] is List<dynamic>) {
        return [
          for (final dive in json['dives'] as List<dynamic>)
            if (dive is Map<String, dynamic> && dive['id'] is int)
              GarminDive.fromJson(dive),
        ];
      }
    } on Object {
      // None yet, or damaged: none.
    }
    return const [];
  }

  /// [dives] remembered as Garmin's list, with how far back the user
  /// fetches ([period]).
  void setGarminList(List<GarminDive> dives) => _writeJson(_garminListFile, {
    'period': garminPeriod.name,
    'dives': [for (final dive in dives) dive.toJson()],
  });

  /// How far back "Fetch from Garmin" goes, as the user chose last.
  GarminPeriod get garminPeriod {
    try {
      final json = jsonDecode(_garminListFile.readAsStringSync());
      if (json is Map<String, dynamic>) {
        return GarminPeriod.named(json['period'] as String?);
      }
    } on Object {
      // Not chosen yet.
    }
    return GarminPeriod.preset;
  }

  set garminPeriod(GarminPeriod period) {
    final dives = garminList();
    _writeJson(_garminListFile, {
      'period': period.name,
      'dives': [for (final dive in dives) dive.toJson()],
    });
  }

  void _writeJson(File file, Object json) {
    try {
      folder.createSync(recursive: true);
      File('${file.path}.new')
        ..writeAsStringSync(jsonEncode(json), flush: true)
        ..renameSync(file.path);
    } on FileSystemException {
      return;
    }
  }

  List<String> _unzip(String path) => _unzipped(File(path).readAsBytesSync());

  List<String> _unzipped(List<int> bytes) {
    if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
      throw const FormatException('not a zip file');
    }
    final kept = <String>[];
    for (final entry in ZipDecoder().decodeBytes(bytes).files) {
      final name = p.posix.basename(entry.name.replaceAll(r'\', '/'));
      if (!entry.isFile || name.isEmpty || name.startsWith('.')) {
        continue;
      }
      final content = entry.content;
      if (isLogFile(name, content)) {
        kept.add(_keep(_logName(name, content), content));
      }
    }
    return kept;
  }

  // A FIT log under another name ("Dive.bin" from Chrome on Android) kept
  // as "Dive.fit" (spec §10.90).
  // "Dive.fit.bin" as "Dive.fit".
  static String _logName(String name, List<int> bytes) {
    if (pySuffix(name).toLowerCase() == '.fit' || !isFitHeader(bytes)) {
      return name;
    }
    final stem = p.withoutExtension(name);
    return pySuffix(stem).toLowerCase() == '.fit' ? stem : '$stem.fit';
  }

  String _keep(String name, List<int> bytes) {
    final target = p.join(folder.path, name);
    final fresh = File('$target.new')..writeAsBytesSync(bytes, flush: true);
    fresh.renameSync(target);
    return name;
  }

  /// The kept log [name] removed; false when there was none.
  bool remove(String name) {
    final file = File(p.join(folder.path, p.basename(name)));
    if (!file.existsSync()) {
      return false;
    }
    file.deleteSync();
    return true;
  }

  /// Every kept log removed (owner, 2026-11-30, spec §10.139), with what
  /// remembers them: the logs' index, Garmin's list of fetched dives (so
  /// that a fetch takes them again; the period chosen stays) and the
  /// newest dive taken from each dive computer (so that a download takes
  /// them again). The settings stay: the Garmin key, the tank sensors'
  /// names, the order of computers and the dives chosen by hand. Only
  /// this folder: a desktop's own dive-logs folder is never touched.
  /// Gives how many logs were removed; a file that cannot be removed
  /// throws, the ones before it gone.
  int removeAll() {
    final logs = files();
    for (final path in logs) {
      File(path).deleteSync();
    }
    if (_garminListFile.existsSync()) {
      setGarminList(const []);
    }
    for (final name in [logIndexFile, diveComputersFile]) {
      final file = File(p.join(folder.path, name));
      if (file.existsSync()) {
        file.deleteSync();
      }
    }
    return logs.length;
  }
}
