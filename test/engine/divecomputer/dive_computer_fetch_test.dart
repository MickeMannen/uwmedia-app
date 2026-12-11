// "Download from a dive computer" (lib/engine/divecomputer/
// dive_computer_fetch.dart, spec §10.130) with a made-up radio and a
// made-up download: the dives kept as UDDF logs the app reads, a dive
// never twice, only newer dives asked for the next time, and what an end
// that is no success says.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/engine/divecomputer/ble_link.dart';
import 'package:uwmedia_app/engine/divecomputer/dive_computer_download.dart';
import 'package:uwmedia_app/engine/divecomputer/dive_computer_fetch.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/pages/dive_logs/dive_logs_page.dart';

Map<String, dynamic> dive(String start, String fingerprint) => {
  'fingerprint': fingerprint,
  'datetime': start,
  'gasmixes': [
    {'o2': 0.32, 'he': 0.0},
  ],
  'samples': [
    for (var t = 0; t <= 600; t += 10)
      {'t': t * 1000, 'd': t < 300 ? t / 20.0 : (600 - t) / 20.0, 'c': 20.0},
  ],
};

class FakeLink implements DiveComputerLink {
  final sent = <Uint8List>[];
  final incoming = StreamController<Uint8List>.broadcast();
  bool closed = false;

  @override
  Stream<Uint8List> get packets => incoming.stream;

  @override
  Future<void> write(Uint8List bytes) async => sent.add(bytes);

  @override
  Future<void> close() async {
    closed = true;
    await incoming.close();
  }
}

class FakeRadio implements DiveComputerRadio {
  final link = FakeLink();
  String? refuses;

  /// What a look around finds, or why it cannot look.
  List<FoundComputer> near = [];
  String? cannotLook;

  @override
  Stream<FoundComputer> scan() => cannotLook != null
      ? Stream.error(DiveComputerException(cannotLook!))
      // The same computer is heard more than once.
      : Stream.fromIterable([...near, ...near]);

  @override
  Future<DiveComputerLink> connect(FoundComputer computer) async {
    if (refuses != null) {
      throw DiveComputerException(refuses!);
    }
    return link;
  }
}

/// A download that says what it is told to, newest dive first.
class FakeDownload implements DiveDownload {
  FakeDownload(this.dives, this.end, this.fingerprint);

  final List<Map<String, dynamic>> dives;
  final DcDone end;
  final Uint8List? fingerprint;
  final _events = StreamController<DcEvent>.broadcast(sync: true);
  bool cancelled = false;

  @override
  Stream<DcEvent> get events => _events.stream;

  @override
  void received(Uint8List packet) {}

  @override
  void cancel() => cancelled = true;

