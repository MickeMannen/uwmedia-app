// Which log counts when two computers logged one dive, with logs on disk
// (spec §10.129): the Dive Logs page's order and "Use this one", kept in
// the logs folder, and what a run then takes. And the dive's number.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/model/dive_manager.dart';
import 'package:uwmedia_app/core/parsers/fit_merge.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/pages/dive_logs/dive_logs_page.dart';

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

  test('the dive\'s number: from a FIT log, before Garmin\'s name', () {
    final sources =
        (jsonDecode(
              utf8.decode(
                gzip.decode(
                  File(
                    'test/fixtures/python_reference/dives/'
                    'fit_edit_cases.json.gz',
                  ).readAsBytesSync(),
                ),
              ),
            ) as Map<String, dynamic>)['sources']
            as Map<String, dynamic>;
    final fit = base64.decode(sources['air'] as String);
    // The invented log has a dive summary; whatever it says is what the
    // list keeps.
    final number = fitDiveNumber(fit);
    File(p.join(store.folder.path, '7_ACTIVITY.fit')).writeAsBytesSync(fit);
    final listed = store
        .summaries(TankConfig())
        .dives
        .singleWhere((d) => d.file == '7_ACTIVITY.fit');
    expect(listed.number, number);
    // From the index too.
    expect(
      store
          .summaries(TankConfig())
          .dives
          .singleWhere((d) => d.file == '7_ACTIVITY.fit')
          .number,
      number,
    );
    // Not a FIT: no number, and no error for what is no FIT at all.
    expect(
      store
          .summaries(TankConfig())
          .dives
          .firstWhere((d) => d.file == 'alone.uddf')
          .number,
      isNull,
    );
    expect(fitDiveNumber(utf8.encode('not a fit file')), isNull);
    const names = {'7_ACTIVITY.fit': 'Koh Bida Nok'};
    expect(logTitle('7_ACTIVITY.fit', names, 48), '#48 · Koh Bida Nok');
    expect(logTitle('7_ACTIVITY.fit', names), 'Koh Bida Nok');
    expect(logTitle('own.fit', names, 48), 'own.fit');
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
}
