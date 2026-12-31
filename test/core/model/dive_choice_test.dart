// Which log counts when two computers logged the same dive
// (lib/core/model/dive_choice.dart, spec §10.129): the order of
// preference, a dive chosen by hand, and what is left alone.
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/model/dive_choice.dart';
import 'package:uwmedia_app/core/model/log_source.dart';

DateTime at(int hour, int minute, [int second = 0]) =>
    DateTime.utc(2026, 11, 9, hour, minute, second);

DiveSpan span(String file, DateTime start, int minutes, String device) =>
    (file: file, start: start, seconds: minutes * 60, device: device);

void main() {
  // One dive at 10:00 on three computers, another at 13:00 on one.
  final dives = [
    span('mk3i.fit', at(10, 0), 50, 'Descent Mk3i'),
    span('x50i.fit', at(10, 0, 40), 49, 'descent_x50i'),
    span('petrel.xml', at(10, 2), 47, 'Petrel 3'),
    span('alone.fit', at(13, 0), 40, 'Descent Mk3i'),
  ];

  test('a computer\'s name, however a log writes it', () {
    expect(deviceKey('Descent X50i'), deviceKey('descent_x50i'));
    expect(deviceKey(null), '');
    const choice = DiveChoice(prefer: ['Descent X50i', 'Petrel 3']);
    expect(choice.rank('descent_x50i'), 0);
    expect(choice.rank('Petrel 3'), 1);
    expect(choice.rank('Descent Mk3i'), isNull);
    expect(choice.rank(''), isNull);
  });

  test('one dive on two computers: most of the shorter one shared', () {
    final a = span('a.fit', at(10, 0), 50, 'x');
    // Two minutes later, another maker's: the same dive.
    expect(isOneDiveOnTwo(a, span('b.xml', at(10, 2), 47, 'y')), isTrue);
    // The next dive of the day, and one that begins as this one ends.
    expect(isOneDiveOnTwo(a, span('b.fit', at(12, 0), 50, 'y')), isFalse);
    expect(isOneDiveOnTwo(a, span('b.fit', at(10, 45), 50, 'y')), isFalse);
    // A short dive inside a long one is the same dive.
    expect(isOneDiveOnTwo(a, span('b.fit', at(10, 20), 10, 'y')), isTrue);
    // Two dives of one file are never one dive, nor a dive of no length.
    expect(isOneDiveOnTwo(a, span('a.fit', at(10, 1), 50, 'x')), isFalse);
    expect(isOneDiveOnTwo(a, span('b.fit', at(10, 1), 0, 'y')), isFalse);
  });

  test('no order and nothing chosen: the groups are told, all count', () {
    final said = chooseDives(dives, const DiveChoice());
    expect(said.lost, isEmpty);
    expect(said.others[0], [1, 2]);
    expect(said.others[1], [0, 2]);
    expect(said.others[3], isEmpty);
  });

  test('the order: the computer highest in it counts', () {
    var said = chooseDives(
      dives,
      const DiveChoice(prefer: ['Descent X50i', 'Descent Mk3i']),
    );
    // The X50i's log counts; the Mk3i's and the Petrel's (not in the
    // order) do not. The dive logged once is not touched.
    expect(said.lost, {0: 1, 2: 1});
    // The Mk3i first.
    said = chooseDives(
      dives,
      const DiveChoice(prefer: ['Descent Mk3i', 'Descent X50i']),
    );
    expect(said.lost, {1: 0, 2: 0});
    // An order that names none of the group's computers says nothing.
    said = chooseDives(dives, const DiveChoice(prefer: ['Perdix']));
    expect(said.lost, isEmpty);
    // Two logs of the wanted computer both stay (the richer copy is the
    // dive manager's to pick).
    final twice = [
      ...dives,
      span('x50i.uddf', at(10, 0, 40), 49, 'Descent X50i'),
    ];
    said = chooseDives(twice, const DiveChoice(prefer: ['Descent X50i']));
    expect(said.lost.keys, unorderedEquals([0, 2]));
  });

  test('a dive chosen by hand goes before the order', () {
    final choice = DiveChoice(
      prefer: const ['Descent X50i'],
      use: {diveChoiceKey('petrel.xml', at(10, 2))},
    );
    final said = chooseDives(dives, choice);
    expect(said.lost, {0: 2, 1: 2});
    // Kept and read again.
    final again = DiveChoice.fromJson(choice.toJson());
    expect(again.prefer, ['Descent X50i']);
    expect(again.use, choice.use);
    expect(DiveChoice.fromJson('x').isEmpty, isTrue);
    expect(
      DiveChoice.fromJson({
        'prefer': 3,
        'use': [1, 'a'],
      }).use,
      {'a'},
    );
  });

  test('a chain of logs is one group', () {
    // A long log that two short ones each share most of themselves with.
    final chain = [
      span('long.fit', at(10, 0), 60, 'A'),
      span('first.fit', at(10, 0), 20, 'B'),
      span('second.fit', at(10, 35), 20, 'C'),
    ];
    final said = chooseDives(chain, const DiveChoice(prefer: ['A']));
    expect(said.lost, {1: 0, 2: 0});
  });
  test('where a log came from, by the name it is kept under '
      '(spec §10.280)', () {
    expect(logSourceOf('12345678901_ACTIVITY.fit'), LogSource.garmin);
    expect(logSourceOf('/logs/12345678901_ACTIVITY.fit'), LogSource.garmin);
    expect(logSourceOf(subsurfaceCloudLogFile), LogSource.subsurfaceCloud);
    expect(
      logSourceOf('Shearwater_Perdix_2_1A2B3C4D_2026-11-09_101500.uddf'),
      LogSource.computer,
    );
    for (final name in ['reef.fit', 'dives.ssrf', 'export.uddf', 'log.xml']) {
      expect(logSourceOf(name), LogSource.imported, reason: name);
    }
    expect(LogSource.byId('garmin'), LogSource.garmin);
    expect(LogSource.byId('nothing'), isNull);
  });

  test('the order of the sources: after the computers\' order, before '
      'nothing chosen (spec §10.280)', () {
    // One dive three ways: fetched from Garmin, in Subsurface's cloud
    // and as a file imported; and a dive that came one way.
    final ways = [
      span('111_ACTIVITY.fit', at(10, 0), 50, 'Descent Mk3i'),
      span(subsurfaceCloudLogFile, at(10, 0, 20), 50, 'Descent Mk3i'),
      span('export.uddf', at(10, 1), 49, 'Descent Mk3i'),
      span('222_ACTIVITY.fit', at(14, 0), 40, 'Descent Mk3i'),
    ];
    // No order: all count (the richer copy is the manager's to choose).
    expect(chooseDives(ways, const DiveChoice()).lost, isEmpty);
    expect(const DiveChoice(sources: ['garmin']).isEmpty, isFalse);
    // The cloud first: its log counts, the others are put aside.
    final cloudFirst = chooseDives(
      ways,
      const DiveChoice(sources: ['subsurface_cloud', 'garmin', 'imported']),
    );
    expect(cloudFirst.lost, {0: 1, 2: 1});
    // A source outside the order comes after those in it.
    expect(chooseDives(ways, const DiveChoice(sources: ['imported'])).lost, {
      0: 2,
      1: 2,
    });
    // Sources that are none of the group's: left whole.
    expect(
      chooseDives(ways, const DiveChoice(sources: ['computer'])).lost,
      isEmpty,
    );
    // A dive chosen by hand goes before it.
    expect(
      chooseDives(
        ways,
        DiveChoice(
          sources: const ['subsurface_cloud'],
          use: {diveChoiceKey('export.uddf', at(10, 1))},
        ),
      ).lost,
      {0: 2, 1: 2},
    );
    // The computers' order goes first, the sources' among what is left.
    final two = [
      span('111_ACTIVITY.fit', at(10, 0), 50, 'Descent Mk3i'),
      span(subsurfaceCloudLogFile, at(10, 0, 20), 50, 'Descent Mk3i'),
      span('petrel.xml', at(10, 2), 47, 'Petrel 3'),
    ];
    expect(
      chooseDives(
        two,
        const DiveChoice(
          prefer: ['Descent Mk3i'],
          sources: ['imported', 'subsurface_cloud'],
        ),
      ).lost,
      {2: 0, 0: 1},
    );
    // Kept and read again.
    final kept = DiveChoice.fromJson(
      const DiveChoice(prefer: ['A'], sources: ['garmin', 'imported']).toJson(),
    );
    expect(kept.sources, ['garmin', 'imported']);
    expect(kept.prefer, ['A']);
    expect(
      const DiveChoice(prefer: ['A']).toJson().containsKey('sources'),
      isFalse,
    );
    expect(kept.withOrder(sources: const []).prefer, ['A']);
    expect(kept.withUse({'x'}).sources, ['garmin', 'imported']);
  });
}
