// "Fetch from Garmin" (lib/engine/garmin_fetch.dart, spec §10.128) against
// a made-up Garmin whose dives are the FIT edit fixture's invented logs:
// what is not kept yet is fetched, a dive never twice, Garmin's names
// taken anew, a refusal on the way, and the Dive Logs page's key and
// fetch.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/garmin/garmin_personal.dart';
import 'package:uwmedia_app/core/pages/dive_matches.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/engine/garmin_client.dart';
import 'package:uwmedia_app/engine/garmin_fetch.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/pages/dive_logs/dive_logs_page.dart';
import 'package:uwmedia_app/pages/shared/garmin_offer.dart';

import '../helpers/wait.dart';

final Map<String, dynamic> _sources =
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

List<int> _fit(String name) => base64.decode(_sources[name] as String);

/// A Garmin with three dives (one logged by hand) and a free dive.
/// The time [ago] before now, as Garmin writes a start.
String garminTime(Duration ago) =>
    formatNaive(naiveNow().subtract(ago)).replaceFirst('T', ' ');

class FakeGarmin {
  final names = {1: 'House reef', 2: 'The wall', 3: 'By hand', 4: 'Apnea'};
  final asked = <String>[];
  bool keyGood = true;

  /// When each dive began, as Garmin writes it; none said when absent.
  /// Recent ones unless a test says otherwise: within any period.
  Map<int, String> starts = {
    for (final id in [1, 2, 3, 4]) id: garminTime(Duration(hours: id)),
  };

  /// The download of this dive is refused with this status.
  int? refuse;
  int refuseStatus = 429;

  Uint8List _text(String s) => Uint8List.fromList(utf8.encode(s));

  Future<GarminAnswer> send(GarminRequest request) async {
    final path = request.uri.path;
    final last = path.split('/').last;
    asked.add(last);
    if (last == 'token') {
      return keyGood
          ? (status: 200, body: _text('a.b.c'))
          : (status: 401, body: _text('no'));
    }
    if (last == 'activities') {
      return (
        status: 200,
        body: _text(
          jsonEncode([
            for (final id in [1, 2, 3, 4])
              {
                'activityId': id,
                'activityName': names[id],
                'activityType': {
                  'typeKey': id == 4 ? 'apnea_diving' : 'single_gas_diving',
                },
                'manualActivity': id == 3,
                'startTimeLocal': ?starts[id],
              },
          ]),
        ),
      );
    }
    final id = int.parse(last);
    if (id == refuse) {
      return (status: refuseStatus, body: Uint8List(0));
    }
    final fit = _fit(id == 1 ? 'air' : 'nitrox_30_min_later');
    final archive = Archive()
      ..addFile(ArchiveFile('${id}_ACTIVITY.fit', fit.length, fit));
    return (
      status: 200,
      body: Uint8List.fromList(ZipEncoder().encode(archive)),
    );
  }
}

