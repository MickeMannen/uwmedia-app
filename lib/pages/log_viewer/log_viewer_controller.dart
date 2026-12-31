/// The Log Viewer page's state (Python `backends/log_viewer_backend.py`'s
/// `LogViewerBackend`): a working list of dives from the logs opened, the
/// one selected with its details and samples table, and the two tools for
/// Garmin FIT logs, Adjust time and Merge, which save a new file and add
/// it to the list. The logs themselves are never changed.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/dive_index.dart';
import 'package:uwmedia_app/core/pages/log_viewer.dart';
import 'package:uwmedia_app/core/pages/log_viewer_tools.dart' as tools;
import 'package:uwmedia_app/core/parsers/fit_merge.dart';
import 'package:uwmedia_app/core/parsers/fit_time.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/core/parsers/xml_merge.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/core/util/py_strftime.dart';
import 'package:uwmedia_app/engine/dive_cache.dart';
import 'package:uwmedia_app/engine/dive_library.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/log_index.dart';

/// Reads the logs at the paths in full (a test's own way to the dives).
typedef LogReader = Future<LogRead> Function(
  List<String> paths,
  TankConfig tanks,
);

/// The dives of the logs at the paths, without their samples, and a
/// warning per file that gave none.
typedef LogListing = ({List<DiveEntry> dives, List<String> warnings});

/// Lists the logs at the paths; by default from the logs' index (spec
/// §10.132).
typedef LogLister = Future<LogListing> Function(
  List<String> paths,
  TankConfig tanks,
);

/// One dive of the list read in full; `null` when its log is gone or no
/// longer holds it.
/// A dive the loader holds already comes back at once.
typedef DiveLoader = FutureOr<Dive?> Function(DiveEntry dive, TankConfig tanks);

/// A Save As dialog: where to save, starting at [suggested]; `null` when
/// cancelled.
typedef SaveDialog = Future<String?> Function(String suggested, String title);

// Through the app's cache: a log another page has read, or this one
// before, is not parsed again (spec §10.106).
Future<LogRead> _readCached(List<String> paths, TankConfig tanks) =>
    diveCache.read(paths, tanks);

// The list from the logs' index, a folder's at a time: a log is parsed
// once, and only its dives' times, depths and computers are held
// (spec §10.132). The app's own folder keeps its index in itself; any
// other in the app's cache.
Future<LogListing> _listIndexed(List<String> paths, TankConfig tanks) async {
  final byFolder = <String, List<String>>{};
  for (final path in paths) {
    (byFolder[p.dirname(path)] ??= []).add(path);
  }
  final dives = <DiveEntry>[];
  final warnings = <String>[];
  for (final MapEntry(key: folder, value: files) in byFolder.entries) {
    final index = File(p.join(folder, logIndexFile)).existsSync()
        ? LogIndex.inFolder(folder)
        : LogIndex.cached(folder);
    final entries = await indexLogsOffThread(files, tanks, index);
    final times = diveTimesIn(folder);
    for (final path in files) {
      final entry = entries[path]!;
      dives.addAll(entryDives(path, entry, times));
      if (entry['warning'] case final String warning) {
        warnings.add(warning);
      }
    }
  }
  return (dives: dives, warnings: warnings);
}

Future<Dive?> _loadCached(DiveEntry dive, TankConfig tanks) =>
    DiveLibrary(DiveIndex(), tanks).load(dive);

class LogViewerController extends ChangeNotifier {
  /// With [reader], the logs are read in full by it (a test's); without,
  /// the list comes from the logs' index and a dive is read when it is
  /// selected.
  LogViewerController({
    required this.config,
    required this.home,
    LogReader? reader,
  }) : _reader = reader {
    if (reader == null) {
      _lister = _listIndexed;
      _loader = _loadCached;
    } else {
      _lister = (paths, tanks) async {
        final read = await reader(paths, tanks);
        final seen = <String, int>{};
        final dives = <DiveEntry>[];
        for (final dive in read.dives) {
          final path = dive.logPath ?? dive.logFilename ?? '';
          final at = seen.update(path, (n) => n + 1, ifAbsent: () => 0);
          final entry = DiveEntry.of(dive, path: path, at: at);
          _held[(path, entry.start)] = dive;
          dives.add(entry);
        }
        return (dives: dives, warnings: read.warnings);
      };
      _loader = (dive, tanks) => _held[(dive.path, dive.start)];
    }
  }

