/// What each log of a folder holds, remembered (spec §10.132): every
/// dive's start, end, depth and computer, without its samples. A log is
/// parsed once, and again only when its file changes; the logs not yet
/// known are parsed on other isolates, several at once.
///
/// The Dive Logs page lists the dives from it, and the pages that match
/// photos and videos to dives find the dive from it and read only that
/// log in full (`dive_library.dart`).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/model/dive_index.dart';
import 'package:uwmedia_app/core/model/dive_times.dart';
import 'package:uwmedia_app/core/parsers/fit_reader.dart';
import 'package:uwmedia_app/core/parsers/garmin.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/engine/log_files.dart';

/// The file in the app's logs folder that remembers each log's dives
/// (hidden, so that it is no log itself), and the version of what it
/// holds.
const logIndexFile = '.dive_index.json';
const logIndexVersion = 6;

/// Where the indexes of folders that are not the app's own are kept (the
/// user's logs folder is not written to): set when the app starts, from
/// its cache folder. Without it such a folder's logs are parsed once a
/// session.
Directory? logIndexCache;

// The indexes of folders with no file to be kept in, for the session.
final Map<String, Map<String, dynamic>> _held = {};

/// Where one folder's index is kept.
class LogIndex {
  /// In the folder itself: the app's own logs folder.
  LogIndex.inFolder(this.folder) : file = File(p.join(folder, logIndexFile));

  /// In the app's cache ([logIndexCache]): any other folder.
  LogIndex.cached(this.folder)
    : file = logIndexCache == null
          ? null
          : File(p.join(logIndexCache!.path, '${_nameOf(folder)}.json'));

  // A file name for a folder: its own name, and its whole path as a
  // number (FNV-1a) that keeps two folders of one name apart.
  static String _nameOf(String folder) {
    final whole = p.normalize(p.absolute(folder));
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(whole)) {
      hash = ((hash ^ byte) * 0x100000001b3) & 0x7fffffffffffffff;
    }
    final name = p.basename(whole).replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');
    return '${name}_${hash.toRadixString(16)}';
  }

  final String folder;
  final File? file;

  /// The entries by the logs' names; none when there is no index yet, or
  /// it is damaged or of another version.
  Map<String, dynamic> read() {
    final file = this.file;
    if (file == null) {
      return _held[folder] ?? {};
    }
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json is Map<String, dynamic> &&
          json['version'] == logIndexVersion &&
          json['logs'] is Map<String, dynamic>) {
        return json['logs'] as Map<String, dynamic>;
      }
    } on Object {
      // None yet, or damaged: every log is read.
    }
    return {};
  }

  /// Remembering is a help only: where it cannot be written, the logs
  /// are read each time.
  void write(Map<String, dynamic> logs) {
    final file = this.file;
    if (file == null) {
      _held[folder] = logs;
      return;
    }
    try {
      file.parent.createSync(recursive: true);
      File('${file.path}.new')
        ..writeAsStringSync(
          jsonEncode({'version': logIndexVersion, 'logs': logs}),
          flush: true,
        )
        ..renameSync(file.path);
    } on FileSystemException {
      return;
    }
  }
}

/// What the index remembers of the log at [path], without the file's
/// size and time: its dives; `warning` when it gave none, as
/// [logReadOf] says it; `raw` when it could not be read (the error as
/// it stands; such an entry is not kept, the file may only have been
/// busy).
Map<String, dynamic> logIndexEntry(String path, TankConfig tanks) {
  final file = parseLogFileAt(path, tanks, asLogged: true);
  final dives = file.dives ?? const [];
  // A FIT log says the tank sensors it heard (the tank names' list, spec
  // §10.104).
  List<String>? serials;
  if (dives.isNotEmpty && dives.first.logFormat == 'fit') {
    try {
      final bytes = File(path).readAsBytesSync();
      serials = uniqueTankSerials(readFitMessages(bytes));
    } on Object {
      // Nothing more said of it.
    }
  }
  return {
    'dives': [
      for (final dive in dives)
        {
          'start': formatNaive(dive.startTime),
          'end': formatNaive(dive.endTime),
          'seconds': dive.duration,
          'max_depth': dive.maxDepth,
          'device': dive.device ?? '',
          'format': dive.logFormat,
          'maker': dive.manufactor,
          'samples': dive.waypoints.length,
        },
    ],
    'tanks': ?serials,
    // Whether a page lists it: told once, so that the files need not be
    // opened again to know it.
    'log': isLogFileAt(path),
    'warning': ?logReadOf([path], [file]).warnings.firstOrNull,
    'raw': ?file.raw,
  };
}