void main() {
  late Directory tmp;
  late LogStore store;
  late FakeGarmin garmin;
  late GarminClient client;

  setUp(() {
    garminPauseForTests = Duration.zero;
    tmp = Directory.systemTemp.createTempSync('uwmedia_garmin_');
    store = LogStore(Directory(p.join(tmp.path, 'kept')));
    garmin = FakeGarmin();
    client = GarminClient(send: garmin.send);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('what is not kept is fetched; a dive never twice', () async {
    final progress = <String>[];
    var done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      pause: Duration.zero,
      onProgress: (i, total) => progress.add('$i/$total'),
    );
    expect(done.listed, 3);
    expect(done.kept, ['1_ACTIVITY.fit', '2_ACTIVITY.fit']);
    expect(done.manual, 1);
    expect(done.had, 0);
    expect(done.stopped, isNull);
    expect(progress, ['0/2', '1/2']);
    expect(
      done.summary,
      'Garmin lists 3 dives: 2 fetched, 1 logged by hand left out.',
    );
    expect(
      store.files().map(p.basename),
      unorderedEquals(['1_ACTIVITY.fit', '2_ACTIVITY.fit']),
    );
    expect(store.garminNames(), {
      '1_ACTIVITY.fit': 'House reef',
      '2_ACTIVITY.fit': 'The wall',
      '3_ACTIVITY.fit': 'By hand',
    });
    // The names' file is no log, and the list of dives does not mind it.
    expect(store.summaries(TankConfig()).dives, hasLength(2));

    // Again: nothing is downloaded, and a name changed at Garmin is taken.
    garmin.asked.clear();
    garmin.names[2] = 'The wall, north';
    done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      pause: Duration.zero,
    );
    expect(done.kept, isEmpty);
    expect(done.had, 2);
    expect(garmin.asked, ['activities']);
    expect(
      done.summary,
      'Garmin lists 3 dives: 0 fetched, 2 kept already, 1 logged by hand '
      'left out.',
    );
    expect(store.garminNames()['2_ACTIVITY.fit'], 'The wall, north');

    // A log removed here is fetched again.
    store.remove('1_ACTIVITY.fit');
    done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      pause: Duration.zero,
    );
    expect(done.kept, ['1_ACTIVITY.fit']);
    expect(done.had, 1);
  });

  test('the newest first, so that a fetch stopped has those', () async {
    // Listed oldest first; the dive whose time is not said comes last.
    garmin.starts = {2: '2026-05-02 11:06:58', 4: '2026-05-03 09:00:00'};
    final fetched = <String>[];
    final send = garmin.send;
    client = GarminClient(
      send: (request) async {
        final last = request.uri.path.split('/').last;
        if (int.tryParse(last) case final id?) {
          fetched.add('$id');
        }
        return send(request);
      },
    );
    var done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      pause: Duration.zero,
      stop: () => fetched.isNotEmpty && store.files().isNotEmpty,
    );
    // Stopped after one: the newer of the two.
    expect(fetched, ['2']);
    expect(done.stopped, 'Stopped: 1 left to fetch.');
    // Fetched again: it goes on with the rest.
    done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      pause: Duration.zero,
    );
    expect(fetched, ['2', '1']);
    expect(done.kept, ['1_ACTIVITY.fit']);
    expect(done.had, 1);
  });

  test('a period: the older dives not fetched, the whole list kept', () async {
    garmin.starts = {
      1: garminTime(const Duration(days: 400)),
      2: garminTime(const Duration(days: 10)),
      3: garminTime(const Duration(days: 5)),
    };
    final done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      since: GarminPeriod.threeMonths.since(naiveNow()),
      pause: Duration.zero,
    );
    expect(done.kept, ['2_ACTIVITY.fit']);
    expect(done.older, 1);
    expect(
      done.summary,
      'Garmin lists 3 dives: 1 fetched, 1 logged by hand left out, '
      '1 older not fetched.',
    );
    // Garmin's list of all the dives is kept, older ones too.
    expect(store.garminList().map((d) => d.id), [1, 2, 3]);
    expect(store.garminList().first.start, isNotNull);
    // The period chosen is kept beside it.
    expect(store.garminPeriod, GarminPeriod.threeMonths);
    store.garminPeriod = GarminPeriod.year;
    expect(store.garminPeriod, GarminPeriod.year);
    expect(store.garminList(), hasLength(3));
    // A year: the older one is still older.
    final again = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      since: GarminPeriod.year.since(naiveNow()),
      pause: Duration.zero,
    );
    expect(again.older, 1);
    expect(again.had, 1);
  });

  test('the dives of some photos: only those fetched', () async {
    garmin.asked.clear();
    final done = await fetchGarminIds(
      client: client,
      key: 'key',
      store: store,
      ids: [2],
      pause: Duration.zero,
    );
    expect(done.kept, ['2_ACTIVITY.fit']);
    // No list asked for: the token, then the one file.
    expect(garmin.asked, ['token', '2']);
    final twice = await fetchGarminIds(
      client: client,
      key: 'key',
      store: store,
      ids: [2, 1],
      pause: Duration.zero,
    );
    expect(twice.had, 1);
    expect(twice.kept, ['1_ACTIVITY.fit']);
  });

  test('refused or stopped on the way: what is kept stays', () async {
    // Garmin asks to wait at the second dive, and goes on asking: the
    // fetch rests twenty seconds nine times, then gives up.
    final rests = <Duration>[];
    final waiting = <int>[];
    Future<void> sleep(Duration time) async => rests.add(time);
    garmin.refuse = 2;
    var done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      sleep: sleep,
      onWaiting: (i, total, seconds) => waiting.add(seconds),
    );
    expect(done.kept, ['1_ACTIVITY.fit']);
    expect(
      done.summary,
      '1 fetched, 1 logged by hand left out. Garmin asks to wait: too many '
      'requests. Try again in a quarter of an hour. 1 left to fetch.',
    );
    // A second between the two downloads, then nine rests of twenty,
    // each in steps of a second, counted down.
    expect(rests, hasLength(1 + 9 * 20));
    expect(rests.toSet(), {const Duration(seconds: 1)});
    expect(waiting.take(3), [20, 19, 18]);
    expect(garmin.asked.where((a) => a == '2'), hasLength(10));

    // Asked to wait once, then let through: the fetch goes on by itself.
    store.remove('1_ACTIVITY.fit');
    var refusals = 1;
    final patient = GarminClient(
      send: (request) async {
        if (request.uri.path.endsWith('/2') && refusals > 0) {
          refusals--;
          return (status: 429, body: Uint8List(0));
        }
        return garmin.send(request);
      },
    );
    garmin.refuse = null;
    rests.clear();
    done = await fetchGarminDives(
      client: patient,
      key: 'key',
      store: store,
      sleep: sleep,
    );
    expect(done.stopped, isNull);
    expect(done.kept, ['1_ACTIVITY.fit', '2_ACTIVITY.fit']);
    expect(rests, hasLength(1 + 20));
    store.remove('2_ACTIVITY.fit');
    garmin.refuse = 2;
    done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      sleep: sleep,
    );
    // Another refusal than a wait ends it at once.
    garmin.refuseStatus = 503;
    store.remove('1_ACTIVITY.fit');
    rests.clear();
    final ended = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      sleep: sleep,
    );
    expect(ended.stopped, contains('HTTP 503'));
    expect(rests, hasLength(1));
    garmin.refuseStatus = 429;
    expect(store.has('1_ACTIVITY.fit'), isTrue);
    // Later it goes through: only the one that was left.
    garmin.refuse = null;
    done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      pause: Duration.zero,
    );
    expect(done.kept, ['2_ACTIVITY.fit']);

    // Stopped by the user before the first download.
    store
      ..remove('1_ACTIVITY.fit')
      ..remove('2_ACTIVITY.fit');
    done = await fetchGarminDives(
      client: client,
      key: 'key',
      store: store,
      stop: () => true,
    );
    expect(done.kept, isEmpty);
    expect(done.stopped, 'Stopped: 2 left to fetch.');

    // The key not taken: nothing listed.
    garmin.keyGood = false;
    done = await fetchGarminDives(
      client: GarminClient(send: garmin.send),
      key: 'key',
      store: store,
    );
    expect(done.listed, 0);
    expect(done.summary, startsWith('0 fetched. Garmin did not take the key'));
  });

  test(
    'the Dive Logs page: a key tried and kept, a fetch, forgotten',
    () async {
      final secrets = MemorySecretStore();
      final changed = <int>[];
      final c = DiveLogsController(
        store: store,
        tanks: TankConfig.new,
        secrets: secrets,
        garmin: client,
        onChanged: () => changed.add(1),
      );
      await c.loadGarminKey();
      expect(c.garminKeySet, isFalse);

      // A key Garmin does not take is not kept.
      garmin.keyGood = false;
      await c.saveGarminKey('bad');
      expect(c.garminKeySet, isFalse);
      expect(c.garminStatus, contains('did not take the key'));
      expect(secrets.held, isEmpty);
      // Nothing typed: nothing asked.
      garmin.asked.clear();
      await c.saveGarminKey('  ');
      expect(garmin.asked, isEmpty);

      garmin.keyGood = true;
      await c.saveGarminKey(' good \n');
      expect(c.garminKeySet, isTrue);
      expect(secrets.held, {garminKeySecret: 'good'});
      expect(c.garminStatus, startsWith('Garmin took the key.'));

      await c.fetchGarmin();
      expect(c.fetching, isFalse);
      expect(
        c.garminStatus,
        'Garmin lists 3 dives: 2 fetched, 1 logged by hand left out.',
      );
      expect(changed, hasLength(1));
      expect(c.dives, hasLength(2));
      // The list names a fetched dive as Garmin does, another by its file.
      expect(logTitle('1_ACTIVITY.fit', c.garminNames), 'House reef');
      expect(logTitle('own.fit', c.garminNames), 'own.fit');

      // A second fetch changes no logs, and takes a new name.
      garmin.names[1] = 'House reef, night';
      await c.fetchGarmin();
      expect(changed, hasLength(1));
      expect(logTitle('1_ACTIVITY.fit', c.garminNames), 'House reef, night');

      await c.forgetGarminKey();
      expect(c.garminKeySet, isFalse);
      expect(secrets.held, isEmpty);
      await c.fetchGarmin();
      expect(c.garminStatus, 'No Garmin key is set.');
      // A new controller finds a kept key.
      await secrets.write(garminKeySecret, 'good');
      final again = DiveLogsController(
        store: store,
        tanks: TankConfig.new,
        secrets: secrets,
        garmin: client,
      );
      await again.loadGarminKey();
      expect(again.garminKeySet, isTrue);
      c.dispose();
      again.dispose();
    },
  );

  testWidgets('the page: the key\'s field, then Fetch from Garmin', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final secrets = MemorySecretStore();
    final services = AppServices(
      capabilities: const Capabilities(desktop: false),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => Directory(p.join(tmp.path, 'data')),
      secrets: secrets,
      garmin: client,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(body: DiveLogsPage(services: services)),
      ),
    );
    bool still() => find.byType(LinearProgressIndicator).evaluate().isEmpty;
    bool shown(Finder finder) => finder.evaluate().isNotEmpty;
    await pumpUntil(
      tester,
      () => still() && shown(find.byKey(const ValueKey('garmin key'))),
    );
    // No key yet: no fetch button, the field under "How to get your logs".
    expect(find.byKey(const ValueKey('garmin fetch')), findsNothing);
    expect(find.text('Garmin, fetched by the app'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('garmin key')), 'good');
    await tester.ensureVisible(find.byKey(const ValueKey('garmin save')));
    await tester.tap(find.byKey(const ValueKey('garmin save')));
    await pumpUntil(
      tester,
      () => still() && shown(find.byKey(const ValueKey('garmin forget'))),
    );
    expect(secrets.held, {garminKeySecret: 'good'});
    // The key is not shown again, and the fetch is offered.
    expect(find.byKey(const ValueKey('garmin key')), findsNothing);
    expect(find.byKey(const ValueKey('garmin forget')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('garmin fetch')));
    await tester.tap(find.byKey(const ValueKey('garmin fetch')));
    // The fetch, then the logs read for their names.
    await pumpUntil(tester, () => still() && shown(find.text('House reef')));
    expect(
      find.text('Garmin lists 3 dives: 2 fetched, 1 logged by hand left out.'),
      findsOneWidget,
    );
    // The dives under Garmin's names, the file below; no number before
    // the name, though the invented logs have one (spec §10.128 (d)).
    expect(find.text('House reef'), findsOneWidget);
    expect(find.text('1_ACTIVITY.fit'), findsOneWidget);
    expect(find.text('The wall'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^#\d+ · ')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a photo with no log here: its dive offered, and fetched alone', (
    tester,
  ) async {
    final secrets = MemorySecretStore();
    final services = AppServices(
      capabilities: const Capabilities(desktop: true),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => Directory(p.join(tmp.path, 'data')),
      secrets: secrets,
      garmin: client,
    );
    // Garmin's list as a fetch of the last month kept it: dive 2 is older
    // and was not fetched.
    services.logStore.setGarminList([
      for (final (id, start) in [
        (1, '2026-11-09 13:00:00'),
        (2, '2026-08-01 10:00:00'),
        (3, '2026-08-01 15:00:00'),
      ])
        GarminDive(
          id: id,
          name: '',
          type: 'diving',
          startLocal: start,
          seconds: 3000,
          manual: id == 3,
        ),
    ]);
    DiveMatches matched(List<DateTime?> times) => (
      rows: [
        for (final (i, time) in times.indexed)
          (file: '/m/$i.jpg', time: time, dive: null),
      ],
      dives: const [],
      files: times.length,
      unmatched: times.length,
    );
    Future<void> show(DiveMatches? matches) => tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(
          body: GarminMissingOffer(services: services, matches: matches),
        ),
      ),
    );
    // Photos of a time Garmin has no dive at, or by hand: nothing.
    await show(matched([naive(2026, 9, 1), naive(2026, 8, 1, 15, 10)]));
    expect(find.byType(OutlinedButton), findsNothing);
    await show(null);
    expect(find.byType(OutlinedButton), findsNothing);
    // Two photos of dive 2. No key yet: Garmin is not offered (owner,
    // 2026-12-03).
    await show(matched([naive(2026, 8, 1, 10, 5), naive(2026, 8, 1, 10, 20)]));
    expect(find.text(garminOfferText(1)), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    // With the key: the offer, only dive 2's log, and the pages told.
    secrets.held[garminKeySecret] = 'key';
    services.keptLogsRevision.value++;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(find.text(garminOfferText(1)), findsOneWidget);
    garmin.asked.clear();
    final before = services.keptLogsRevision.value;
    await tester.tap(find.text(garminOfferLabel(1)));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    expect(garmin.asked, ['token', '2']);
    expect(services.logStore.has('2_ACTIVITY.fit'), isTrue);
    expect(services.keptLogsRevision.value, before + 1);
    expect(find.text('1 dive fetched from Garmin.'), findsOneWidget);
    // Kept now: no longer offered.
    expect(find.text(garminOfferLabel(1)), findsNothing);
  });

  testWidgets('a photo whose dive is not in the kept list: Garmin is asked '
      'for its list, and the dive fetched (spec §10.151)', (tester) async {
    final secrets = MemorySecretStore();
    final services = AppServices(
      capabilities: const Capabilities(desktop: true),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => Directory(p.join(tmp.path, 'data')),
      secrets: secrets,
      garmin: client,
    );
    // Nothing fetched here yet, but an older dive known from before.
    services.logStore.setGarminList([
      GarminDive(
        id: 9,
        name: 'Long ago',
        type: 'diving',
        startLocal: '2020-01-01 10:00:00',
        seconds: 3000,
        manual: false,
      ),
    ]);
    garmin.starts = {
      1: '2026-11-09 13:00:00',
      2: '2026-11-09 15:00:00',
      3: '2026-11-08 10:00:00',
      4: '2026-11-07 10:00:00',
    };
    DiveMatches matched(List<DateTime?> times) => (
      rows: [
        for (final (i, time) in times.indexed)
          (file: '/m/$i.jpg', time: time, dive: null),
      ],
      dives: const [],
      files: times.length,
      unmatched: times.length,
    );
    Future<void> show(DiveMatches? matches) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: GarminMissingOffer(services: services, matches: matches),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    Future<void> press() async {
      await tester.tap(find.text(garminLookLabel));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
    }

    // No key: Garmin is not offered at all.
    await show(matched([naive(2026, 11, 9, 13, 10)]));
    expect(find.text(garminLookLabel), findsNothing);
    // With a key, and a photo taken during dive 1.
    secrets.held[garminKeySecret] = 'key';
    services.keptLogsRevision.value++;
    await show(matched([naive(2026, 11, 9, 13, 10)]));
    expect(find.text(garminLookLabel), findsOneWidget);
    garmin.asked.clear();
    final before = services.keptLogsRevision.value;
    await press();
    // The list, then that dive's log alone.
    expect(garmin.asked, ['token', 'activities', '1']);
    expect(services.logStore.has('1_ACTIVITY.fit'), isTrue);
    expect(services.logStore.has('2_ACTIVITY.fit'), isFalse);
    expect(services.keptLogsRevision.value, before + 1);
    expect(find.text('1 dive fetched from Garmin.'), findsOneWidget);
    // Garmin's list is kept (the free dive is no dive of the list's),
    // with the older dive known before.
    expect(
      [for (final dive in services.logStore.garminList()) dive.id],
      [1, 2, 3, 9],
    );
    // A photo of a time Garmin has no dive at: said, and not asked twice.
    await show(matched([naive(2026, 11, 20, 9)]));
    garmin.asked.clear();
    await press();
    expect(garmin.asked, ['activities']);
    expect(find.text(garminNoneText), findsOneWidget);
    expect(find.text(garminLookLabel), findsNothing);
  });

  testWidgets('asked for by the page: the dive is fetched with no press on '
      'the button, once the files\' times are read (spec §10.245)', (
    tester,
  ) async {
    final secrets = MemorySecretStore();
    final services = AppServices(
      capabilities: const Capabilities(desktop: true),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => Directory(p.join(tmp.path, 'data')),
      secrets: secrets,
      garmin: client,
    );
    garmin.starts = {1: '2026-11-09 13:00:00'};
    DiveMatches matched(DateTime? time) => (
      rows: [(file: '/m/0.mp4', time: time, dive: null)],
      dives: const [],
      files: 1,
      unmatched: 1,
    );
    var ask = true;
    Future<void> show(DiveMatches? matches) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            // As the Color page: the wish is dropped when taken up.
            body: StatefulBuilder(
              builder: (context, setState) => GarminMissingOffer(
                services: services,
                matches: matches,
                ask: ask,
                onAsked: () => setState(() => ask = false),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 2; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
      }
    }

    // No key: nothing is asked of Garmin, and the wish is dropped.
    await show(matched(naive(2026, 11, 9, 13, 10)));
    expect(ask, isFalse);
    expect(garmin.asked, isEmpty);
    // A key, the files' times not read yet: it waits for them.
    secrets.held[garminKeySecret] = 'key';
    services.keptLogsRevision.value++;
    await show(null);
    ask = true;
    await show(null);
    expect(ask, isTrue);
    expect(garmin.asked, isEmpty);
    await show(matched(naive(2026, 11, 9, 13, 10)));
    expect(ask, isFalse);
    expect(garmin.asked, ['token', 'activities', '1']);
    expect(services.logStore.has('1_ACTIVITY.fit'), isTrue);
    expect(find.text('1 dive fetched from Garmin.'), findsOneWidget);
    // A file with no time: said, and Garmin is left alone.
    garmin.asked.clear();
    ask = true;
    await show(matched(null));
    expect(find.text(garminNoTimeText), findsOneWidget);
    expect(garmin.asked, isEmpty);
  });

  test(
    'Garmin\'s list is read back to the day looked for, no further',
    () async {
      // Three pages of fifty, a dive a day from the newest.
      final asked = <int>[];
      final paged = GarminClient(
        send: (request) async {
          if (request.uri.path.endsWith('token')) {
            return (
              status: 200,
              body: Uint8List.fromList(utf8.encode('a.b.c')),
            );
          }
          final start = int.parse(request.uri.queryParameters['start']!);
          asked.add(start);
          return (
            status: 200,
            body: Uint8List.fromList(
              utf8.encode(
                jsonEncode([
                  for (var i = start; i < start + 50 && i < 150; i++)
                    {
                      'activityId': i + 1,
                      'activityName': 'Dive $i',
                      'activityType': {'typeKey': 'single_gas_diving'},
                      'startTimeLocal': formatNaive(
                        naive(2026, 11, 30).subtract(Duration(days: i)),
                      ).replaceFirst('T', ' '),
                    },
                ]),
              ),
            ),
          );
        },
      );
      // A photo ten days back: the first page reaches past it.
      expect(
        await lookForGarminDives(
          client: paged,
          key: 'key',
          store: store,
          earliest: naive(2026, 11, 20, 12),
        ),
        50,
      );
      expect(asked, [0]);
      // One seventy days back: two pages, not the third.
      asked.clear();
      expect(
        await lookForGarminDives(
          client: paged,
          key: 'key',
          store: store,
          earliest: naive(2026, 9, 21, 12),
        ),
        100,
      );
      expect(asked, [0, 50]);
      expect(store.garminList(), hasLength(100));
    },
  );
}