  final ConfigStore config;
  final String home;
  final LogReader? _reader;
  late final LogLister _lister;
  late final DiveLoader _loader;
  final Map<(String, DateTime), Dive> _held = {};

  /// The way logs are read in full: the given reader, else the app's
  /// cache.
  LogReader get reader => _reader ?? _readCached;

  List<DiveEntry> _dives = [];
  // The selected dive read in full, and the reads of it that go on.
  Dive? _full;
  int _loads = 0;
  List<DiveRow> _rows = [];
  List<String> _files = [];
  List<String> _warnings = [];
  String _message = '';
  bool _busy = false;
  int _current = -1;
  DiveDetails? _selected;
  List<SampleRow> _allRows = [];
  String _filter = '';
  bool _disposed = false;
  // Worked out when the selection or the list changes (they look at the
  // disk), not on every rebuild.
  bool _canAdjust = false;
  List<DiveEntry> _mergeWith = const [];

  List<DiveRow> get rows => _rows;
  int get diveCount => _dives.length;
  List<String> get files => _files;
  List<String> get warnings => _warnings;
  String get message => _message;
  bool get busy => _busy;
  int get currentRow => _current;

  /// The selected dive's details, `null` when none is selected.
  DiveDetails? get selected => _selected;

  /// The unit system the settings name now.
  UnitSystem get units => normalizeUnits(config.settings()['units']);

  /// The folder the dialogs open in: the last one used, else Downloads,
  /// else Documents, else home.
  String get dialogFolder {
    final documents = p.join(home, 'Documents');
    return config.dialogDirFor(
      lastFolderField,
      home: Directory(documents).existsSync() ? documents : home,
      start: StartFolder.downloads,
    );
  }

  void _rememberFolder(String folder) {
    try {
      config.rememberDialogDir(lastFolderField, folder);
    } on FileSystemException {
      // The config folder cannot be written: only not kept.
    }
  }

  void _setMessage(String text) {
    _message = text;
    notifyListeners();
  }

  // -- opening -------------------------------------------------------------

  /// The logs of a folder picked in the dialog. Without [remember] the
  /// dialogs' folder is left as it was (the app's own folder of logs).
  /// With [only] they take the list's place instead of being added to it
  /// (the Log Viewer: owner on the Mac, 2026-12-27; spec §10.278).
  Future<void> addFolder(
    String folder, {
    bool remember = true,
    bool only = false,
  }) async {
    if (remember) {
      _rememberFolder(folder);
    }
    List<String> found;
    try {
      found = logFilesIn(folder);
    } on FileSystemException catch (e) {
      _setMessage('Cannot read ${p.basename(folder)}: ${e.message}');
      return;
    }
    if (found.isEmpty) {
      _setMessage('No dive logs in ${p.basename(folder)}.');
      return;
    }
    await _read(found, only: only);
  }

  /// Log files picked in the dialog; with [only] as [addFolder]'s.
  Future<void> addFiles(List<String> paths, {bool only = false}) async {
    if (paths.isNotEmpty) {
      _rememberFolder(p.dirname(paths.first));
      await _read(paths, only: only);
    }
  }

  /// What the last read said of itself ("Added 3 dives."): [message]
  /// while nothing else has been said since.
  String get readSummary => _readSummary;
  String _readSummary = '';

  Future<void> _read(List<String> paths, {bool only = false}) async {
    if (_busy || _disposed) {
      return;
    }
    _busy = true;
    _setMessage(
      'Reading ${paths.length} file${paths.length != 1 ? 's' : ''}...',
    );
    LogListing read;
    try {
      read = await _lister(paths, config.tankConfig().tanks);
    } on Object catch (e) {
      read = (dives: const [], warnings: ['Could not read the logs: $e']);
    }
    if (!_disposed) {
      _applyRead(read, only: only);
    }
  }