/// The dives of the log at [path] as its index [entry] has them, each at
/// the start set by hand in [times] (the index keeps the computer's).
List<DiveEntry> entryDives(
  String path,
  Map<String, dynamic> entry, [
  DiveTimes times = const DiveTimes(),
]) {
  final name = p.basename(path);
  return [
    for (final (i, dive) in (entry['dives'] as List<dynamic>).indexed)
      _entryDive(path, i, dive as Map<String, dynamic>, times, name),
  ];
}

DiveEntry _entryDive(
  String path,
  int i,
  Map<String, dynamic> dive,
  DiveTimes times,
  String name,
) {
  final logged = parseNaive(dive['start'] as String);
  final shift = times.shiftOf(name, logged);
  return DiveEntry(
    path: path,
    at: i,
    start: logged.add(shift),
    end: parseNaive(dive['end'] as String).add(shift),
    samples: dive['samples'] as int,
    logFormat: dive['format'] as String?,
    manufactor: dive['maker'] as String?,
    device: (dive['device'] as String).isEmpty
        ? null
        : dive['device'] as String,
    maxDepth: (dive['max_depth'] as num?)?.toDouble(),
  );
}

/// Told as the logs not yet known are parsed: how many are done, of how
/// many.
typedef IndexProgress = void Function(int done, int total);

/// How many logs are parsed between two writes of the index, per
/// isolate: a first read that is closed goes on from there.
const _round = 25;

/// The index entries of the logs at [paths] (all in the index's folder),
/// by path: from the index where the file is as it was, parsed
/// otherwise, here and now.
Map<String, Map<String, dynamic>> indexLogs(
  List<String> paths,
  TankConfig tanks,
  LogIndex index,
) {
  final work = _Work(paths, index);
  for (final path in work.missing) {
    work.take(path, logIndexEntry(path, tanks));
  }
  work.write();
  return work.entries;
}

/// [indexLogs] with the logs not yet known parsed on other isolates,
/// [workers] at once, and the index written as they come.
Future<Map<String, Map<String, dynamic>>> indexLogsOffThread(
  List<String> paths,
  TankConfig tanks,
  LogIndex index, {
  int? workers,
  IndexProgress? onProgress,
  Map<String, dynamic>? known,
}) async {
  final work = _Work(paths, index, known);
  final missing = work.missing;
  final shares = math.min(
    workers ?? math.max(1, math.min(4, Platform.numberOfProcessors - 1)),
    missing.length,
  );
  var done = 0;
  if (missing.isNotEmpty) {
    // How many there are to read, before the first is read.
    onProgress?.call(0, missing.length);
  }
  for (var from = 0; from < missing.length; from += shares * _round) {
    final round = missing.sublist(
      from,
      math.min(missing.length, from + shares * _round),
    );
    final parsed = await Future.wait([
      for (var share = 0; share < shares; share++)
        _parseOnIsolate([
          for (var i = share; i < round.length; i += shares) round[i],
        ], tanks),
    ]);
    for (final (share, entries) in parsed.indexed) {
      for (final (n, entry) in entries.indexed) {
        work.take(round[share + n * shares], entry);
      }
    }
    done += round.length;
    work.write();
    onProgress?.call(done, missing.length);
  }
  work.write();
  return work.entries;
}

