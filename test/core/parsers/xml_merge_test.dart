// Merge of a dive split in two, in UDDF and Subsurface XML (spec §10.266),
// on invented logs: the merged log read back by the app's own parsers.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/core/parsers/subsurface_text.dart';
import 'package:uwmedia_app/core/parsers/xml_merge.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

import '../../helpers/test_data.dart';

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

String _two(int n) => n.toString().padLeft(2, '0');

// A UDDF dive at [start] with a sample every 10 s at [depths], breathing
// [mix] from its tank whose pressure goes [from] to [to].
String _uddfDive(
  String id,
  DateTime start,
  List<double> depths, {
  String mix = 'air',
  double from = 200e5,
  double to = 150e5,
  double temp = 300.15,
}) {
  final at =
      '${start.year}-${_two(start.month)}-${_two(start.day)}T'
      '${_two(start.hour)}:${_two(start.minute)}:${_two(start.second)}';
  return '''
<dive id="$id">
  <informationbeforedive><datetime>$at</datetime></informationbeforedive>
  <tankdata><link ref="$mix"/><tankpressurebegin>$from</tankpressurebegin><tankpressureend>$to</tankpressureend></tankdata>
  <samples>
${[for (final (i, d) in depths.indexed) '    <waypoint><depth>$d</depth><divetime>${i * 10}</divetime>${i == 0 ? '<switchmix ref="$mix"/>' : ''}<temperature>$temp</temperature></waypoint>'].join('\n')}
  </samples>
  <informationafterdive><greatestdepth>${depths.reduce((a, b) => a > b ? a : b)}</greatestdepth><lowesttemperature>$temp</lowesttemperature><diveduration>${(depths.length - 1) * 10}</diveduration></informationafterdive>
</dive>''';
}

String _uddf(List<String> mixes, List<String> dives) =>
    '''<?xml version="1.0" encoding="utf-8"?>
<uddf xmlns="http://www.streit.cc/uddf/3.2/" version="3.2.0">
  <generator><name>Invented</name></generator>
  <gasdefinitions>
${[for (final m in mixes) '    <mix id="$m"><o2>${m == 'air' ? '0.21' : '0.32'}</o2><he>0</he></mix>'].join('\n')}
  </gasdefinitions>
  <profiledata><repetitiongroup id="rg">
${dives.join('\n')}
  </repetitiongroup></profiledata>
</uddf>''';

String _clock(int s) => '${s ~/ 60}:${_two(s % 60)} min';

String _ssrfDive(
  DateTime start,
  List<double> depths, {
  String o2 = '',
  String end = '150.0 bar',
  String water = '27.0 C',
}) =>
    '''<dive number='1' date='${start.year}-${_two(start.month)}-${_two(start.day)}' time='${_two(start.hour)}:${_two(start.minute)}:${_two(start.second)}' duration='${_clock((depths.length - 1) * 10)}'>
  <cylinder size='12.0 l' workpressure='232.0 bar'${o2.isEmpty ? '' : " o2='$o2'"} start='200.0 bar' end='$end' />
  <divecomputer model='Invented 1' deviceid='1'>
  <depth max='${depths.reduce((a, b) => a > b ? a : b)} m' mean='1.0 m' />
  <temperature water='$water' />
  <event time='0:10 min' type='25' name='gaschange' cylinder='0' />
${[for (final (i, d) in depths.indexed) "  <sample time='${_clock(i * 10)}' depth='$d m'${i == 1 ? " pressure0='190.0 bar'" : ''} />"].join('\n')}
  </divecomputer>
</dive>''';

String _ssrf(List<String> dives) =>
    '''<divelog program='subsurface' version='3'>
<dives>
<trip date='2026-05-26' time='06:00:00'>
${dives.join('\n')}
</trip>
</dives>
</divelog>''';

Dive _read(String name, String text) =>
    parseLogFile(name, _bytes(text))!.single;

