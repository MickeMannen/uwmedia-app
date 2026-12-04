// The dives matched to without reading every log (spec §10.132): the
// logs' index, and the library that reads only the matched log in full.
// It answers as the dives themselves did (loadDiveSources and the
// DiveManager).
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/model/dive_choice.dart';
import 'package:uwmedia_app/core/model/dive_manager.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/dive_cache.dart';
import 'package:uwmedia_app/engine/dive_library.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/log_index.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/pages/dive_logs/dive_logs_page.dart';

import '../helpers/tools.dart';
import 'dive_choice_logs_test.dart' show uddf;

void main() {
  late Directory tmp;
  late String kept;
  late String folder;

  void log(String dir, String name, String text) =>
      File(p.join(dir, name)).writeAsStringSync(text);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uwmedia_library_');
    kept = (Directory(p.join(tmp.path, 'kept'))..createSync()).path;
    folder = (Directory(p.join(tmp.path, 'my logs'))..createSync()).path;
    logIndexCache = Directory(p.join(tmp.path, 'cache'));
    // One dive on two computers, a dive of its own, and in the user's
    // folder the first dive again and another.
    log(kept, 'mk3i.uddf', uddf('2026-11-09T10:00:00', 50, 'Mk3i', 'Garmin'));
    log(kept, 'x50i.uddf', uddf('2026-11-09T10:00:40', 48, 'X50i', 'Garmin'));
    log(kept, 'alone.uddf', uddf('2026-11-10T09:00:00', 40, 'Mk3i', 'Garmin'));
    log(
      folder,
      'again.uddf',
      uddf('2026-11-09T10:00:10', 50, 'Mk3i', 'Garmin'),
    );
    log(
      folder,
      'third.uddf',
      uddf('2026-11-11T14:00:00', 30, 'Teric', 'Shearwater'),
    );
    log(folder, 'notes.txt', 'not a log');
    File(p.join(folder, '.hidden.uddf')).writeAsStringSync('x');
  });
  tearDown(() {
    logIndexCache = null;
    tmp.deleteSync(recursive: true);
  });

  final times = [
    for (var day = 9; day <= 11; day++)
      for (var hour = 8; hour <= 15; hour++)
        for (final minute in [0, 20, 40]) naive(2026, 11, day, hour, minute),
  ];

  test('the same dives and the same answers as reading every log', () async {
    for (final choice in [
      const DiveChoice(),
      const DiveChoice(prefer: ['X50i', 'Mk3i']),
      DiveChoice(
        prefer: const ['X50i'],
        use: {diveChoiceKey('mk3i.uddf', naive(2026, 11, 9, 10))},
      ),
    ]) {
      writeDiveChoice(kept, choice);
      for (final (useKept, useFolder) in [
        (true, true),
        (true, false),
        (false, true),
      ]) {
        final all = await loadDiveSources(
          TankConfig(),
          kept: useKept ? kept : null,
          folder: useFolder ? folder : null,
        );
        final manager = DiveManager()..addDives(all.dives);
        final loaded = await loadDiveLibrary(
          TankConfig(),
          kept: useKept ? kept : null,
          folder: useFolder ? folder : null,
        );
        final library = loaded.dives;
        expect(loaded.messages, all.messages);
        expect(
          [
            for (final e in library.index.dives.values)
              (e.path, e.start, e.end),
          ],
          [
            for (final d in manager.dives.values)
              (d.logPath, d.startTime, d.endTime),
          ],
        );
        for (final time in times) {
          final dive = manager.findDiveForTimestamp(time);
          final found = await library.diveAt(time);
          expect(
            found == null ? null : (found.logPath, found.startTime),
            dive == null ? null : (dive.logPath, dive.startTime),
            reason: '$time',
          );
          expect(found?.waypoints.length, dive?.waypoints.length);
        }
      }
    }
  });

  test(
    'a log that cannot be read: said as before, and tried again',
    () async {
      final locked = p.join(folder, 'third.uddf');
      Process.runSync('chmod', ['000', locked]);
      addTearDown(() => Process.runSync('chmod', ['644', locked]));
      final all = await loadDiveSources(TankConfig(), folder: folder);
      expect(all.messages.single, startsWith('Warning: third.uddf could not'));
      final seen = <(int, int)>[];
      for (var i = 0; i < 2; i++) {
        final loaded = await loadDiveLibrary(
          TankConfig(),
          folder: folder,
          onProgress: (done, total) => seen.add((done, total)),
        );
        expect(loaded.messages, all.messages);
        expect(loaded.all, hasLength(1));
      }
      // What could not be read is not remembered: it may have been busy.
      expect(seen, [(0, 3), (3, 3), (0, 1), (1, 1)]);
      Process.runSync('chmod', ['644', locked]);
      final loaded = await loadDiveLibrary(TankConfig(), folder: folder);
      expect(loaded.messages, isEmpty);
      expect(loaded.all, hasLength(2));
    },
    // Windows has no file that may not be read made this simply, and
    // root (the CI's Linux container) reads it anyway.
    skip: !canLockFiles,
  );

  test('a start set by hand (spec §10.153): the list, the matching and '
      'every read take the dive there; the log and its index stay as the '
      'computer wrote them', () async {
    final store = LogStore(Directory(kept));
    final logged = naive(2026, 11, 10, 9);
    final bytes = File(p.join(kept, 'alone.uddf')).readAsBytesSync();
    store.setDiveTime('alone.uddf', logged, const Duration(hours: -1));

    final listed = store
        .summaries(TankConfig())
        .dives
        .singleWhere((d) => d.file == 'alone.uddf');
    expect(listed.start, naive(2026, 11, 10, 8));
    expect(listed.logged, logged);
    // The log as it was, and the index with the computer's time.
    expect(File(p.join(kept, 'alone.uddf')).readAsBytesSync(), bytes);
    expect(
      File(p.join(kept, logIndexFile)).readAsStringSync(),
      contains('2026-11-10T09:00:00'),
    );

    // A run matches its files at the new time, and reads the dive there.
    final cache = DiveCache();
    Future<DiveLibrary> library() async => DiveLibrary(
      (await loadDiveLibrary(TankConfig(), kept: kept)).dives.index,
      TankConfig(),
      cache: cache,
    );
    var dive = await (await library()).diveAt(naive(2026, 11, 10, 8, 5));
    expect(dive!.logFilename, 'alone.uddf');
    expect(dive.startTime, naive(2026, 11, 10, 8));
    expect(dive.waypoints.first.timestamp.hour, 8);
    expect(await (await library()).diveAt(naive(2026, 11, 10, 9, 30)), isNull);
    // Color's read of a folder, and a read as logged.
    expect(
      loadDiveLogs(
        kept,
        TankConfig(),
      ).dives.singleWhere((d) => d.logFilename == 'alone.uddf').startTime,
      naive(2026, 11, 10, 8),
    );
    final path = p.join(kept, 'alone.uddf');
    expect(
      parseLogFileAt(
        path,
        TankConfig(),
        asLogged: true,
      ).dives!.single.startTime,
      logged,
    );

    // Put back: the cache reads the log again, at the computer's time.
    store.setDiveTime('alone.uddf', logged, Duration.zero);
    expect(store.diveTimes().isEmpty, isTrue);
    dive = await (await library()).diveAt(naive(2026, 11, 10, 9, 5));
    expect(dive!.startTime, logged);
    expect(
      store
          .summaries(TankConfig())
          .dives
          .singleWhere((d) => d.file == 'alone.uddf')
          .start,
      logged,
    );

    // The logs deleted, the time set by hand stays: a log fetched again
    // comes at it.
    store.setDiveTime('alone.uddf', logged, const Duration(hours: 1));
    store.removeAll();
    expect(store.diveTimes().shiftOf('alone.uddf', logged).inHours, 1);
  });

  test('only the matched log is read in full', () async {
    final parsed = <String>[];
    final cache = DiveCache(
      parser: (paths, tanks) async {
        parsed.addAll(paths.map(p.basename));
        return [for (final path in paths) parseLogFileAt(path, tanks)];
      },
    );
    final loaded = await loadDiveLibrary(TankConfig(), kept: kept);
    final library = DiveLibrary(loaded.dives.index, TankConfig(), cache: cache);
    expect(library.isNotEmpty, isTrue);
    expect(loaded.all, hasLength(3));
    expect(parsed, isEmpty);
    final dive = await library.diveAt(naive(2026, 11, 10, 9, 5));
    expect(dive!.logFilename, 'alone.uddf');
    expect(dive.waypoints, isNotEmpty);
    expect(await library.diveAt(naive(2026, 11, 10, 9, 30)), same(dive));
    expect(await library.diveAt(naive(2026, 11, 20)), isNull);
    expect(parsed, ['alone.uddf']);
    expect(cache.heldFiles, 1);
    // A log that is gone since: no dive, no error.
    final entry = library.find(naive(2026, 11, 9, 10, 5))!;
    File(entry.path).deleteSync();
    expect(await library.load(entry), isNull);
    expect(DiveLibrary.none().isEmpty, isTrue);
    expect(await DiveLibrary.none().diveAt(naive(2026)), isNull);
  });

  test('the index: kept, brought up to date, and where it is', () async {
    final seen = <(int, int)>[];
    var loaded = await loadDiveLibrary(
      TankConfig(),
      kept: kept,
      folder: folder,
      onProgress: (done, total) => seen.add((done, total)),
    );
    expect(loaded.all, hasLength(5));
    // The kept logs first, then the folder's files (the text among them).
    expect(seen, [(0, 3), (3, 3), (0, 3), (3, 3)]);
    // The app's own folder holds its index; the user's folder is left as
    // it was, its index is in the app's cache.
    expect(File(p.join(kept, logIndexFile)).existsSync(), isTrue);
    expect(
      [for (final f in Directory(folder).listSync()) p.basename(f.path)]
        ..sort(),
      ['.hidden.uddf', 'again.uddf', 'notes.txt', 'third.uddf'],
    );
    expect(logIndexCache!.listSync(), hasLength(1));

    // Nothing changed: nothing parsed.
    seen.clear();
    loaded = await loadDiveLibrary(
      TankConfig(),
      kept: kept,
      folder: folder,
      onProgress: (done, total) => seen.add((done, total)),
    );
    expect(seen, isEmpty);
    expect(loaded.all, hasLength(5));

    // A log that changed is read again, one that is gone leaves, a new
    // one comes.
    log(kept, 'alone.uddf', uddf('2026-11-10T11:00:00', 45, 'Mk3i', 'Garmin'));
    File(p.join(kept, 'x50i.uddf')).deleteSync();
    log(
      folder,
      'new.uddf',
      uddf('2026-11-12T08:00:00', 20, 'Teric', 'Shearwater'),
    );
    loaded = await loadDiveLibrary(
      TankConfig(),
      kept: kept,
      folder: folder,
      onProgress: (done, total) => seen.add((done, total)),
    );
    expect(seen, [(0, 1), (1, 1), (0, 1), (1, 1)]);
    expect(
      {for (final e in loaded.all) (e.logFilename, formatNaive(e.start))},
      {
        ('mk3i.uddf', '2026-11-09T10:00:00'),
        ('alone.uddf', '2026-11-10T11:00:00'),
        ('again.uddf', '2026-11-09T10:00:10'),
        ('third.uddf', '2026-11-11T14:00:00'),
        ('new.uddf', '2026-11-12T08:00:00'),
      },
    );
    expect(LogIndex.inFolder(kept).read().keys.toSet(), {
      'mk3i.uddf',
      'alone.uddf',
    });

    // A folder that is set and not there, as before.
    expect(
      () => loadDiveLibrary(TankConfig(), folder: p.join(tmp.path, 'gone')),
      throwsFormatException,
    );
  });

  test('the Dive Logs list from the same index, on other isolates', () async {
    final store = LogStore(Directory(kept));
    final seen = <(int, int)>[];
    final off = await store.summariesOffThread(
      TankConfig(),
      onProgress: (done, total) => seen.add((done, total)),
    );
    expect(seen, [(0, 3), (3, 3)]);
    final here = store.summaries(TankConfig());
    expect(off.dives, here.dives);
    expect(off.warnings, here.warnings);
    expect(off.dives.map((d) => d.file), [
      'alone.uddf',
      'mk3i.uddf',
      'x50i.uddf',
    ]);
    // The pages that match then parse nothing more.
    await loadDiveLibrary(
      TankConfig(),
      kept: kept,
      onProgress: (done, total) => seen.add((done, total)),
    );
    expect(seen, [(0, 3), (3, 3)]);
    // No folder yet: no dives.
    final none = await LogStore(Directory(p.join(tmp.path, 'none')))
        .summariesOffThread(TankConfig());
    expect(none.dives, isEmpty);
  });

  test('the list marks the copies a run does not take', () async {
    // Many logs of few dives: copies within the minute, other makers,
    // other lengths; the list's copies are those the manager drops.
    final random = Random(3);
    final many = (Directory(p.join(tmp.path, 'many'))..createSync()).path;
    const makers = ['Garmin', 'Shearwater', 'Suunto'];
    for (var n = 0; n < 60; n++) {
      final start = naive(
        2026,
        11,
        1 + random.nextInt(4),
        9 + random.nextInt(3),
      ).add(Duration(seconds: random.nextInt(150)));
      log(
        many,
        'log$n.uddf',
        uddf(
          formatNaive(start),
          20 + random.nextInt(3) * 10,
          'C${random.nextInt(2)}',
          makers[random.nextInt(makers.length)],
        ),
      );
    }
    final listed = LogStore(Directory(many)).summaries(TankConfig()).dives;
    final manager = DiveManager()
      ..addDives((await loadDiveSources(TankConfig(), folder: many)).dives);
    final taken = {
      for (final d in manager.dives.values) p.basename(d.logPath!),
    };
    expect({
      for (final d in listed)
        if (d.copyOf == null) d.file,
    }, taken);
    expect(listed.where((d) => d.copyOf != null), isNotEmpty);
    for (final dive in listed.where((d) => d.copyOf != null)) {
      expect(taken, contains(dive.copyOf));
    }
  });

  test('the list tells a log from the index, not by opening it', () async {
    final store = LogStore(Directory(kept));
    log(kept, 'notes.txt', 'not a log');
    await store.summariesOffThread(TankConfig());
    final index = LogIndex.inFolder(kept);
    var logs = index.read();
    expect(
      {
        for (final MapEntry(:key, :value) in logs.entries)
          key: (value as Map<String, dynamic>)['log'],
      },
      {'mk3i.uddf': true, 'x50i.uddf': true, 'alone.uddf': true},
    );
    // A run takes every file: the text is in the index too, as no log.
    await loadDiveLibrary(TankConfig(), kept: kept);
    expect((index.read()['notes.txt'] as Map<String, dynamic>)['log'], isFalse);
    // What the index says of a file as it is now is taken as it is (here
    // told otherwise on purpose): the file is not opened.
    logs = index.read();
    (logs['alone.uddf'] as Map<String, dynamic>)['log'] = false;
    index.write(logs);
    var listed = await store.summariesOffThread(TankConfig());
    expect(listed.dives.map((d) => d.file), ['mk3i.uddf', 'x50i.uddf']);
    // A file that changed is looked at again.
    log(kept, 'alone.uddf', uddf('2026-11-10T09:30:00', 40, 'Mk3i', 'Garmin'));
    listed = await store.summariesOffThread(TankConfig());
    expect(listed.dives.map((d) => d.file), [
      'alone.uddf',
      'mk3i.uddf',
      'x50i.uddf',
    ]);
  });

  test('the Dive Logs page counts a first read', () async {
    final c = DiveLogsController(
      store: LogStore(Directory(kept)),
      tanks: TankConfig.new,
    );
    final said = <String?>[];
    final bars = <double?>[];
    c.addListener(() {
      said.add(c.readingText);
      bars.add(c.readFraction);
    });
    await c.load();
    expect(
      said,
      containsAllInOrder([
        'Reading new dive logs: 0 of 3',
        'Reading new dive logs: 3 of 3',
      ]),
    );
    expect(bars, containsAllInOrder([0.0, 1.0]));
    // Done: nothing said, the list there.
    expect(c.readingText, isNull);
    expect(c.readFraction, isNull);
    expect(c.dives, hasLength(3));
    // Opened again: nothing new, nothing counted.
    said.clear();
    await c.load();
    expect(said.nonNulls, isEmpty);
  });

  test('logs imported while the list is read are listed', () async {
    final c = DiveLogsController(
      store: LogStore(Directory(kept)),
      tanks: TankConfig.new,
    );
    final reading = c.load();
    expect(c.busy, isTrue);
    final extra = p.join(tmp.path, 'extra.uddf');
    File(extra)
        .writeAsStringSync(uddf('2026-11-12T10:00:00', 30, 'Mk3i', 'Garmin'));
    await Future.wait([
      reading,
      c.import([extra]),
    ]);
    expect(c.busy, isFalse);
    expect(c.dives.map((d) => d.file), contains('extra.uddf'));
    expect(c.dives, hasLength(4));
  });

  test('two pages at once share one read, and are told its progress', () async {
    final first = <(int, int)>[];
    final second = <(int, int)>[];
    final both = await Future.wait([
      loadDiveLibrary(
        TankConfig(),
        kept: kept,
        onProgress: (done, total) => first.add((done, total)),
      ),
      loadDiveLibrary(
        TankConfig(),
        kept: kept,
        onProgress: (done, total) => second.add((done, total)),
      ),
    ]);
    // Read once: the second was told the first's progress and then found
    // every log known.
    expect(first, [(0, 3), (3, 3)]);
    expect(second, [(0, 3), (3, 3)]);
    expect(both[0].all.length, both[1].all.length);
    // The list of the same folder too.
    final listed = <(int, int)>[];
    File(p.join(kept, logIndexFile)).deleteSync();
    await Future.wait([
      LogStore(Directory(kept)).summariesOffThread(
        TankConfig(),
        onProgress: (done, total) => listed.add((done, total)),
      ),
      loadDiveLibrary(TankConfig(), kept: kept),
    ]);
    expect(listed, [(0, 3), (3, 3)]);
  });

  test('without a cache folder, a folder\'s index is held in memory', () async {
    logIndexCache = null;
    final seen = <(int, int)>[];
    for (var i = 0; i < 2; i++) {
      final loaded = await loadDiveLibrary(
        TankConfig(),
        folder: folder,
        onProgress: (done, total) => seen.add((done, total)),
      );
      expect(loaded.all, hasLength(2));
    }
    expect(seen, [(0, 3), (3, 3)]);
    expect(Directory(folder).listSync(), hasLength(4));
  });
}
