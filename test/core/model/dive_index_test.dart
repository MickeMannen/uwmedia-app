import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/dive_choice.dart';
import 'package:uwmedia_app/core/model/dive_index.dart';
import 'package:uwmedia_app/core/model/dive_manager.dart';

Dive _dive(
  DateTime start,
  int seconds, {
  required String path,
  String? format,
  String? maker,
  String? device,
  int samples = 0,
}) => Dive(
  startTime: start,
  endTime: start.add(Duration(seconds: seconds)),
  waypoints: [
    for (var i = 0; i < samples; i++)
      Waypoint(
        timestamp: start.add(Duration(seconds: i)),
        timeSinceStart: i,
        depth: 1,
      ),
  ],
  logFormat: format,
  manufactor: maker,
  device: device,
  logPath: path,
  logFilename: path.split('/').last,
);

List<DiveEntry> _entries(List<Dive> dives) {
  final seen = <String, int>{};
  return [
    for (final dive in dives)
      DiveEntry.of(
        dive,
        path: dive.logPath!,
        at: seen.update(dive.logPath!, (n) => n + 1, ifAbsent: () => 0),
      ),
  ];
}

void main() {
  final day = DateTime.utc(2026, 10, 1, 9);

  test('an entry says of a dive what the matching needs', () {
    final dive = _dive(
      day,
      1800,
      path: '/logs/a b.fit',
      format: 'fit',
      maker: 'Garmin',
      device: 'Descent Mk3i',
      samples: 4,
    );
    final entry = DiveEntry.of(dive, path: dive.logPath!, at: 2);
    expect(entry.logFilename, 'a b.fit');
    expect(entry.duration, dive.duration);
    expect(entry.samples, 4);
    expect(entry.at, 2);
    expect(entry.span, diveSpanOf(dive));
    expect(
      DiveEntry.of(dive, path: r'C:\logs\x.fit', at: 0).logFilename,
      'x.fit',
    );
  });

  test('found as the manager finds: half an hour before, to the end', () {
    final index = DiveIndex()
      ..add(_entries([_dive(day, 1800, path: '/l/a.fit', format: 'fit')]));
    expect(index.find(day.subtract(const Duration(minutes: 31))), isNull);
    expect(index.find(day.subtract(const Duration(minutes: 30))), isNotNull);
    expect(index.find(day.add(const Duration(seconds: 1800))), isNotNull);
    expect(index.find(day.add(const Duration(seconds: 1801))), isNull);
    expect(DiveIndex().find(day), isNull);
    expect(DiveIndex().nearest(day), isNull);
    expect(index.nearest(day.add(const Duration(days: 9)))!.start, day);
  });

  test('the same dives and the same answers as the manager', () {
    // Dives as a diver's logs have them: the same dive in two formats,
    // two computers on one dive, copies that start within the minute,
    // and plain ones; in a mixed order.
    final random = Random(7);
    const formats = ['fit', 'uddf', 'shearwater_csv', 'subsurface_xml', null];
    const makers = ['Garmin', 'Shearwater Research, Inc', 'shearwater', null];
    for (var round = 0; round < 40; round++) {
      final dives = <Dive>[];
      for (var n = 0; n < 60; n++) {
        final start = day.add(
          Duration(hours: random.nextInt(40), seconds: random.nextInt(90)),
        );
        final copies = 1 + random.nextInt(3);
        for (var c = 0; c < copies; c++) {
          dives.add(
            _dive(
              start.add(Duration(seconds: random.nextInt(100) - 50)),
              1500 + random.nextInt(3) * 600,
              path: '/l/${random.nextInt(50)}.log',
              format: formats[random.nextInt(formats.length)],
              maker: makers[random.nextInt(makers.length)],
              device: 'D${random.nextInt(3)}',
              samples: random.nextInt(4),
            ),
          );
        }
      }
      dives.shuffle(random);
      final manager = DiveManager()..addDives(dives);
      final index = DiveIndex()..add(_entries(dives));
      expect(
        [for (final e in index.dives.values) (e.path, e.start, e.end)],
        [
          for (final d in manager.dives.values)
            (d.logPath, d.startTime, d.endTime),
        ],
        reason: 'round $round',
      );
      for (var t = 0; t < 200; t++) {
        final time = day.add(Duration(minutes: random.nextInt(42 * 60) - 60));
        final dive = manager.findDiveForTimestamp(time);
        final entry = index.find(time);
        expect(
          entry == null ? null : (entry.path, entry.start),
          dive == null ? null : (dive.logPath, dive.startTime),
          reason: 'round $round, $time',
        );
      }
    }
  });

  test('two computers on one dive: the choice, as with the dives', () {
    final dives = [
      _dive(day, 3000, path: '/l/mk3i.fit', format: 'fit', device: 'Mk3i'),
      _dive(
        day.add(const Duration(seconds: 70)),
        2900,
        path: '/l/x50i.fit',
        format: 'fit',
        device: 'X50i',
      ),
      _dive(
        day.add(const Duration(days: 1)),
        2000,
        path: '/l/next.fit',
        format: 'fit',
        device: 'Mk3i',
      ),
    ];
    for (final choice in [
      const DiveChoice(),
      const DiveChoice(prefer: ['X50i', 'Mk3i']),
      const DiveChoice(prefer: ['Mk3i']),
      DiveChoice(prefer: const ['X50i'], use: {diveChoiceKey('mk3i.fit', day)}),
    ]) {
      expect(
        [for (final e in chosenEntries(_entries(dives), choice)) e.path],
        [for (final d in chosenDives(dives, choice)) d.logPath],
      );
    }
  });
}