void main() {
  final t0 = naive(2026, 5, 26, 9);
  final t1 = t0.add(const Duration(minutes: 3)); // 2 min after the first ends
  const down = [1.0, 6.0, 10.0, 10.0, 6.0, 3.0, 0.5]; // 60 s
  const again = [1.0, 8.0, 12.0, 4.0, 0.5]; // 40 s

  group('UDDF', () {
    final first = _uddf(['air'], [_uddfDive('a', t0, down)]);
    final second = _uddf(
      ['ean32'],
      [
        _uddfDive(
          'b',
          t1,
          again,
          mix: 'ean32',
          from: 210e5,
          to: 120e5,
          temp: 299.15,
        ),
      ],
    );

    test('the real times kept: the second at its own time, the surface '
        'interval at the first\'s last sample', () {
      final text = mergeXmlDives(
        'uddf',
        (bytes: _bytes(first), start: t0),
        (bytes: _bytes(second), start: t1),
        closeGap: false,
      );
      final dive = _read('m.uddf', text);
      expect(dive.startTime, t0);
      expect(
        [for (final wp in dive.waypoints) wp.timeSinceStart],
        [0, 10, 20, 30, 40, 50, 60, 179, 180, 190, 200, 210, 220],
      );
      expect(dive.waypoints[7].depth, 0.5);
      expect(dive.waypoints[10].depth, 12.0);
      expect(dive.endTime, t1.add(const Duration(seconds: 40)));
      // The second's gas is defined in the merged log and switched to.
      expect(text, contains('<mix id="ean32">'));
      expect(dive.waypoints[8].gasmix, isNot(dive.waypoints[0].gasmix));
      // The deepest, the coldest, the length.
      expect(text, contains('<greatestdepth>12</greatestdepth>'));
      expect(text, contains('<lowesttemperature>299.15</lowesttemperature>'));
      expect(text, contains('<diveduration>220</diveduration>'));
      // The tank: the first's start, the second's end.
      expect(text, contains('<tankpressurebegin>20000000'));
      expect(text, contains('<tankpressureend>12000000'));
    });

    test('the gap closed: the second follows at the first\'s interval', () {
      final dive = _read(
        'm.uddf',
        mergeXmlDives(
          'uddf',
          (bytes: _bytes(first), start: t0),
          (bytes: _bytes(second), start: t1),
          closeGap: true,
        ),
      );
      expect(
        [for (final wp in dive.waypoints) wp.timeSinceStart],
        [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110],
      );
    });

    test('a log of several dives gives the merged one alone', () {
      final other = t0.subtract(const Duration(hours: 3));
      final both = _uddf(
        ['air'],
        [_uddfDive('x', other, down), _uddfDive('a', t0, down)],
      );
      final dives = parseLogFile(
        'm.uddf',
        _bytes(
          mergeXmlDives(
            'uddf',
            (bytes: _bytes(both), start: t0),
            (bytes: _bytes(second), start: t1),
            closeGap: false,
          ),
        ),
      )!;
      expect([for (final d in dives) d.startTime], [t0]);
    });

    test('dives that overlap, or one no longer in its log, are refused', () {
      expect(
        () => mergeXmlDives(
          'uddf',
          (bytes: _bytes(first), start: t0),
          (bytes: _bytes(second), start: t0.add(const Duration(seconds: 30))),
          closeGap: false,
        ),
        throwsFormatException,
      );
      expect(
        () => mergeXmlDives(
          'uddf',
          (bytes: _bytes(first), start: t1),
          (bytes: _bytes(second), start: t1),
          closeGap: false,
        ),
        throwsFormatException,
      );
    });
  });

  group('Subsurface XML', () {
    final first = _ssrf([_ssrfDive(t0, down)]);
    final second = _ssrf([
      _ssrfDive(t1, again, o2: '32.0%', end: '120.0 bar', water: '26.0 C'),
    ]);

    test('the real times kept; a tank of another gas added, its '
        'pressures and gas switches moved to it', () {
      final text = mergeXmlDives(
        'subsurface_xml',
        (bytes: _bytes(first), start: t0),
        (bytes: _bytes(second), start: t1),
        closeGap: false,
      );
      final dive = _read('m.ssrf', text);
      expect(
        [for (final wp in dive.waypoints) wp.timeSinceStart],
        [0, 10, 20, 30, 40, 50, 60, 179, 180, 190, 200, 210, 220],
      );
      expect(dive.waypoints[10].depth, 12.0);
      expect(text, contains("duration='3:40 min'"));
      expect(text, contains("max='12 m'"));
      expect(text, contains("water='26 C'"));
      expect(RegExp('<cylinder ').allMatches(text), hasLength(2));
      // The second's tank is the second of the merged dive.
      // A new attribute is written in double quotes.
      expect(text, contains(RegExp(r"""pressure1=['"]190.0 bar""")));
      expect(
        RegExp(r"""name='gaschange' cylinder=['"]1""").allMatches(text),
        hasLength(1),
      );
    });

    test('a tank of the same gas is the same tank: its end pressure is '
        'the second\'s', () {
      final same = _ssrf([_ssrfDive(t1, again, end: '120.0 bar')]);
      final text = mergeXmlDives(
        'subsurface_xml',
        (bytes: _bytes(first), start: t0),
        (bytes: _bytes(same), start: t1),
        closeGap: true,
      );
      expect(RegExp('<cylinder ').allMatches(text), hasLength(1));
      expect(text, contains("end='120.0 bar'"));
      expect(text, contains(RegExp(r"""pressure0=['"]190.0 bar""")));
      expect(text, contains("duration='1:50 min'"));
    });

    test('a stray sample listed last does not end the first dive', () {
      final stray = first.replaceFirst(
        '  </divecomputer>',
        "  <sample time='0:01 min' depth='0.0 m' />\n  </divecomputer>",
      );
      final dive = _read(
        'm.ssrf',
        mergeXmlDives(
          'subsurface_xml',
          (bytes: _bytes(stray), start: t0),
          (bytes: _bytes(second), start: t1),
          closeGap: true,
        ),
      );
      expect(dive.endTime, t0.add(const Duration(seconds: 110)));
    });

    test('a log of several dives gives the merged one alone', () {
      final other = t0.subtract(const Duration(hours: 3));
      final many = _ssrf([_ssrfDive(other, down), _ssrfDive(t0, down)]);
      final dives = parseLogFile(
        'm.ssrf',
        _bytes(
          mergeXmlDives(
            'subsurface_xml',
            (bytes: _bytes(many), start: t0),
            (bytes: _bytes(second), start: t1),
            closeGap: false,
          ),
        ),
      )!;
      expect([for (final d in dives) d.startTime], [t0]);
    });
  });

  // The owner's dives cut in two and merged again: what the parser reads
  // is the dive as it was, but the one sample that holds the interval.
  group('real dives, cut and merged again', () {
    for (final (name, format) in [
      ('uddf/Perdix 2 451 2025-10-19 11-42-39.uddf', 'uddf'),
      ('fit/494.ssrf', 'subsurface_xml'),
    ]) {
      test(name, () {
        final path = '${testDataDir().path}/logs/$name';
        final text = File(path).readAsStringSync();
        final whole = parseLogFile(path, _bytes(text))!.first;
        final (a, b, bStart) = _cut(text, format, whole.startTime, 1200, 300);
        final merged = parseLogFile(
          format == 'uddf' ? 'm.uddf' : 'm.ssrf',
          _bytes(
            mergeXmlDives(
              format,
              (bytes: _bytes(a), start: whole.startTime),
              (bytes: _bytes(b), start: bStart),
              closeGap: false,
            ),
          ),
        )!.single;
        expect(merged.endTime, whole.endTime);
        final wholeAt = {
          for (final wp in whole.waypoints) wp.timeSinceStart: wp,
        };
        var compared = 0;
        for (final wp in merged.waypoints) {
          final was = wholeAt[wp.timeSinceStart];
          if (was == null || wp.timeSinceStart == 1499) {
            continue;
          }
          expect(
            (wp.depth, wp.temp, wp.gasmix),
            (was.depth, was.temp, was.gasmix),
          );
          compared++;
        }
        expect(compared, greaterThan(whole.waypoints.length * 0.8));
      }, skip: skipIfNoTestData('logs/$name'));
    }
  });
}