/// The files of a folder and their index entries, by path.
typedef FolderLogs = ({
  List<String> paths,
  Map<String, Map<String, dynamic>> entries,
});

/// The files of [folder] with their index entries, brought up to date
/// off the calling isolate (the listing, the look at each file and the
/// index's reading too: a diver's thousands of logs are not looked at on
/// the isolate that draws). The log files by name whatever the case
/// ([logFilesIn]) with [logsOnly], as a page lists them; otherwise every
/// file but the hidden ones by path, as a run takes them. A folder that
/// is not there has none.
Future<FolderLogs> indexFolder(
  String folder,
  TankConfig tanks,
  LogIndex index, {
  bool logsOnly = false,
  int? workers,
  IndexProgress? onProgress,
}) async {
  // One read of a folder at a time: a page that asks while another reads
  // is told the same progress and waits for it, then finds the logs
  // known (two pages opened during a first read parsed everything twice).
  final key = index.file?.path ?? folder;
  for (var running = _reading[key]; running != null; running = _reading[key]) {
    if (onProgress != null) {
      running.listeners.add(onProgress);
      if (running.total > 0) {
        onProgress(running.done, running.total);
      }
    }
    try {
      await running.result;
    } on Object {
      // Its own reader is told; this one tries for itself.
    } finally {
      running.listeners.remove(onProgress);
    }
  }
  final running = _Reading();
  _reading[key] = running;
  if (onProgress != null) {
    running.listeners.add(onProgress);
  }
  try {
    final read = _indexFolderOnce(
      folder,
      tanks,
      index,
      logsOnly,
      workers,
      running.tell,
    );
    running.result = read;
    return await read;
  } finally {
    if (identical(_reading[key], running)) {
      _reading.remove(key);
    }
  }
}

// The reads going on, by the index they bring up to date.
final Map<String, _Reading> _reading = {};

class _Reading {
  final List<IndexProgress> listeners = [];
  late Future<FolderLogs> result;
  int done = 0;
  int total = 0;

  void tell(int done, int total) {
    this.done = done;
    this.total = total;
    for (final listener in [...listeners]) {
      listener(done, total);
    }
  }
}

Future<FolderLogs> _indexFolderOnce(
  String folder,
  TankConfig tanks,
  LogIndex index,
  bool logsOnly,
  int? workers,
  IndexProgress onProgress,
) async {
  if (index.file == null) {
    // Held in this isolate's memory: brought up to date here.
    return _indexFolder(folder, tanks, index, logsOnly, workers, onProgress);
  }
  final port = ReceivePort();
  port.listen((message) {
    final [done, total] = message as List<Object?>;
    onProgress(done! as int, total! as int);
  });
  try {
    return await _indexFolderOnIsolate(
      folder,
      tanks,
      index,
      logsOnly,
      workers,
      port.sendPort,
    );
  } finally {
    port.close();
  }
}

// Top-level, so that the closure sent to the isolate holds what it is
// given only (not the port that listens).
Future<FolderLogs> _indexFolderOnIsolate(
  String folder,
  TankConfig tanks,
  LogIndex index,
  bool logsOnly,
  int? workers,
  SendPort? progress,
) => Isolate.run(
  () => _indexFolder(
    folder,
    tanks,
    index,
    logsOnly,
    workers,
    progress == null ? null : (done, total) => progress.send([done, total]),
  ),
);

Future<FolderLogs> _indexFolder(
  String folder,
  TankConfig tanks,
  LogIndex index,
  bool logsOnly,
  int? workers,
  IndexProgress? onProgress,
) async {
  if (!FileSystemEntity.isDirectorySync(folder)) {
    return (
      paths: const <String>[],
      entries: const <String, Map<String, dynamic>>{},
    );
  }
  // Not the hidden files, nor the two logs a merged one stands for
  // (spec §10.264).
  final away = mergedAwayIn(folder);
  final all = [
    for (final file in Directory(folder).listSync().whereType<File>())
      if (!p.basename(file.path).startsWith('.') &&
          !away.contains(p.basename(file.path)))
        file.path,
  ];
  final known = index.read();
  final List<String> paths;
  if (logsOnly) {
    // The logs as [logFilesIn] tells them; a file the index knows as it
    // is now is not opened for it (thousands of logs took a second).
    paths = sortLogFiles([
      for (final path in all)
        if (_knownLog(path, known[p.basename(path)]) ?? isLogFileAt(path)) path,
    ]);
  } else {
    paths = all..sort();
  }
  return (
    paths: paths,
    entries: await indexLogsOffThread(
      paths,
      tanks,
      index,
      workers: workers,
      onProgress: onProgress,
      known: known,
    ),
  );
}