  @override
  Future<DcDone> run() async {
    _events.add(const DcDevice(11, 93, 0x1A2B3C4D));
    for (final (i, dive) in dives.indexed) {
      // The dives after the mark only, as the library does it.
      if (fingerprint != null &&
          dive['fingerprint'] ==
              fingerprint!
                  .map((b) => b.toRadixString(16).padLeft(2, '0'))
                  .join()) {
        break;
      }
      _events
        ..add(DcProgress(i + 1, dives.length))
        ..add(DcDive(dive));
      await Future<void>.delayed(Duration.zero);
    }
    _events.add(end);
    await _events.close();
    return end;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late LogStore store;
  late FakeRadio radio;
  const FoundComputer perdix = (
    id: 'AA:BB',
    name: 'Perdix 2',
    model: (index: 7, vendor: 'Shearwater', product: 'Perdix 2', ble: true),
  );
  const ok = DcDone(0, 0, 'success');

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uwmedia_dcfetch_');
    store = LogStore(Directory(p.join(tmp.path, 'kept')));
    radio = FakeRadio();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  DiveComputerFetch fetchOf(
    List<Map<String, dynamic>> dives, {
    DcDone end = ok,
    List<Uint8List?>? marks,
  }) => DiveComputerFetch(
    radio: radio,
    store: store,
    download: ({required model, required name, required write, fingerprint}) {
      expect(model, 7);
      expect(name, 'Perdix 2');
      marks?.add(fingerprint);
      return FakeDownload(dives, end, fingerprint);
    },
  );

  test(
    'the dives kept as logs the app reads; only newer ones next time',
    () async {
      final said = <String>[];
      final marks = <Uint8List?>[];
      final dives = [
        dive('2026-11-09T13:00:00', '0b'),
        dive('2026-11-09T10:15:00', '0a'),
      ];
      var done = await fetchOf(
        dives,
        marks: marks,
      ).run(perdix, onStatus: said.add);
      expect(done.kept, [
        'Shearwater_Perdix_2_1A2B3C4D_2026-11-09_130000.uddf',
        'Shearwater_Perdix_2_1A2B3C4D_2026-11-09_101500.uddf',
      ]);
      expect(done.summary('Perdix 2'), '2 dives downloaded from Perdix 2.');
      expect(said.first, 'Connecting to Perdix 2…');
      expect(
        said,
        contains('Downloading from Perdix 2: 100 %, 1 dives so far…'),
      );
      expect(radio.link.closed, isTrue);
      // No mark the first time; the newest dive's is kept.
      expect(marks, [null]);
      expect(store.diveComputerMarks(), {'AA:BB': '0b'});
      // The logs are dives to the app, of this computer.
      final listed = store.summaries(TankConfig()).dives;
      expect(listed, hasLength(2));
      expect(listed.first.device, 'Perdix 2');
      expect(listed.map((d) => d.seconds).toSet(), {600});
      // The marks' file is no log.
      expect(store.files(), hasLength(2));

      // A new dive on the computer: asked for from the mark, one comes.
      dives.insert(0, dive('2026-11-10T09:00:00', '0c'));
      done = await fetchOf(dives, marks: marks).run(perdix);
      expect(marks.last, [0x0b]);
      expect(done.kept, [
        'Shearwater_Perdix_2_1A2B3C4D_2026-11-10_090000.uddf',
      ]);
      expect(store.diveComputerMarks()['AA:BB'], '0c');
      // Nothing new.
      done = await fetchOf(dives).run(perdix);
      expect(done.summary('Perdix 2'), 'No new dives on Perdix 2.');
      // All of them again: the logs kept already are not kept twice.
      done = await fetchOf(dives, marks: marks).run(perdix, all: true);
      expect(marks.last, isNull);
      expect(done.kept, isEmpty);
      expect(done.had, 3);
      expect(
        done.summary('Perdix 2'),
        '0 dives downloaded from Perdix 2, 3 kept already.',
      );
    },
  );

  test(
    'an end that is no success: what came stays, the mark does not move',
    () async {
      final done = await fetchOf([
        dive('2026-11-09T13:00:00', '0b'),
      ], end: const DcDone(-7, 1, 'timeout')).run(perdix);
      expect(done.kept, hasLength(1));
      expect(done.stopped, contains('stopped answering'));
      expect(store.diveComputerMarks(), isEmpty);
      expect(
        done.summary('Perdix 2'),
        startsWith('1 dive downloaded from Perdix 2. Perdix 2 stopped'),
      );
      // What each end says.
      expect(
        diveComputerEndWords(const DcDone(-10, 0, 'cancelled'), 'X'),
        'Stopped.',
      );
      expect(
        diveComputerEndWords(const DcDone(-6, 0, 'io'), 'X'),
        contains('lost'),
      );
      expect(
        diveComputerEndWords(const DcDone(-8, 0, 'protocol error'), 'X'),
        contains('protocol error'),
      );
      expect(
        diveComputerEndWords(const DcDone(-1, 0, 'u'), 'X'),
        contains('not supported'),
      );
      expect(
        diveComputerEndWords(const DcDone(-3, 0, 'out of memory'), 'X'),
        contains('out of memory'),
      );
    },
  );

  test('not connected, and a dive that cannot be written', () async {
    radio.refuses = 'Perdix 2 could not be connected to.';
    var done = await fetchOf([]).run(perdix);
    expect(done.stopped, 'Perdix 2 could not be connected to.');
    expect(
      done.summary('Perdix 2'),
      '0 dives downloaded from Perdix 2. Perdix 2 could not be connected to.',
    );
    radio.refuses = null;
    done = await fetchOf([
      {
        'fingerprint': '0d',
        'datetime': '2026-11-11T09:00:00',
        'samples': <Object>[],
      },
    ]).run(perdix);
    expect(done.unread, 1);
    expect(done.kept, isEmpty);
  });

  // Asked about before the desktop app closes (spec §10.157). The
  // page's controller as the page makes it, with the app's jobs.
  test('the Dive Logs page: a download is a job of the app, over when it '
      'is, also one that fails, and stopped with the app', () async {
    final services = AppServices(
      capabilities: const Capabilities(desktop: true),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
    );
    var end = ok;
    var dives = [dive('2026-11-09T13:00:00', '0b')];
    final during = <List<String>>[];
    FakeDownload? going;
    final c = DiveLogsController(
      store: store,
      tanks: TankConfig.new,
      radio: radio,
      jobs: services.jobs,
      download: ({required model, required name, required write, fingerprint}) {
        during.add(services.jobs.names);
        return going = FakeDownload(dives, end, fingerprint);
      },
    );
    expect(services.jobs.names, isEmpty);
    await c.downloadFrom(perdix);
    expect(during, [
      ['Dive computer download'],
    ]);
    expect(c.computerStatus, '1 dive downloaded from Perdix 2.');
    expect(services.jobs.names, isEmpty);

    // One that fails.
    end = const DcDone(-7, 0, 'timeout');
    await c.downloadFrom(perdix);
    expect(during.length, 2);
    expect(c.downloading, isFalse);
    expect(c.computerStatus, contains('stopped answering'));
    expect(services.jobs.names, isEmpty);

    // The app closed meanwhile: the download is told to stop.
    end = ok;
    dives = [
      dive('2026-11-11T13:00:00', '0d'),
      dive('2026-11-10T13:00:00', '0c'),
    ];
    final download = c.downloadFrom(perdix);
    // Until the dives are coming.
    while (during.length < 3) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(services.jobs.names, ['Dive computer download']);
    await services.jobs.stopAll();
    await download;
    expect(going!.cancelled, isTrue);
    expect(services.jobs.names, isEmpty);
    c.dispose();
  });

  test('the Dive Logs page: a look around, then a download', () async {
    final changed = <int>[];
    final c = DiveLogsController(
      store: store,
      tanks: TankConfig.new,
      radio: radio,
      onChanged: () => changed.add(1),
      download: ({
        required model,
        required name,
        required write,
        fingerprint,
      }) => FakeDownload([dive('2026-11-09T13:00:00', '0b')], ok, fingerprint),
    );
    // Bluetooth off: said, and the look is over.
    radio.cannotLook = 'Bluetooth is off. Turn it on and try again.';
    c.lookForComputers();
    await Future<void>.delayed(Duration.zero);
    expect(c.looking, isFalse);
    expect(c.computerStatus, 'Bluetooth is off. Turn it on and try again.');

    radio
      ..cannotLook = null
      ..near = [perdix];
    c.lookForComputers();
    expect(c.looking, isTrue);
    expect(c.computerStatus, 'Searching - keep dive computer on and close.');
    await Future<void>.delayed(Duration.zero);
    // Listed once.
    expect(c.nearby, [perdix]);
    c.stopLooking();
    expect(c.looking, isFalse);
    expect(c.computerStatus, '');

    // The screen kept on while it downloads, as for a run, and let go.
    final screen = <Object?>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('uwmedia/screen');
    messenger.setMockMethodCallHandler(channel, (call) async {
      screen.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await c.downloadFrom(perdix);
    expect(screen, [true, false]);
    expect(c.downloading, isFalse);
    expect(c.computerStatus, '1 dive downloaded from Perdix 2.');
    expect(changed, hasLength(1));
    expect(c.dives.single.device, 'Perdix 2');
    // Again: nothing new, and the logs are not told as changed.
    await c.downloadFrom(perdix);
    expect(c.computerStatus, 'No new dives on Perdix 2.');
    expect(changed, hasLength(1));

    // Nothing near.
    radio.near = [];
    c.lookForComputers();
    await Future<void>.delayed(Duration.zero);
    c.stopLooking();
    expect(c.computerStatus, contains('No dive computer found'));
    // A page without a radio does nothing.
    final none = DiveLogsController(store: store, tanks: TankConfig.new)
      ..lookForComputers();
    expect(none.looking, isFalse);
    c.dispose();
    none.dispose();
  });
}
