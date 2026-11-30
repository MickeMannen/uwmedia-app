// The owner's real Garmin FIT logs with heart rate under
// test_data/logs/fit_hr (never in git). They are a Descent's own logs:
// the heart rate is in every record's `heart_rate` and there are no `hr`
// messages of a strap that stores and forwards, so every waypoint has the
// record's value and the merge (spec §10.18) has nothing to do.
@Tags(['requires_media'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/parsers/fit_hr.dart';
import 'package:uwmedia_app/core/parsers/fit_reader.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';

import '../../helpers/test_data.dart';

void main() {
  const folder = 'logs/fit_hr';
  final skip = skipIfNoTestData(folder);
  final files = skip != null
      ? <File>[]
      : (Directory('${testDataDir().path}/$folder')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.fit'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path)));

  test('the logs are there', () {
    expect(files, isNotEmpty);
  }, skip: skip);

  for (final file in files) {
    final name = file.uri.pathSegments.last;
    test('every waypoint has a heart rate: $name', () {
      final bytes = file.readAsBytesSync();
      final dive = parseLogFile(file.path, bytes)!.single;
      expect(dive.waypoints, isNotEmpty);
      for (final wp in dive.waypoints) {
        expect(wp.heartRate, inInclusiveRange(30, 220), reason: name);
      }

      // With a strap's stored beats in the file, what the waypoints have
      // is the merge's; without, the records' own.
      final messages = readFitMessages(bytes);
      final records = [
        for (final r in messages['record_mesgs']!)
          if (r['timestamp'] != null) r['heart_rate'],
      ];
      expect([for (final wp in dive.waypoints) wp.heartRate], records);
      expect(
        readHrMessages(bytes),
        hasLength(messages['hr_mesgs']?.length ?? 0),
      );
    });
  }
}
