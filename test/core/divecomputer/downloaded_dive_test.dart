// A downloaded dive written as UDDF (lib/core/divecomputer/
// downloaded_dive.dart, spec §10.130) and read back by the app's own UDDF
// reader: the profile, the tank, the mixes and the computer's own stops.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/divecomputer/downloaded_dive.dart';
import 'package:uwmedia_app/core/parsers/uddf.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

// A dive as the native layer writes it: 30 minutes to 30 m on EAN32 with
// a switch to EAN50, one transmitter, a stop near the end.
Map<String, dynamic> dive() => {
  'fingerprint': '0a0b0c0d',
  'datetime': '2026-11-09T10:15:00',
  'divetime': 1800,
  'maxdepth': 30.2,
  'atmospheric': 1.013,
  'divemode': 2,
  'decomodel': 1,
  'gf_low': 40,
  'gf_high': 85,
  'gasmixes': [
    {'o2': 0.32, 'he': 0.0, 'usage': 0},
    {'o2': 0.5, 'he': 0.0, 'usage': 0},
  ],
  'tanks': [
    {
      'gasmix': 0,
      'type': 1,
      'volume': 12.0,
      'workpressure': 232.0,
      'begin': 205.0,
      'end': 60.0,
      'usage': 0,
    },
  ],
  'samples': [
    for (var t = 0; t <= 1800; t += 10)
      {
        't': t * 1000,
        'd': t <= 120
            ? t / 4.0
            : t >= 1500
            ? (1800 - t) / 10.0
            : 30.2,
        'c': 27.5,
        'p0': 205.0 - t * 145.0 / 1800,
        if (t == 0) 'g': 0,
        if (t == 1500) 'g': 1,
        'cns': t / 18000.0,
        if (t < 1400) ...{'dk': 0, 'dd': 0.0, 'ds': 1800 - t, 'tts': 180},
        if (t >= 1400 && t < 1700) ...{
          'dk': 2,
          'dd': 6.0,
          'ds': 120,
          'tts': 300,
        },
        if (t >= 1700) ...{'dk': 1, 'dd': 5.0, 'ds': 60, 'tts': 90},
      },
  ],
};

const DownloadedFrom perdix = (
  vendor: 'Shearwater',
  product: 'Perdix 2',
  serial: 0x1A2B3C4D,
  firmware: 93,
);

void main() {
  test('the file\'s name: the computer, its number, the dive\'s start', () {
    expect(
      downloadedDiveFileName(perdix, dive()),
      'Shearwater_Perdix_2_1A2B3C4D_2026-11-09_101500.uddf',
    );
    expect(
      downloadedDiveFileName((
        vendor: 'Heinrichs Weikamp',
        product: 'OSTC 4/5',
        serial: null,
        firmware: null,
      ), dive()),
      'Heinrichs_Weikamp_OSTC_4_5_2026-11-09_101500.uddf',
    );
  });

  test('what a mix is called', () {
    expect(gasMixName(21, 0), 'Air');
    expect(gasMixName(32, 0), 'EAN32');
    expect(gasMixName(100, 0), 'Oxygen');
    expect(gasMixName(18, 45), 'Tx18/45');
  });

  test('written as UDDF and read back by the app\'s reader', () {
    final text = downloadedDiveUddf(perdix, dive());
    final read = parseUddf(utf8.encode(text), '/logs/x.uddf').single;
    expect(read.startTime, naive(2026, 11, 9, 10, 15));
    expect(read.device, 'Perdix 2');
    expect(read.manufactor, 'Shearwater');
    expect(read.duration, 1800);
    expect(read.gfLow, 40);
    expect(read.gfHigh, 85);
    expect(read.waypoints, hasLength(181));
    final deep = read.waypoints[60];
    expect(deep.timeSinceStart, 600);
    expect(deep.depth, closeTo(30.2, 0.001));
    expect(deep.temp, closeTo(27.5, 0.01));
    // The tank: its pressure, its size and the mix it holds.
    final tank = deep.tanks['T1']!;
    expect(tank.pressureBar, closeTo(205.0 - 600 * 145.0 / 1800, 0.01));
    expect(tank.o2Percent, closeTo(32, 0.001));
    expect(read.tankVolumesL['T1'], closeTo(12.0, 0.001));
    // The mix breathed, before and after the switch.
    expect(deep.gasO2Percent, closeTo(32, 0.001));
    expect(read.waypoints[160].gasO2Percent, closeTo(50, 0.001));
    expect(deep.divemode, 'opencircuit');
    // The computer's own word on stops: none owed, then its stop.
    expect(deep.ndl, 1200);
    expect(deep.tts, 180);
    final stop = read.waypoints[150];
    expect(stop.decoStopDepth, 6.0);
    expect(stop.nextStopTime, 120);
    expect(stop.tts, 300);
    expect(read.waypoints[90].cns, 5);
  });

  test('a rebreather dive: the loop, the setpoint and the cells', () {
    final ccr = dive()
      ..['divemode'] = 3
      ..['samples'] = [
        for (var t = 0; t <= 600; t += 10)
          {
            't': t * 1000,
            'd': 20.0,
            'sp': 1.3,
            'o0': 1.28,
            'o1': 1.31,
            'o2': 1.3,
            if (t == 0) 'g': 0,
          },
      ];
    final read = parseUddf(
      utf8.encode(downloadedDiveUddf(perdix, ccr)),
      '/logs/x.uddf',
    ).single;
    final wp = read.waypoints[30];
    expect(wp.divemode, 'closedcircuit');
    expect(wp.setpoint, 1.3);
    expect(wp.po2_1, 1.28);
    expect(wp.po2_2, 1.31);
    expect(wp.po2_3, 1.3);
  });

  test('what cannot be written; what is passed over', () {
    expect(
      () => downloadedDiveUddf(perdix, dive()..remove('datetime')),
      throwsFormatException,
    );
    expect(
      () => downloadedDiveUddf(perdix, dive()..['samples'] = <Object>[]),
      throwsFormatException,
    );
    // No mixes, no tanks, a mix the computer could not say, two samples
    // in one second, a name with signs: still a log.
    final bare = {
      'datetime': '2026-11-09T10:15:00',
      'gasmixes': [null],
      'samples': [
        {'t': 0, 'd': 0.0},
        {'t': 400, 'd': 0.4},
        {'t': 10000, 'd': 5.0, 'g': 0},
        'x',
      ],
    };
    final read = parseUddf(
      utf8.encode(
        downloadedDiveUddf((
          vendor: 'A & B <Co>',
          product: 'X"1"',
          serial: null,
          firmware: null,
        ), bare),
      ),
      '/logs/x.uddf',
    ).single;
    expect(read.waypoints, hasLength(2));
    expect(read.manufactor, 'A & B <Co>');
    expect(read.device, 'X"1"');
  });
}