// [text]'s dive cut at [cut] seconds, the [gap] seconds after it left out:
// the first part, the second with its times from its own start, and that
// start.
(String, String, DateTime) _cut(
  String text,
  String format,
  DateTime start,
  int cut,
  int gap,
) {
  final bStart = start.add(Duration(seconds: cut + gap));
  if (format == 'uddf') {
    final waypoint = RegExp(r'<waypoint>.*?</waypoint>\s*', dotAll: true);
    int time(String w) => double.parse(
      RegExp(r'<divetime>([\d.]+)</divetime>').firstMatch(w)!.group(1)!,
    ).round();
    final a = text.replaceAllMapped(
      waypoint,
      (m) => time(m[0]!) < cut ? m[0]! : '',
    );
    var b = text.replaceAllMapped(waypoint, (m) {
      final t = time(m[0]!);
      return t < cut + gap
          ? ''
          : m[0]!.replaceFirst(
              RegExp(r'<divetime>[\d.]+</divetime>'),
              '<divetime>${t - cut - gap}</divetime>',
            );
    });
    final before = b.indexOf('<informationbeforedive>');
    final datetime = RegExp(r'<datetime>[^<]*</datetime>')
        .allMatches(b)
        .firstWhere((m) => m.start > before);
    b = b.replaceRange(
      datetime.start,
      datetime.end,
      '<datetime>${bStart.year}-${_two(bStart.month)}-${_two(bStart.day)}T'
      '${_two(bStart.hour)}:${_two(bStart.minute)}:${_two(bStart.second)}'
      '</datetime>',
    );
    return (a, b, bStart);
  }
  final element = RegExp(r'<(sample|event) [^>]*/>\s*');
  int time(String e) =>
      parseTimeStr(RegExp(r"time='([^']*)'").firstMatch(e)!.group(1)!);
  final a = text.replaceAllMapped(
    element,
    (m) => time(m[0]!) < cut ? m[0]! : '',
  );
  var b = text.replaceAllMapped(element, (m) {
    final t = time(m[0]!);
    return t < cut + gap
        ? ''
        : m[0]!.replaceFirst(
            RegExp(r"time='[^']*'"),
            "time='${_clock(t - cut - gap)}'",
          );
  });
  b = b.replaceFirst(
    RegExp(r"time='\d\d:\d\d:\d\d'"),
    "time='${_two(bStart.hour)}:${_two(bStart.minute)}:${_two(bStart.second)}'",
  );
  return (a, b, bStart);
}
