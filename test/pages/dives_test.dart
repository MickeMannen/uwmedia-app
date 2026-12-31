// The phones' Dives page (spec §10.263): the logs kept in the app listed
// newest first, a dive opened as the Log Viewer shows it, and the list
// read again when the kept logs change. On the invented Garmin FIT logs
// of the FIT edit fixture.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/shell.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/pages/dives/dives_page.dart';
import 'package:uwmedia_app/pages/log_viewer/dive_charts.dart';
import 'package:uwmedia_app/pages/log_viewer/dive_view.dart';

void main() {
  final sources =
      (jsonDecode(
            utf8.decode(
              gzip.decode(
                File(
                  'test/fixtures/python_reference/dives/fit_edit_cases.json.gz',
                ).readAsBytesSync(),
              ),
            ),
          ) as Map<String, dynamic>)['sources']
          as Map<String, dynamic>;

  late Directory tmp;
  late Directory kept;
  late AppServices services;

  Future<LogRead> here(List<String> paths, TankConfig tanks) async =>
      readLogs(paths, tanks);

  void write(String name, String source) =>
      File(p.join(kept.path, name))
          .writeAsBytesSync(base64.decode(sources[source] as String));

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uwmedia_dives_');
    final data = Directory(p.join(tmp.path, 'data'));
    kept = Directory(p.join(data.path, logStoreFolder))
      ..createSync(recursive: true);
    write('first.fit', 'air');
    write('Second.fit', 'nitrox_30_min_later');
    write('later.fit', 'air_3_h_later');
    services = AppServices(
      capabilities: const Capabilities(desktop: false, mobileEngine: true),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => data,
    );
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('a phone page, not a computer one', () {
    final phone = pagesFor(const Capabilities(desktop: false))
        .map((page) => page.title);
    final computer = pagesFor(const Capabilities(desktop: true))
        .map((page) => page.title);
    expect(phone, contains(divesTitle));
    expect(computer, isNot(contains(divesTitle)));
    expect(computer, contains('Log Viewer'));
  });

  // The dives' lines; a month's own line is not one of them.
  final diveTiles = find.byWidgetPredicate(
    (w) =>
        w is ListTile &&
        switch (w.key) {
          ValueKey<String>(:final value) => value.startsWith('dive '),
          _ => false,
        },
  );

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('every kept dive, newest first; a tap opens it, the arrows '
      'go through them; the list follows the kept logs', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: DivesPage(services: services, reader: here),
          ),
        ),
      ),
    );
    await settle(tester);
    final tiles = diveTiles;
    expect(tiles, findsNWidgets(3));
    final dates = [
      for (final tile in tester.widgetList<ListTile>(tiles))
        (tile.title! as Text).data!,
    ];
    expect(dates, [...dates]..sort((a, b) => b.compareTo(a)));
    // Folded by month: one month here, open; its line folds the dives away.
    expect(find.byType(ExpansionTile), findsOneWidget);
    expect(find.text('3 dives'), findsOneWidget);
    await tester.tap(find.text('3 dives'));
    await tester.pumpAndSettle();
    expect(diveTiles, findsNothing);
    await tester.tap(find.text('3 dives'));
    await tester.pumpAndSettle();
    expect(diveTiles, findsNWidgets(3));

    await tester.tap(tiles.first);
    await settle(tester);
    expect(find.byType(DiveView), findsOneWidget);
    expect(find.byType(ProfileChart), findsOneWidget);
    expect(find.textContaining('later.fit'), findsOneWidget);
    expect(find.byTooltip('Newer dive'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.keyboard_arrow_up),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('Older dive'));
    await settle(tester);
    expect(find.textContaining('Second.fit'), findsOneWidget);
    await tester.tap(find.byTooltip('Older dive'));
    await settle(tester);
    expect(find.textContaining('first.fit'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);

    // A log removed on the Dive Logs page is gone from the list too.
    File(p.join(kept.path, 'later.fit')).deleteSync();
    services.keptLogsRevision.value++;
    await settle(tester);
    expect(diveTiles, findsNWidgets(2));
  });

  testWidgets('merge (spec §10.264): the merged dive kept and listed in the '
      'place of its two, which stay; deleted, they come back', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: DivesPage(services: services, reader: here),
          ),
        ),
      ),
    );
    await settle(tester);
    // The newest has no later dive to be merged with.
    await tester.tap(diveTiles.first);
    await settle(tester);
    expect(find.byTooltip(mergeTooltip), findsNothing);
    // The oldest, first.fit: Second.fit follows it within 2 hours.
    await tester.tap(find.byTooltip('Older dive'));
    await settle(tester);
    await tester.tap(find.byTooltip('Older dive'));
    await settle(tester);
    expect(find.textContaining('first.fit'), findsOneWidget);
    await tester.tap(find.byTooltip(mergeTooltip));
    await tester.pumpAndSettle();
    expect(find.textContaining('it is listed in their place'), findsOneWidget);
    expect(find.textContaining('Garmin Connect'), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await settle(tester);
    // The merged dive is shown, and the two logs are kept.
    expect(find.textContaining('first (merged).fit'), findsOneWidget);
    expect(File(p.join(kept.path, 'first.fit')).existsSync(), isTrue);
    expect(File(p.join(kept.path, 'Second.fit')).existsSync(), isTrue);
    await tester.pageBack();
    await settle(tester);
    expect(diveTiles, findsNWidgets(2));

    File(p.join(kept.path, 'first (merged).fit')).deleteSync();
    services.keptLogsRevision.value++;
    await settle(tester);
    expect(diveTiles, findsNWidgets(3));
  });

  testWidgets('merge of two UDDF logs (spec §10.266): the merged log in '
      'their format', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final file in kept.listSync()) {
      file.deleteSync();
    }
    String uddf(String time, List<int> depths) =>
        '<?xml version="1.0" encoding="utf-8"?>'
        '<uddf xmlns="http://www.streit.cc/uddf/3.2/" version="3.2.0">'
        '<generator><name>Invented</name></generator>'
        '<diver><owner><equipment><divecomputer id="dc">'
        '<name>Invented 1</name><model>Invented 1</model>'
        '</divecomputer></equipment></owner></diver>'
        '<gasdefinitions><mix id="air"><o2>0.21</o2><he>0</he></mix>'
        '</gasdefinitions><profiledata><repetitiongroup><dive>'
        '<informationbeforedive><datetime>2026-05-26T$time</datetime>'
        '<equipmentused><link ref="dc"/></equipmentused>'
        '</informationbeforedive><samples>'
        '${[for (final (i, d) in depths.indexed) '<waypoint><depth>$d</depth><divetime>${i * 60}</divetime></waypoint>'].join()}'
        '</samples></dive></repetitiongroup></profiledata></uddf>';
    File(p.join(kept.path, 'a.uddf'))
        .writeAsStringSync(uddf('09:00:00', [1, 10, 12, 5, 0]));
    File(p.join(kept.path, 'b.uddf'))
        .writeAsStringSync(uddf('09:10:00', [1, 8, 3, 0]));
    await tester.runAsync(
      () => tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: DivesPage(services: services, reader: here),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(diveTiles, findsNWidgets(2));
    await tester.tap(diveTiles.last);
    await settle(tester);
    await tester.tap(find.byTooltip(mergeTooltip));
    await tester.pumpAndSettle();
    expect(find.textContaining('a single log in their format'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await settle(tester);
    expect(find.textContaining('a (merged).uddf'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    expect(diveTiles, findsOneWidget);
  });

  testWidgets('no kept logs: says where they come from', (tester) async {
    kept.deleteSync(recursive: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DivesPage(services: services, reader: here),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(noDivesText), findsOneWidget);
  });
}
