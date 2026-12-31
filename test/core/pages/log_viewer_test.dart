// What the Log Viewer shows of a dive, against the Python app: the parity
// fixture made by tool/python_reference/log_viewer_fixture.py runs the
// page's functions on the 160 dives the parser fixtures hold as Python's
// own dumps.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/pages/log_viewer.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

import '../../helpers/python_reference.dart';

void main() {
  final reference = jsonDecode(
    utf8.decode(
      gzip.decode(
        File(
          'test/fixtures/python_reference/pages/'
          'log_viewer_cases.json.gz',
        ).readAsBytesSync(),
      ),
    ),
  ) as Map<String, dynamic>;
  final constants = reference['constants'] as Map<String, dynamic>;

  test('the constants', () {
    expect(tableColumns, constants['table_columns']);
    expect(maxChartPoints, constants['max_chart_points']);
    expect(maxEventLines, constants['max_event_lines']);
    // The Symbios log is this app's own (spec §10.248).
    expect(formatNames, {
      ...constants['format_names'] as Map<String, dynamic>,
      'symbios_csv': 'Halcyon Symbios',
    });
    expect([
      for (final (attribute, label, _) in channels)
        // This app's own (spec §10.250).
        if (attribute != 'heading') [attribute, label],
    ], constants['channel_labels']);
    expect(ignoredAlerts, constants['ignored_alerts']);
    expect(lastFolderField, constants['last_folder_field']);
  });

  test('numbers, times and gas names', () {
    for (final [value, unit as String, digits as int, metric, imperial]
        in (reference['numbers'] as List<dynamic>).cast<List<dynamic>>()) {
      final number = (value as num?)?.toDouble();
      expect(
        displayNumber(number, UnitSystem.metric, unit: unit, digits: digits),
        metric,
        reason: '$value $unit',
      );
      expect(
        displayNumber(number, UnitSystem.imperial, unit: unit, digits: digits),
        imperial,
        reason: '$value $unit',
      );
    }
    for (final [seconds as int, minutes, clock]
        in (reference['minutes'] as List<dynamic>).cast<List<dynamic>>()) {
      expect(minutesText(seconds), minutes);
      expect(clockText(seconds), clock);
    }
    expect(minutesText(null), '');
    for (final [o2 as num, he as num, name]
        in (reference['mix_names'] as List<dynamic>).cast<List<dynamic>>()) {
      expect(viewerMixName(o2.toDouble(), he.toDouble()), name);
    }
  });

  test('every dive as the page shows it', () {
    final sources = <String, Map<String, dynamic>>{};
    final cases = jsonObjects(reference['cases']);
    expect(cases.length, 160);
    var imperial = 0;
    for (final c in cases) {
      final source = sources.putIfAbsent(
        c['source'] as String,
        () => pythonReference(c['source'] as String),
      );
      final dump =
          ((jsonObjects(source[c['key']])[c['index'] as int]['dives']
                  as List<dynamic>)[c['dive'] as int])
              as Map<String, dynamic>;
      final dive = Dive.fromJson(dump);
      final reverseMap = (c['reverse_map'] as Map<String, dynamic>)
          .cast<String, String>();
      final reason = '${c['source']} ${c['key']} ${c['index']}.${c['dive']}';

      for (final (name, units) in [
        ('metric', UnitSystem.metric),
        ('imperial', UnitSystem.imperial),
      ]) {
        final want = c[name] as Map<String, dynamic>?;
        if (want == null) {
          continue;
        }
        imperial += units == UnitSystem.imperial ? 1 : 0;
        expect(tableHeaders(units), want['headers']);
        expect(diveRow(dive, units).toJson(), want['row'], reason: reason);
        expect(
          diveDetails(dive, reverseMap, units).toJson(),
          want['details'],
          reason: '$reason ($name)',
        );
        final rows = sampleRows(dive, reverseMap, units);
        expect(rows, want['rows'], reason: '$reason ($name)');
        (want['filters'] as Map<String, dynamic>).forEach((text, kept) {
          expect(filterSampleRows(rows, text), [
            for (final i in (kept as List<dynamic>).cast<int>()) rows[i],
          ], reason: '$reason ($name) "$text"');
        });
      }

      // The limits made small, so that these short dives are thinned too.
      final small = c['small'] as Map<String, dynamic>;
      final details = diveDetails(
        dive,
        reverseMap,
        UnitSystem.metric,
        maxPoints: constants['small_chart'] as int,
        maxLines: constants['small_events'] as int,
      ).toJson();
      for (final key in small.keys) {
        expect(details[key], small[key], reason: '$reason small $key');
      }
    }
    expect(imperial, 56);
  });

  test('the chart\'s readout: time, depth, deco stop, TTS, tanks', () {
    Waypoint at(
      int seconds, {
      double? stop,
      double? next,
      int? nextTime,
      int? tts,
      int? ndl,
      Map<String, TankData>? tanks,
    }) => Waypoint(
      timestamp: parseNaive('2026-12-01T10:00:00'),
      timeSinceStart: seconds,
      depth: 18.26,
      decoStopDepth: stop,
      nextStopDepth: next,
      nextStopTime: nextTime,
      tts: tts,
      ndl: ndl,
      tanks: tanks,
    );
    // Nothing but the time and the depth where the log has no more.
    expect(chartReadout(at(725), UnitSystem.metric), [
      ('Time', '12:05'),
      ('Depth', '18.3 m'),
    ]);
    // No stop and nothing to the surface: no lines for them.
    expect(
      chartReadout(at(60, stop: 0, next: 0, tts: 0), UnitSystem.metric).length,
      2,
    );
    // Within no-deco: the limit (owner, 2026-12-27; spec §10.278); none
    // in deco, where the stop is said.
    expect(chartReadout(at(725, ndl: 1500), UnitSystem.metric)[2], (
      'NDL',
      '25:00 min',
    ));
    expect(
      chartReadout(
        at(725, ndl: 0, stop: 3),
        UnitSystem.metric,
      ).any((line) => line.$1 == 'NDL'),
      isFalse,
    );
    // In deco: the stop with its time, the time to the surface, and each
    // tank that has a reading, by its name or else its key.
    expect(
      chartReadout(
        at(
          1500,
          stop: 4.7,
          next: 6,
          nextTime: 180,
          tts: 540,
          tanks: {
            'T1': TankData(pressureBar: 121.6, name: 'Back gas'),
            'T2': TankData(pressureBar: 198),
            'T3': TankData(pressureBar: null),
          },
        ),
        UnitSystem.metric,
      ),
      [
        ('Time', '25:00'),
        ('Depth', '18.3 m'),
        ('Deco stop', '6.0 m · 3:00 min'),
        ('TTS', '9:00 min'),
        ('Back gas', '122 bar'),
        ('T2', '198 bar'),
      ],
    );
    // The stop the log gives where it names no next one; feet and psi.
    final imperial = chartReadout(
      at(900, stop: 3, tts: 200, tanks: {'T1': TankData(pressureBar: 100)}),
      UnitSystem.imperial,
    );
    expect(imperial[1], ('Depth', '59.9 ft'));
    expect(imperial[2].$1, 'Deco stop');
    expect(imperial[2].$2, endsWith(' ft'));
    expect(imperial.last.$2, endsWith(' psi'));
  });

  test('no filter keeps every line', () {
    final rows = [
      {'time': '10:00:00', 'gas': 'Nx32'},
      {'time': '10:00:10', 'gas': 'AIR'},
    ];
    expect(filterSampleRows(rows, null), rows);
    expect(filterSampleRows(rows, ''), rows);
    expect(filterSampleRows(rows, 'nx'), [rows.first]);
  });
}