// Whether the index's [entry] says the file at [path] is a log; `null`
// when it does not know (no entry, the file changed, an entry of before).
bool? _knownLog(String path, Object? entry) {
  if (entry is! Map<String, dynamic> || entry['log'] is! bool) {
    return null;
  }
  try {
    final stat = File(path).statSync();
    return entry['size'] == stat.size &&
            entry['modified'] == stat.modified.millisecondsSinceEpoch
        ? entry['log'] as bool
        : null;
  } on FileSystemException {
    return null;
  }
}

// A top-level function, so that the closure sent to the isolate holds the
// paths and the tank names only.
Future<List<Map<String, dynamic>>> _parseOnIsolate(
  List<String> paths,
  TankConfig tanks,
) => paths.isEmpty
    ? Future.value(const [])
    : Isolate.run(() => [for (final path in paths) logIndexEntry(path, tanks)]);

// One bringing up to date of an index: what is known, what is missing,
// and the writing of what changed.
class _Work {
  _Work(this.paths, this.index, [Map<String, dynamic>? given])
    : known = given ?? index.read() {
    for (final path in paths) {
      final FileStat stat = File(path).statSync();
      final mark = (stat.size, stat.modified.millisecondsSinceEpoch);
      marks[path] = mark;
      final entry = known[p.basename(path)];
      if (entry is Map<String, dynamic> &&
          entry['size'] == mark.$1 &&
          entry['modified'] == mark.$2 &&
          _whole(entry)) {
        entries[path] = entry;
      } else {
        missing.add(path);
      }
    }
    // A log that is gone, or that changed, leaves the index.
    final names = {for (final path in paths) p.basename(path)};
    _changed =
        missing.isNotEmpty ||
        known.keys.any(
          (name) =>
              !names.contains(name) &&
              !File(p.join(index.folder, name)).existsSync(),
        );
  }

  final List<String> paths;
  final LogIndex index;
  final Map<String, dynamic> known;
  final Map<String, (int, int)> marks = {};
  final Map<String, Map<String, dynamic>> entries = {};
  final List<String> missing = [];
  bool _changed = false;

  // Whether an entry read from the file is as [logIndexEntry] makes one.
  static bool _whole(Map<String, dynamic> entry) {
    final dives = entry['dives'];
    return dives is List<dynamic> &&
        dives.every(
          (dive) =>
              dive is Map<String, dynamic> &&
              dive['start'] is String &&
              dive['end'] is String &&
              dive['seconds'] is int &&
              dive['max_depth'] is num &&
              dive['device'] is String &&
              dive['samples'] is int,
        );
  }

  void take(String path, Map<String, dynamic> parsed) {
    final (size, modified) = marks[path]!;
    entries[path] = {'size': size, 'modified': modified, ...parsed};
    _changed = true;
  }

  void write() {
    if (!_changed) {
      return;
    }
    _changed = false;
    final names = {for (final path in paths) p.basename(path)};
    index.write({
      // The folder's other files that are still there (a page lists the
      // logs only, a run every file).
      for (final MapEntry(key: name, :value) in known.entries)
        if (!names.contains(name) &&
            File(p.join(index.folder, name)).existsSync())
          name: value,
      for (final MapEntry(key: path, value: entry) in entries.entries)
        if (!entry.containsKey('raw')) p.basename(path): entry,
    });
  }
}