  void _applyRead(LogListing read, {bool only = false}) {
    bool same(DiveEntry a, DiveEntry b) =>
        a.path == b.path && a.start == b.start;
    var current = _current >= 0 ? _dives[_current] : null;
    if (only) {
      // The dive selected stays so where the new list has it too.
      final was = current;
      _dives = [];
      _warnings = [];
      current = null;
      if (was != null) {
        for (final dive in read.dives) {
          if (same(dive, was)) {
            current = dive;
            break;
          }
        }
      }
    }
    final added = [
      for (final dive in read.dives)
        if (!_dives.any((known) => same(known, dive))) dive,
    ];
    final skipped = read.dives.length - added.length;
    // Newest first (spec §10.158; Python had the earliest first), the
    // list's order between equals.
    final all = [..._dives, ...added];
    final order = [for (var i = 0; i < all.length; i++) i]
      ..sort((a, b) {
        final byStart = all[b].start.compareTo(all[a].start);
        return byStart != 0 ? byStart : a.compareTo(b);
      });
    _dives = [for (final i in order) all[i]];
    _refreshRows();
    _warnings = [..._warnings, ...read.warnings];

    if (current != null) {
      _setCurrent(_rowOf(current));
    } else if (added.isNotEmpty) {
      _setCurrent(added.map(_rowOf).reduce((a, b) => a < b ? a : b));
    } else if (only) {
      _setCurrent(-1);
    }
    final parts = [
      'Added ${added.length} dive${added.length != 1 ? 's' : ''}',
      if (skipped > 0) '$skipped already in the list',
    ];
    _busy = false;
    _readSummary = '${parts.join(', ')}.';
    _setMessage(_readSummary);
  }

  // By identity: the same dive read from two files is two dives.
  int _rowOf(DiveEntry dive) => _dives.indexWhere((d) => identical(d, dive));

