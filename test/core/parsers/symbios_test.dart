// The Halcyon Symbios Handset's log (spec §10.248), on a made-up log of the
// shape of a real one, and on the owner's own where the test data is.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/core/plan/dive_plan_import.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

import '../../helpers/test_data.dart';

const _columns =
    '//DEPTH [m];NDL [min];TTS [min];STOP [m];CEILING [bar];GF NOW;'
    'LEADING TISSUE GF NOW;GF SURFACE;LEADING TISSUE GF SURFACE;'
    'TEMPERATURE [°C];HEADING [°];FO2;FHe;DILUENT TANK PRESSURE [bar];MODE;'
    '(O2 TANK PRESSURE [bar]);PO2 1 [bar];PO2 2 [bar];PO2 3 [bar];'
    'SCR [bar/min];RGT [min];BATTERY [mV]';

const _samples = [
  '5.0;199;0;0.0;0.000;0;0;0;7;19.2;94;12;65; ;1;0;0.66;0.65;0.68;;;4000',
  '60.0;0;24;15.0;2.373;0;0;199;1;17.6;167;12;65;180;1;150;1.33;1.30;1.34;;;3967',
  '20.0;0;10;6.0;1.651;27;5;150;7;17.5;274;50;10; ;2;0;1.10;1.10;1.10;1.5;30;3894',
];

Uint8List _log({
  List<String> samples = _samples,
  String date = '//DIVE START DATE;2026-10-17',
}) => utf8.encode(
  [
    '//MANUFACTURER;Halcyon',
    '//DEVICE;Symbios Handset ',
    date,
    '//DIVE START TIME;13:08:09',
    '//LOG INTERVAL;5;s',
    '//SURFACE PRESSURE;1.051;bar',
    '//GF HIGH;70',
    '//GF LOW;60',
    '//CNS;0.0;%',
    _columns,
    ...samples,
    '//CNS;121.7;%',
    '//BATTERY SOC;53;%',
  ].join('\r\n'),
);

const _path = '/logs/LOG00012.CSV';

Dive _dive() => parseLogFile(_path, _log())!.single;

void main() {
  test('known by its first line', () {
    expect(detectLogFormat(_path, _log()), symbiosCsvFormat);
    expect(
      detectLogFormat(_path, utf8.encode('//MANUFACTURER;Other\n')),
      isNull,
    );
  });

  test('the dive: the computer, the start, the gradient factors', () {
    final dive = _dive();
    expect((dive.device, dive.manufactor), ('Symbios Handset', 'Halcyon'));
    expect(dive.startTime, naive(2026, 10, 17, 13, 8, 9));
    expect(dive.durationSeconds, 10);
    expect((dive.gfLow, dive.gfHigh), (60, 70));
    expect((dive.maxDepth, dive.isCcr), (60.0, true));
    expect([for (final wp in dive.waypoints) wp.timeSinceStart], [0, 5, 10]);
  });

  test("the computer's own deco, not the recompute's", () {
    final [first, deep, _] = _dive().waypoints;
    expect((first.ndl, first.tts, first.ceiling), (199 * 60, 0, 0.0));
    expect((deep.ndl, deep.tts), (0, 24 * 60));
    expect((deep.decoStopDepth, deep.nextStopDepth), (15.0, 15.0));
    // 2.373 bar absolute, the surface at 1.051.
    expect(deep.ceiling, 13.22);
    expect((deep.gf, deep.surfGf), (0.0, 199.0));
    expect((deep.temp, deep.battery), (17.6, 3.967));
  });

  test('on the loop: the cells, their average, the diluent, the tanks', () {
    final deep = _dive().waypoints[1];
    expect((deep.po2_1, deep.po2_2, deep.po2_3), (1.33, 1.30, 1.34));
    expect(deep.heading, 167);
    expect(deep.po2, 1.32);
    expect((deep.circuit, deep.gasmix), ('CC', '12/65'));
    // The log numbers the setpoint and does not give it.
    expect(deep.setpoint, isNull);
    expect(deep.tanks.keys, ['T1', 'T2']);
    expect(deep.tanks['T1']!.pressureBar, 180.0);
    expect(deep.tanks['T2']!.o2Percent, 100.0);
  });

  test('off the loop: the gas breathed, the diluent kept', () {
    final last = _dive().waypoints.last;
    expect((last.circuit, last.gasmix), ('BO', '50/10'));
    expect((last.diluentO2Percent, last.diluentHePercent), (12.0, 65.0));
    // Not the 1.10 the cells still read: 50 % at 20 m.
    expect(last.po2, 1.53);
    expect((last.pressureSac, last.airRemaining), (1.5, 1800));
  });

  test('no start or no samples: no dive', () {
    expect(parseLogFile(_path, _log(samples: const [])), isEmpty);
    expect(parseLogFile(_path, _log(date: '//X;1')), isEmpty);
  });

  test('the Builder: the gases, their switches, the gradient factors', () {
    final parts = loggedPlanParts(_path, _log());
    expect((parts.diveType, parts.gfLow, parts.gfHigh), ('ccr', 60.0, 70.0));
    expect(
      [for (final gas in parts.gases) (gas.o2Percent, gas.diluent)],
      [(12.0, true), (50.0, false)],
    );
    expect([for (final (at, _) in parts.switches) at], [0, 10]);
    expect(parts.waterTempC, 19.2);
  });

  test(
    "the owner's log: the CNS worked out is the computer's",
    () {
      final file = File(
        '${testDataDir().path}/logs/symbios/Symbios LOG00012.CSV',
      );
      final dive = parseLogFile(file.path, file.readAsBytesSync())!.single;
      expect(dive.waypoints, hasLength(1632));
      expect(dive.maxDepth, closeTo(68, 0.5));
      expect(dive.waypoints.last.cns, closeTo(121.7, 2));
    },
    skip: skipIfNoTestData('logs/symbios'),
    tags: 'requires_media',
  );
}
