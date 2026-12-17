// One dive read by itself out of a large Subsurface log (spec §10.187):
// the same dive the whole file gives, without reading the others.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/dive_index.dart';
import 'package:uwmedia_app/core/parsers/subsurface_slice.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/engine/dive_cache.dart';
import 'package:uwmedia_app/engine/log_files.dart';

String _two(int n) => n.toString().padLeft(2, '0');

// A dive of [samples] samples on day [day] at [hour]; [model] tells two
// dives of one start apart.
String _dive(int day, int hour, int samples, {String model = 'X'}) {
  final lines = [
    for (var t = 0; t < samples; t++)
      "<sample time='${t ~/ 60}:${_two(t % 60)} min' "
          "depth='${10 + day + (t % 7) / 10} m' pressure0='${200 - t / 100} bar' />",
  ];
  return "<dive number='$day' divesiteid='abc' date='2026-01-${_two(day)}' "
      "time='${_two(hour)}:00:00'><cylinder o2='21.0%' description='AL80' />"
      "<divecomputer model='$model'>${lines.join()}</divecomputer></dive>";
}

Uint8List _log(List<String> dives) => Uint8List.fromList(
  utf8.encode(
    "<divelog program='subsurface' version='3'><settings>"
    "<divecomputerid model='X' deviceid='1'/></settings><divesites>"
    "<site uuid='abc' name='Reef' gps='58.100000 11.300000'/></divesites>"
    "<dives><trip date='2026-01-01' time='10:00:00'>${dives.first}</trip>"
    '${dives.skip(1).join()}</dives></divelog>',
  ),
);

String _sig(Dive d) =>
    '${d.startTime} ${d.endTime} ${d.device} ${d.startLatitude} ${d.maxDepth} '
    '${d.waypoints.map((w) => '${w.timeSinceStart}/${w.depth}').join(',')}';

void main() {
  test('the document without the other dives', () {
    final log = _log([_dive(1, 10, 3), _dive(2, 9, 3), _dive(3, 8, 3)]);
    final cut = utf8.decode(subsurfaceWithDive(log, '2026-01-02', '09:00:00')!);
    expect(cut, contains("date='2026-01-02'"));
    expect(cut, isNot(contains("date='2026-01-01' time='10:00:00'><cyl")));
    expect(cut, isNot(contains("date='2026-01-03'")));
    // What is not a dive stays: the settings, the sites, the trip.
    expect(cut, contains('<divecomputerid'));
    expect(cut, contains("<site uuid='abc'"));
    expect(cut, contains('<trip '));
    // No dive then: the whole file is to be read.
    expect(subsurfaceWithDive(log, '2026-01-02', '09:00:01'), isNull);
    expect(
      subsurfaceWithDive(Uint8List.fromList(utf8.encode('<uddf/>')), 'a', 'b'),
      isNull,
    );
  });

  group('out of a file', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('one_dive_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('a large log: the dive as the whole file gives it', () {
      // Two dives start at the same second (one dive on two computers).
      final dives = [
        for (var day = 1; day <= 12; day++) _dive(day, 10, 6000),
        _dive(5, 10, 5000, model: 'Y'),
      ];
      final path = p.join(tmp.path, 'all.ssrf');
      File(path).writeAsBytesSync(_log(dives));
      expect(File(path).lengthSync(), greaterThan(oneDiveFromBytes));
      final tanks = TankConfig();
      final whole = parseLogFileAt(path, tanks).dives!;
      expect(whole, hasLength(13));
      for (final want in [whole[0], whole[4], whole[11], whole[12]]) {
        final one = parseOneDiveAt(
          path,
          tanks,
          start: want.startTime,
          end: want.endTime,
          samples: want.waypoints.length,
        )!;
        expect(_sig(one), _sig(want));
        expect(one.logPath, path);
        expect(one.logFilename, 'all.ssrf');
      }
      expect(
        parseOneDiveAt(
          path,
          tanks,
          start: naive(2026, 2, 1, 10),
          end: naive(2026, 2, 1, 11),
          samples: 1,
        ),
        isNull,
      );
    });

    test('a small log is read whole', () {
      final path = p.join(tmp.path, 'small.ssrf');
      File(path).writeAsBytesSync(_log([_dive(1, 10, 30)]));
      expect(
        parseOneDiveAt(
          path,
          TankConfig(),
          start: naive(2026, 1, 1, 10),
          end: naive(2026, 1, 1, 10, 0, 29),
          samples: 30,
        ),
        isNull,
      );
    });

    test(
      'the cache: a dive is read once, and not when its log is held',
      () async {
        final path = p.join(tmp.path, 'all.ssrf');
        File(path).writeAsStringSync('x');
        final asked = <DateTime>[];
        final dive = Dive(
          startTime: naive(2026, 1, 1, 10),
          endTime: naive(2026, 1, 1, 11),
          waypoints: [],
        );
        final cache = DiveCache(
          parser: (paths, tanks) async => [
            for (final _ in paths) (dives: [dive], reason: null, raw: null),
          ],
          oneParser: (path, tanks, entry) async {
            asked.add(entry.start);
            return dive;
          },
        );
        final tanks = TankConfig();
        final entry = DiveEntry.of(dive, path: path, at: 0);
        expect(await cache.one(entry, tanks), same(dive));
        expect(await cache.one(entry, tanks), same(dive));
        expect(asked, hasLength(1));
        // The file changed: read again.
        File(path).writeAsStringSync('more');
        expect(await cache.one(entry, tanks), same(dive));
        expect(asked, hasLength(2));
        // The whole log is held: its dives are there already.
        await cache.files([path], tanks);
        expect(await cache.one(entry, tanks), isNull);
        expect(asked, hasLength(2));
      },
    );
  });
}
