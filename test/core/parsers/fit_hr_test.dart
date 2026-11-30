// A heart-rate strap's stored beats merged into a FIT file's records (spec
// §10.18) against the Python FIT SDK: the invented files of
// tool/python_reference/fit_hr_fixture.py, with the heart rate the SDK
// puts on each record, and a file built here by hand.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/parsers/fit_hr.dart';
import 'package:uwmedia_app/core/parsers/fit_reader.dart';
import 'package:uwmedia_app/core/parsers/fit_records.dart';
import 'package:uwmedia_app/core/parsers/garmin.dart';

import '../../helpers/python_reference.dart';

final Map<String, dynamic> _reference = pythonReference('dives/fit_hr.json');
final List<Map<String, dynamic>> _cases = jsonObjects(_reference['cases']);

Map<String, dynamic> _case(String name) =>
    _cases.singleWhere((c) => c['name'] == name);

Uint8List _bytes(Map<String, dynamic> c) =>
    base64Decode(c['fit_base64'] as String);

/// A FIT file of [records] (each a definition or data message with its
/// header byte), with a 12-byte header and the checksum.
Uint8List _fitFile(List<List<int>> records) {
  final body = [for (final r in records) ...r];
  final out = BytesBuilder()
    ..add([12, 0x20, 0, 0])
    ..add(
      (ByteData(
        4,
      )..setUint32(0, body.length, Endian.little)).buffer.asUint8List(),
    )
    ..add('.FIT'.codeUnits)
    ..add(body);
  final crc = fitCrc(out.toBytes());
  out.add([crc & 0xFF, crc >> 8]);
  return out.takeBytes();
}

/// A big-endian definition of message [mesgNum] as local type [local].
List<int> _definition(int local, int mesgNum, List<FitFieldLayout> fields) => [
  0x40 | local,
  0,
  1,
  mesgNum >> 8,
  mesgNum & 0xFF,
  fields.length,
  for (final f in fields) ...[f.num, f.size, f.base],
];

List<int> _u32(int value) => [
  (value >> 24) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 8) & 0xFF,
  value & 0xFF,
];

List<int> _u16(int value) => [(value >> 8) & 0xFF, value & 0xFF];

void main() {
  test('the fixture is of the SDK the Python app decoded with', () {
    expect(_reference['sdk'], '21.221.0');
    expect(_cases, hasLength(16));
  });

  group('the records get the heart rate the Python SDK gives them', () {
    for (final c in _cases) {
      test('${c['name']}: ${c['what']}', () {
        final messages = readFitMessages(_bytes(c));
        expect([
          for (final r in messages['record_mesgs']!) r['heart_rate'],
        ], c['heart_rates']);
      });
    }
  });

  group('the hr messages are read as the Python SDK reads them', () {
    for (final c in _cases) {
      // Python's decoder has the messages of a file with a wrong
      // checksum as well; here they are not read for the merge.
      final refused = c['name'] == 'wrong_checksum';
      test('${c['name']}', () {
        final messages = readFitMessages(_bytes(c));
        final hr = messages['hr_mesgs'] ?? const <FitMesg>[];
        expect(hr, hasLength(refused ? 0 : c['hr_mesgs'] as int));
        if (refused) {
          expect(() => readHrMessages(_bytes(c)), throwsFormatException);
          return;
        }
        expect([
          for (final m in hr) m['event_timestamp'],
        ], c['event_timestamps']);
        expect([
          for (final m in hr) m['fractional_timestamp'],
        ], c['fractional_timestamps']);
      });
    }
  });

  test('a dive has the strap\'s heart rate on its waypoints', () {
    for (final name in ['plain', 'own_heart_rate', 'dropouts', 'time256']) {
      final c = _case(name);
      final dive = parseGarmin(_bytes(c), '$name.fit').single;
      expect(
        [for (final wp in dive.waypoints) wp.heartRate],
        c['heart_rates'],
        reason: name,
      );
    }
    // Where the strap had no beat a record has no heart rate: null, not 0
    // (spec §10.8).
    final dropouts = parseGarmin(_bytes(_case('dropouts')), 'd.fit').single;
    expect(dropouts.waypoints.where((wp) => wp.heartRate == null), isNotEmpty);
    expect(dropouts.waypoints.where((wp) => wp.heartRate == 0), isEmpty);
  });

  test('the merge leaves a file without hr messages alone', () {
    final messages = readFitMessages(_bytes(_case('no_strap')));
    expect(messages.containsKey('hr_mesgs'), isFalse);
  });

  test('a big-endian file built by hand: one beat a second', () {
    const start = 1150000000;
    // Records every second without a heart rate; a timed first hr message
    // and one beat a second after it with full event times, then eight
    // more as 12-bit event times.
    final records = <List<int>>[
      _definition(0, 20, [
        (num: 253, size: 4, base: 0x86),
        (num: 92, size: 4, base: 0x86),
      ]),
      for (var i = 0; i < 20; i++) [0, ..._u32(start + i), ..._u32(5000)],
      _definition(1, 132, [
        (num: 253, size: 4, base: 0x86),
        (num: 0, size: 2, base: 0x84),
        (num: 6, size: 1, base: 0x02),
        (num: 9, size: 4, base: 0x86),
      ]),
      // 0.5 s after `start`, at 100 s on the strap's clock, 60 bpm.
      [1, ..._u32(start), ..._u16(16384), 60, ..._u32(100 * 1024)],
      _definition(2, 132, [
        (num: 6, size: 1, base: 0x02),
        (num: 9, size: 4, base: 0x86),
      ]),
      for (var i = 1; i <= 5; i++) [2, 60 + i, ..._u32((100 + i) * 1024)],
      _definition(3, 132, [
        (num: 6, size: 8, base: 0x02),
        (num: 10, size: 12, base: 0x0D),
      ]),
      [
        3,
        for (var i = 6; i <= 13; i++) 60 + i,
        // Eight 12-bit values, lowest bits first: two in three bytes.
        for (var i = 6; i <= 13; i += 2)
          ...() {
            final a = ((100 + i) * 1024) & 0xFFF;
            final b = ((101 + i) * 1024) & 0xFFF;
            return [a & 0xFF, (a >> 8) | ((b & 0xF) << 4), b >> 4];
          }(),
      ],
    ];
    final bytes = _fitFile(records);
    final hr = readHrMessages(bytes);
    expect(hr, hasLength(7));
    expect(hr.first, {
      'timestamp': start,
      'fractional_timestamp': 0.5,
      'filtered_bpm': 60,
      'event_timestamp': 100.0,
    });
    expect(hr.last['event_timestamp'], [
      for (var i = 6; i <= 13; i++) 100.0 + i,
    ]);

    // The beats are at start + 0.5, + 1.5, ... + 13.5 with 60, 61, ... 73
    // bpm, each carried forward every 250 ms until the next. The record at
    // start + n has the beats after start + n - 1: the beat at n - 0.5 and
    // two of its fills, so that beat's rate. The record at `start` has no
    // beat before it, and the one at start + 14 has beats but none after
    // them, where the SDK sets nothing; nor do the records after it. (The
    // Python SDK gives the same for these bytes.)
    final messages = readFitMessages(bytes);
    expect(
      [for (final r in messages['record_mesgs']!) r['heart_rate']],
      [
        null,
        for (var i = 0; i <= 12; i++) 60 + i,
        for (var i = 14; i < 20; i++) null,
      ],
    );
  });
}