  void _refreshRows() {
    final system = units;
    _rows = [for (final dive in _dives) diveRowOf(dive, system)];
    _files = {
      for (final dive in _dives)
        if (dive.logFilename.isNotEmpty) dive.logFilename,
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  // -- selection -----------------------------------------------------------

  void select(int row) {
    if (row >= 0 && row < _dives.length && row != _current) {
      _setCurrent(row);
    }
  }

  // The dive of [row] selected: its log read in full (through the app's
  // cache), then its details and samples shown.
  void _setCurrent(int row) {
    _current = row;
    _filter = '';
    final ticket = ++_loads;
    _loading = false;
    if (row < 0) {
      _full = null;
      _showFull();
      return;
    }
    final entry = _dives[row];
    final loaded = _loader(entry, config.tankConfig().tanks);
    if (loaded is! Future<Dive?>) {
      _full = loaded;
      _showFull();
      return;
    }
    // Until it is read, nothing of another dive is shown.
    _loading = true;
    _full = null;
    _selected = null;
    _allRows = [];
    notifyListeners();
    unawaited(
      loaded.then(
        (dive) {
          if (_disposed || ticket != _loads) {
            return;
          }
          _loading = false;
          _full = dive;
          if (dive == null) {
            _message = 'Could not read ${entry.logFilename} again.';
          }
          _showFull();
        },
        onError: (Object e) {
          if (_disposed || ticket != _loads) {
            return;
          }
          _loading = false;
          _full = null;
          _message = 'Could not read ${entry.logFilename}: $e';
          _showFull();
        },
      ),
    );
  }

  /// The selected dive is still being read.
  bool get loadingDive => _loading;
  bool _loading = false;

  void _showFull() {
    final dive = _full;
    if (dive == null) {
      _selected = null;
      _allRows = [];
    } else {
      final reverse = {
        for (final MapEntry(:key, :value)
            in config.tankConfig().tanks.tanks.entries)
          value: key,
      };
      final system = units;
      _selected = diveDetails(dive, reverse, system);
      _allRows = sampleRows(dive, reverse, system);
    }
    final entry = _selectedEntry;
    _canAdjust = dive != null && entry != null && _isFitFile(entry);
    _mergeWith = dive != null && entry != null && _canMergeFrom(entry)
        ? _mergeCandidates(entry)
        : const [];
    notifyListeners();
  }

  // The formats a merge writes (spec §10.266): Garmin FIT, UDDF and
  // Subsurface XML, each into its own.
  static const _mergeFormats = {'fit', ...xmlMergeFormats};

  static bool _canMergeFrom(DiveEntry dive) =>
      _mergeFormats.contains(dive.logFormat) &&
      dive.path.isNotEmpty &&
      File(dive.path).existsSync();

  /// The selected dive's log format, as the Merge dialog names it.
  String get mergeFormat => _selectedEntry?.logFormat ?? '';

  // The dives of the list in the selected one's format that start after
  // [dive] ends, within the merge's limit, by start
  // (tools.mergeCandidates on the list's dives).
  List<DiveEntry> _mergeCandidates(DiveEntry dive) {
    final found = <DiveEntry>[];
    for (final other in _dives) {
      if (identical(other, dive) ||
          other.logFormat != dive.logFormat ||
          other.path.isEmpty ||
          other.path == dive.path ||
          // A dive split in two is one computer's (spec §10.264): with two
          // computers, the other's next dive is not offered.
          other.device != dive.device ||
          !File(other.path).existsSync()) {
        continue;
      }
      final gap = other.start.difference(dive.end).inMicroseconds / 1e6;
      if (gap > 0 && gap <= maxMergeGapSeconds) {
        found.add(other);
      }
    }
    final order = [for (var i = 0; i < found.length; i++) i]
      ..sort((a, b) {
        final byStart = found[a].start.compareTo(found[b].start);
        return byStart != 0 ? byStart : a.compareTo(b);
      });
    return [for (final i in order) found[i]];
  }

  /// Takes the selected dive off the list; the file is not touched.
  void removeSelected() {
    final row = _current;
    if (row < 0 || row >= _dives.length) {
      return;
    }
    _dives = [..._dives]..removeAt(row);
    _refreshRows();
    _setCurrent(row < _dives.length ? row : _dives.length - 1);
    _setMessage('Removed 1 dive from the list.');
  }

  void clear() {
    _dives = [];
    _rows = [];
    _files = [];
    _warnings = [];
    _setCurrent(-1);
    _setMessage('');
  }

  /// The unit system changed: the list, the details and the table follow.
  void unitsChanged() {
    _refreshRows();
    _showFull();
  }

  // -- samples table -------------------------------------------------------

  List<String> get tableHeadings => tableHeaders(units);

  String get filterText => _filter;

  set filterText(String value) {
    if (value != _filter) {
      _filter = value;
      notifyListeners();
    }
  }

  /// The table's lines that the filter keeps, a text per column.
  List<List<String>> get tableRows => [
    for (final row in filterSampleRows(_allRows, _filter))
      [for (final key in tableColumns) row[key] ?? ''],
  ];

  // -- Adjust time (Garmin FIT) ----------------------------------------------

  DiveEntry? get _selectedEntry =>
      _current >= 0 && _current < _dives.length ? _dives[_current] : null;

  Dive? get _selectedDive => _selectedEntry == null ? null : _full;

  static bool _isFitFile(DiveEntry dive) =>
      dive.logFormat == 'fit' &&
      dive.path.isNotEmpty &&
      File(dive.path).existsSync();

  bool get canAdjustTime => _canAdjust;

  /// The selected dive's start as the dialog shows it.
  String get adjustStartText {
    final dive = _selectedDive;
    return dive == null ? '' : pyStrftime(dive.startTime, '%Y-%m-%d %H:%M:%S');
  }

  /// The selected FIT dive's UTC offset as the dialog shows it.
  String get adjustOffsetText {
    if (!canAdjustTime) {
      return '';
    }
    try {
      final time = fitActivityTime(
        File(_selectedDive!.logPath!).readAsBytesSync(),
      );
      return tools.formatUtcOffset(time.utcOffsetMinutes ?? 0);
    } on Object {
      // A file that cannot be read, or a FIT the reader stumbles on.
      return '';
    }
  }

  static String _withFit(String path) =>
      p.extension(path).toLowerCase() == '.fit' ? path : '$path.fit';

  static bool _sameFile(String a, String b) {
    try {
      return File(a).absolute.resolveSymbolicLinksSync() ==
          File(b).absolute.resolveSymbolicLinksSync();
    } on FileSystemException {
      return p.equals(p.absolute(a), p.absolute(b));
    }
  }

  /// The Adjust time dialog's Save: asks where to save, writes the copy
  /// and adds it to the list. An error for the dialog, or '' (also when
  /// the save was cancelled).
  Future<String> adjustTime(
    String startText,
    String offsetText,
    SaveDialog save,
  ) async {
    if (!canAdjustTime) {
      return 'Only Garmin FIT logs can be adjusted';
    }
    final DateTime localStart;
    try {
      localStart = tools.parseLocalStart(startText);
    } on FormatException {
      return "Enter the start as YYYY-MM-DD HH:MM:SS (the dive site's local "
          'time)';
    }
    final int offset;
    try {
      offset = tools.parseUtcOffset(offsetText);
    } on FormatException {
      return 'Enter the time zone as a UTC offset, e.g. +07:00 or -05:30';
    }
    final source = _selectedDive!.logPath!;
    final picked = await save(
      tools.adjustedName(source),
      'Save the adjusted log',
    );
    if (picked == null || picked.isEmpty) {
      return '';
    }
    final target = _withFit(picked);
    if (_sameFile(target, source)) {
      return 'Save the adjusted log under a new name; the original is kept '
          'as it is';
    }
    try {
      final adjusted = adjustFitTime(
        File(source).readAsBytesSync(),
        localStart,
        offset,
      ).bytes;
      File(target).writeAsBytesSync(adjusted, flush: true);
    } on Object catch (e) {
      return 'Could not save the adjusted log: ${_reason(e)}';
    }
    _rememberFolder(p.dirname(target));
    await _read([target]);
    return '';
  }

  // -- Merge dives (Garmin FIT) ------------------------------------------------

  List<DiveEntry> _candidates() => _mergeWith;

  /// A FIT dive is selected and a later FIT dive in the list starts within
  /// the merge's limit after it ends.
  bool get canMerge => _candidates().isNotEmpty;

  /// The dives the selected one can be merged with, as the dialog lists
  /// them.
  List<String> get mergeCandidateLabels {
    final dive = _selectedEntry!;
    return [
      for (final other in _candidates())
        '${pyStrftime(other.start, '%H:%M')} · ${other.logFilename} '
            '(${(other.start.difference(dive.end).inSeconds / 60).floor()} '
            'min after this dive)',
    ];
  }

  /// The Merge dialog's Save: joins the selected dive with the
  /// [candidate]th of [mergeCandidateLabels] into a new file and adds it
  /// to the list. [closeGap] moves the second dive back to follow the
  /// first; otherwise the real times are kept. An error for the dialog,
  /// or ''.
  Future<String> mergeDives(
    int candidate,
    bool closeGap,
    SaveDialog save,
  ) async {
    final candidates = _candidates();
    if (candidates.isEmpty) {
      return 'Select a dive that another dive of the same computer and log '
          'format follows within 2 hours';
    }
    if (candidate < 0 || candidate >= candidates.length) {
      return 'Pick the dive to merge with';
    }
    final firstEntry = _selectedEntry!;
    final secondEntry = candidates[candidate];
    final first = firstEntry.path;
    final second = secondEntry.path;
    final picked = await save(tools.mergedName(first), 'Save the merged dive');
    if (picked == null || picked.isEmpty) {
      return '';
    }
    final target = _withExtensionOf(picked, first);
    if (_sameFile(target, first) || _sameFile(target, second)) {
      return 'Save the merged dive under a new name; the original logs are '
          'kept as they are';
    }
    final failed = _writeMerged(target, firstEntry, secondEntry, closeGap);
    if (failed.isNotEmpty) {
      return failed;
    }
    _rememberFolder(p.dirname(target));
    await _read([target]);
    return '';
  }

  /// The merge on a phone (spec §10.264): the merged log is kept in
  /// [folder], the app's own, under a new name, and its two logs, when
  /// they are kept there, stay but are no longer listed. The list is not
  /// read again here: the kept logs changed, and the page reads them.
  /// The merged log's file name, or an error for the dialog.
  ({String name, String error}) mergeIntoKept(
    int candidate,
    bool closeGap,
    String folder,
  ) {
    final candidates = _candidates();
    if (candidates.isEmpty || candidate < 0 || candidate >= candidates.length) {
      return (name: '', error: 'Pick the dive to merge with');
    }
    final firstEntry = _selectedEntry!;
    final secondEntry = candidates[candidate];
    final first = firstEntry.path;
    final second = secondEntry.path;
    final suggested = _withExtensionOf(
      p.join(folder, p.basename(tools.mergedName(first))),
      first,
    );
    var target = suggested;
    for (var n = 2; File(target).existsSync(); n++) {
      target = p.join(
        folder,
        '${p.basenameWithoutExtension(suggested)} $n'
        '${p.extension(suggested)}',
      );
    }
    final failed = _writeMerged(target, firstEntry, secondEntry, closeGap);
    if (failed.isNotEmpty) {
      return (name: '', error: failed);
    }
    // A log kept in the folder that holds that dive alone is no longer
    // listed; one with other dives too (a Subsurface log of many) stays.
    final from = [
      for (final path in [first, second])
        if (p.equals(p.dirname(path), folder) &&
            _dives.where((dive) => dive.path == path).length == 1)
          p.basename(path),
    ];
    try {
      recordMerged(folder, p.basename(target), from);
    } on FileSystemException catch (e) {
      // The merged log is kept; its two logs stay listed beside it.
      _setMessage('The merged dive is kept, but: ${e.message}');
    }
    return (name: p.basename(target), error: '');
  }

  // [path] with the extension of [like] (a name typed without one).
  static String _withExtensionOf(String path, String like) {
    final extension = p.extension(like);
    return extension.isEmpty ||
            p.extension(path).toLowerCase() == extension.toLowerCase()
        ? path
        : '$path$extension';
  }

  // The two dives' logs merged into [target], in their format; an error,
  // or ''.
  String _writeMerged(
    String target,
    DiveEntry first,
    DiveEntry second,
    bool closeGap,
  ) {
    try {
      final firstBytes = File(first.path).readAsBytesSync();
      final secondBytes = File(second.path).readAsBytesSync();
      if (first.logFormat == 'fit') {
        final merged = mergeFitDives(
          firstBytes,
          secondBytes,
          closeGap: closeGap,
          firstName: p.basename(first.path),
          secondName: p.basename(second.path),
        );
        File(target).writeAsBytesSync(merged.bytes, flush: true);
        return '';
      }
      // The dive in its log by its start as the log has it, not as set by
      // hand (spec §10.153).
      DateTime logged(DiveEntry entry, Uint8List bytes) {
        final dives = parseLogFile(entry.path, bytes);
        if (dives == null || entry.at >= dives.length) {
          throw const FormatException('The dive is no longer in its log');
        }
        return dives[entry.at].startTime;
      }

      final text = mergeXmlDives(
        first.logFormat!,
        (bytes: firstBytes, start: logged(first, firstBytes)),
        (bytes: secondBytes, start: logged(second, secondBytes)),
        closeGap: closeGap,
      );
      File(target).writeAsStringSync(text, flush: true);
    } on Object catch (e) {
      return 'Could not merge the dives: ${_reason(e)}';
    }
    return '';
  }

  /// Selects the first dive of the log [name] in the list, if it is there.
  void showLog(String name) {
    final row = _dives.indexWhere((dive) => dive.logFilename == name);
    if (row >= 0) {
      _setCurrent(row);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }
}

String _reason(Object e) => switch (e) {
  FormatException(:final message) => message,
  FileSystemException(:final message) => message,
  _ => '$e',
};
