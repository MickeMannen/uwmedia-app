// Which log counts when two computers logged one dive, with logs on disk
// (spec §10.129): the Dive Logs page's order and "Use this one", kept in
// the logs folder, and what a run then takes. And a fetched dive's title.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/divecomputer/downloaded_dive.dart';
import 'package:uwmedia_app/core/model/dive_manager.dart';
import 'package:uwmedia_app/core/model/log_source.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/engine/subsurface_cloud.dart';
import 'package:uwmedia_app/pages/dive_logs/dive_logs_page.dart';

import '../helpers/wait.dart';

// A dive of [minutes] from [start] ("2026-11-09T10:00:00") as [computer]
// of [maker] logged it.
String uddf(String start, int minutes, String computer, String maker) =>
    '<uddf><generator><manufacturer><name>$maker</name></manufacturer>'
    '</generator><diver><owner><equipment><divecomputer id="dc">'
    '<name>$computer</name></divecomputer></equipment></owner></diver>'
    '<profiledata><repetitiongroup><dive><informationbeforedive>'
    '<datetime>$start</datetime></informationbeforedive><samples>'
    '${[for (var t = 0; t <= minutes * 60; t += 60) '<waypoint><divetime>$t</divetime><depth>${t == 0 || t == minutes * 60 ? 0 : 12}</depth></waypoint>'].join()}'
    '</samples></dive></repetitiongroup></profiledata></uddf>';

void main() {
  late Directory tmp;
  late LogStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uwmedia_choice_');
    store = LogStore(Directory(p.join(tmp.path, 'kept')))
      ..folder.createSync(recursive: true);
    void log(String name, String text) =>
        File(p.join(store.folder.path, name)).writeAsStringSync(text);
    // One dive on three computers, and a dive only the Mk3i logged.
    log('mk3i.uddf', uddf('2026-11-09T10:00:00', 50, 'Descent Mk3i', 'Garmin'));
    log('x50i.uddf', uddf('2026-11-09T10:00:40', 48, 'Descent X50i', 'Garmin'));
    log(
      'petrel.uddf',
      uddf('2026-11-09T10:02:00', 46, 'Petrel 3', 'Shearwater'),
    );
    log(
      'alone.uddf',
      uddf('2026-11-10T09:00:00', 40, 'Descent Mk3i', 'Garmin'),
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<Set<String>> taken() async {
    final loaded = await loadDiveSources(TankConfig(), kept: store.folder.path);
    final manager = DiveManager()..addDives(loaded.dives);
    return {for (final d in manager.dives.values) p.basename(d.logPath!)};
  }

  test(
    'the order and a dive chosen by hand, on the page and in a run',
    () async {
      final changed = <int>[];
      final c = DiveLogsController(
        store: store,
        tanks: TankConfig.new,
        onChanged: () => changed.add(1),
      );
      await c.load();
      expect(c.dives, hasLength(4));
      int at(String file) => c.dives.indexWhere((d) => d.file == file);
      // The devices are told; with no order nothing is put aside.
      expect(c.computers, ['Descent Mk3i', 'Descent X50i', 'Petrel 3']);
      expect(c.choices.lost, isEmpty);
      expect(c.choices.others[at('mk3i.uddf')], hasLength(2));
      expect(c.choices.others[at('alone.uddf')], isEmpty);
      // As before: the two Garmin logs are one dive (the richer), the
      // Shearwater's stays a dive of its own.
      expect(await taken(), {'mk3i.uddf', 'petrel.uddf', 'alone.uddf'});

      // The X50i moved to the top: its log counts alone for that dive.
      c.moveComputer('Descent X50i', -1);
      expect(c.computers.first, 'Descent X50i');
      expect(c.status, contains('Descent X50i counts first'));
      expect(changed, hasLength(1));
      expect(
        c.choices.lost.keys,
        unorderedEquals([at('mk3i.uddf'), at('petrel.uddf')]),
      );
      expect(diveChoiceIn(store.folder.path).prefer.first, 'Descent X50i');
      expect(await taken(), {'x50i.uddf', 'alone.uddf'});
      // Moving past an end does nothing.
      c.moveComputer('Descent X50i', -1);
      expect(changed, hasLength(1));

      // This dive from the Petrel, whatever the order says.
      c.useDive(at('petrel.uddf'));
      expect(c.usedByHand(at('petrel.uddf')), isTrue);
      expect(await taken(), {'petrel.uddf', 'alone.uddf'});
      // Then from the Mk3i: one choice a dive.
      c.useDive(at('mk3i.uddf'));
      expect(c.choice.use, hasLength(1));
      expect(await taken(), {'mk3i.uddf', 'alone.uddf'});
      // Read again by a new page.
      final again = DiveLogsController(store: store, tanks: TankConfig.new);
      await again.load();
      expect(again.usedByHand(at('mk3i.uddf')), isTrue);
      expect(again.computers.first, 'Descent X50i');
      // Undone: the order again. No order: as at first.
      c.unuseDive(at('mk3i.uddf'));
      expect(await taken(), {'x50i.uddf', 'alone.uddf'});
      c.clearComputerOrder();
      expect(c.choice.isEmpty, isTrue);
      expect(await taken(), {'mk3i.uddf', 'petrel.uddf', 'alone.uddf'});
      // The choice's file is no log.
      expect(store.files().map(p.basename), hasLength(4));
      c.dispose();
      again.dispose();
    },
  );

  test('the sources of the kept logs and their order, on the page and in '
      'a run (spec §10.280)', () async {
    final c = DiveLogsController(store: store, tanks: TankConfig.new);
    await c.load();
    // Every log was imported: one source, nothing to order.
    expect(c.sources, [LogSource.imported]);
    c.moveSource(LogSource.imported, 1);
    expect(c.choice.sources, isEmpty);

    // The names the app keeps its fetched and downloaded logs under are
    // the ones the sources are told by.
    expect(logSourceOf(garminLogName(123)), LogSource.garmin);
    expect(logSourceOf(subsurfaceCloudLogName), LogSource.subsurfaceCloud);
    expect(subsurfaceCloudLogFile, subsurfaceCloudLogName);
    expect(
      logSourceOf(
        downloadedDiveFileName(
          (vendor: 'Shearwater', product: 'Perdix 2', serial: 7, firmware: 1),
          {'datetime': '2026-11-09T10:15:00'},
        ),
      ),
      LogSource.computer,
    );

    // The Mk3i's dive also as a download from the computer: two sources.
    File(
      p.join(store.folder.path, 'Garmin_Descent_Mk3i_2026-11-09_100000.uddf'),
    ).writeAsStringSync(
      uddf('2026-11-09T10:00:00', 50, 'Descent Mk3i', 'Garmin'),
    );
    await c.load();
    expect(c.sources, [LogSource.computer, LogSource.imported]);
    expect(c.choices.lost, isEmpty);
    int at(String file) => c.dives.indexWhere((d) => d.file == file);
    const downloaded = 'Garmin_Descent_Mk3i_2026-11-09_100000.uddf';

    // The imported files first: the download is put aside for that dive.
    c.moveSource(LogSource.imported, -1);
    expect(c.sources, [LogSource.imported, LogSource.computer]);
    expect(c.status, contains('Imported files counts first'));
    expect(c.choices.lost.keys, [at(downloaded)]);
    expect(diveChoiceIn(store.folder.path).sources, ['imported', 'computer']);
    expect(await taken(), isNot(contains(downloaded)));
    // The download first: it counts alone for that dive.
    c.moveSource(LogSource.computer, -1);
    expect(await taken(), {downloaded, 'alone.uddf'});
    // A page opened anew has the order; dropped, all count again.
    final again = DiveLogsController(store: store, tanks: TankConfig.new);
    await again.load();
    expect(again.sources.first, LogSource.computer);
    c.clearSourceOrder();
    expect(c.choice.isEmpty, isTrue);
    expect(c.choices.lost, isEmpty);
  });

  test('a fetched dive\'s title: Garmin\'s name, without a number', () {
    const names = {'7_ACTIVITY.fit': 'Koh Bida Nok'};
    expect(logTitle('7_ACTIVITY.fit', names), 'Koh Bida Nok');
    expect(logTitle('own.fit', names), 'own.fit');
  });

  testWidgets('the page: the order\'s card and "Use this one"', (tester) async {
    tester.view.physicalSize = const Size(700, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = AppServices(
      capabilities: const Capabilities(desktop: false),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      // The store's folder is the data folder's dive_logs.
      dataDir: () => tmp,
      secrets: MemorySecretStore(),
    );
    Directory(p.join(tmp.path, 'kept'))
        .renameSync(p.join(tmp.path, logStoreFolder));
    Future<void> wait() => tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 600)),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(body: DiveLogsPage(services: services)),
      ),
    );
    await wait();
    await tester.pumpAndSettle();
    await _shown(tester, find.text('Two computers on one dive'));
    expect(find.text('Two computers on one dive'), findsOneWidget);
    expect(find.text('1. Descent Mk3i'), findsOneWidget);
    // With no order the Shearwater's log is a dive of its own and can be
    // chosen; the poorer Garmin copy too.
    expect(find.byKey(const ValueKey('use petrel.uddf')), findsOneWidget);
    expect(find.byKey(const ValueKey('use x50i.uddf')), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('computer up Descent X50i')),
    );
    await tester.tap(find.byKey(const ValueKey('computer up Descent X50i')));
    await tester.pumpAndSettle();
    expect(find.text('1. Descent X50i'), findsOneWidget);
    // The X50i's log counts now: the others say so and can be chosen.
    expect(find.byKey(const ValueKey('use x50i.uddf')), findsNothing);
    expect(
      find.textContaining('not used: the dive is taken from x50i.uddf'),
      findsNWidgets(2),
    );
    await tester.ensureVisible(find.byKey(const ValueKey('use petrel.uddf')));
    await tester.tap(find.byKey(const ValueKey('use petrel.uddf')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('unuse petrel.uddf')), findsOneWidget);
    expect(find.byKey(const ValueKey('use x50i.uddf')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('the page: logs fetched on another page are listed at once, '
      'the computers\' order with them (owner, 2026-12-21; spec §10.245)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = AppServices(
      capabilities: const Capabilities(desktop: true),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => tmp,
      secrets: MemorySecretStore(),
    );
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(body: DiveLogsPage(services: services)),
      ),
    );
    await settle();
    expect(find.text('Two computers on one dive'), findsNothing);
    // Another page keeps the logs and says so.
    Directory(p.join(tmp.path, 'kept'))
        .renameSync(p.join(tmp.path, logStoreFolder));
    services.keptLogsRevision.value++;
    await settle();
    await _shown(tester, find.byKey(const ValueKey('use petrel.uddf')));
    expect(find.byKey(const ValueKey('use petrel.uddf')), findsOneWidget);
    expect(find.text('Two computers on one dive'), findsOneWidget);
    expect(find.text('1. Descent Mk3i'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('the page: a log with two dives that start at the same second '
      'is drawn (the owner\'s log from Subsurface\'s cloud, 2026-12-15)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The same dive kept twice in one file, as read from two computers.
    final one = uddf('2026-12-09T08:54:20', 57, 'Descent Mk3i', 'Garmin');
    final dive = RegExp('<dive>.*</dive>').firstMatch(one)!.group(0)!;
    File(p.join(store.folder.path, 'twice.uddf'))
        .writeAsStringSync(one.replaceFirst(dive, '$dive$dive'));
    final services = AppServices(
      capabilities: const Capabilities(desktop: false),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => tmp,
      secrets: MemorySecretStore(),
    );
    Directory(p.join(tmp.path, 'kept'))
        .renameSync(p.join(tmp.path, logStoreFolder));
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(body: DiveLogsPage(services: services)),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 600)),
    );
    await tester.pumpAndSettle();
    await _shown(
      tester,
      find.byKey(const ValueKey('dive twice.uddf 2026-12-09T08:54:20')),
    );
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('dive twice.uddf 2026-12-09T08:54:20')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('dive twice.uddf 2026-12-09T08:54:20 #2')),
      findsOneWidget,
    );
  });
  testWidgets('the page: a dive\'s start set by hand, an hour later, and '
      'back (spec §10.153)', (tester) async {
    tester.view.physicalSize = const Size(700, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = AppServices(
      capabilities: const Capabilities(desktop: false),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => tmp,
      secrets: MemorySecretStore(),
    );
    final folder = p.join(tmp.path, logStoreFolder);
    Directory(p.join(tmp.path, 'kept')).renameSync(folder);
    // The page has read its logs: no bar any more, and [shown] is there.
    Future<void> read(bool Function() shown) => pumpUntil(
      tester,
      () => find.byType(LinearProgressIndicator).evaluate().isEmpty && shown(),
    );
    final byHand = find.textContaining('(set by hand)');
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(body: DiveLogsPage(services: services)),
      ),
    );
    final row = find.byKey(
      const ValueKey('dive alone.uddf 2026-11-10T09:00:00'),
    );
    await read(() => row.evaluate().isNotEmpty);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Start of the dive'), findsOneWidget);
    expect(find.text('The computer logged 2026-11-10 09:00'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dive start later')));
    await tester.pump();
    expect(find.text('2026-11-10 10:00'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dive start save')));
    await tester.pump();
    // The list read again (a bar that moves meanwhile).
    await read(() => byHand.evaluate().isNotEmpty);
    expect(
      LogStore(Directory(folder))
          .diveTimes()
          .shiftOf('alone.uddf', naive(2026, 11, 10, 9)),
      const Duration(hours: 1),
    );
    expect(
      find.textContaining('2026-11-10 10:00 (set by hand)'),
      findsOneWidget,
    );

    // Back to the computer's time: nothing kept for it.
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dive start logged')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('dive start save')));
    await tester.pump();
    // The list read again (a bar that moves meanwhile).
    await read(() => row.evaluate().isNotEmpty && byHand.evaluate().isEmpty);
    expect(LogStore(Directory(folder)).diveTimes().isEmpty, isTrue);
    expect(find.textContaining('(set by hand)'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// Waits, in real time, until [finder] finds something: the page reads
/// its logs on other isolates, which a loaded computer takes its time
/// over (the Windows runner took more than the 0.6 s once waited here).
Future<void> _shown(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
}
