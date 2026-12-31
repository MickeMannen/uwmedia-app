// Spec §10.265 (owner, 2026-12-25): a log's own no-deco limit is kept,
// and one without gets it worked out at the log's gradient factors; a
// Garmin log's ceiling at the computer's own gradient factors.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/deco/deco_engine.dart';
import 'package:uwmedia_app/core/deco/deco_pass.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

import '../../helpers/test_data.dart';

const _air = [GasDefinition('AIR', 0.21, 0.0, 56.0)];

// 2 minutes down to [depth], [bottom] seconds there, then up at 9 m/min.
List<Waypoint> _square(double depth, int bottom, {int? ndl}) {
  final t0 = naive(2026);
  double at(int t) {
    if (t < 120) {
      return depth * t / 120;
    }
    if (t < 120 + bottom) {
      return depth;
    }
    final up = depth - (t - 120 - bottom) * 0.15;
    return up < 0 ? 0 : up;
  }

  final end = 120 + bottom + (depth / 0.15).ceil();
  return [
    for (var t = 0; t <= end; t += 10)
      Waypoint(
        timestamp: t0.add(Duration(seconds: t)),
        timeSinceStart: t,
        depth: at(t),
        ndl: ndl,
      ),
  ];
}

void main() {
  test('worked out at GF high: the engine\'s limit at each look-ahead, '
      'counted down between, none at the surface, 99 min at most', () {
    final points = [
      for (final wp in _square(18, 1200))
        DecoWaypoint(
          divetime: wp.timeSinceStart,
          depth: wp.depth!,
          datetime: wp.timestamp,
        ),
    ];
    final results = DiveDecompressor(
      gfLow: 0.4,
      gfHigh: 0.85,
    ).processWaypoints(points, _air, withNdl: true);
    expect(results[0]!.ndlSeconds, isNull);
    expect(results[40]!.ndlSeconds, ndlCapSeconds); // 6 m
    // On the bottom, the limit shrinks with time; between look-aheads it
    // counts down a second a second.
    final at600 = results[600]!.ndlSeconds!;
    final at1200 = results[1200]!.ndlSeconds!;
    expect(at600, lessThan(ndlCapSeconds));
    expect(at1200, lessThan(at600 - 400));
    expect(results[605]!.ndlSeconds, at600 - 5);
    // The same as the engine's own at that moment.
    final engine = DiveDecompressor(gfLow: 0.4, gfHigh: 0.85);
    engine.processWaypoints(
      points.where((p) => p.divetime <= 600).toList(),
      _air,
    );
    expect(
      engine.engine.computeNdlSeconds(
        depthMeters: 18,
        fO2: 0.21,
        fHe: 0,
        gf: 0.85,
      ),
      at600,
    );
    // A higher GF high gives a longer limit.
    final looser = DiveDecompressor(
      gfLow: 0.4,
      gfHigh: 0.95,
    ).processWaypoints(points, _air, withNdl: true);
    expect(looser[1200]!.ndlSeconds, greaterThan(at1200));
    // Not asked for: none.
    expect(
      DiveDecompressor().processWaypoints(points, _air)[600]!.ndlSeconds,
      isNull,
    );
  });

  test('past the limit: 0, a stop owed', () {
    final points = [
      for (final wp in _square(40, 1800))
        DecoWaypoint(
          divetime: wp.timeSinceStart,
          depth: wp.depth!,
          datetime: wp.timestamp,
        ),
    ];
    final results = DiveDecompressor(
      gfLow: 0.4,
      gfHigh: 0.85,
    ).processWaypoints(points, _air, withNdl: true);
    expect(results[1900]!.ndlSeconds, 0);
  });

  test('a log\'s own limit is kept; one without gets it worked out', () {
    final own = _square(18, 1200, ndl: 1234);
    applyDecoAndGas(own, _air, fileGf: (0.4, 0.85));
    expect(own.map((wp) => wp.ndl).toSet(), {1234});

    final none = _square(18, 1200);
    applyDecoAndGas(none, _air, fileGf: (0.4, 0.85));
    final bottom = none.firstWhere((wp) => wp.timeSinceStart == 600);
    expect(bottom.ndl, isNotNull);
    expect(bottom.ndl, lessThan(ndlCapSeconds));
    expect(none.first.ndl, isNull);
  });

  test(
    'a Garmin log: the computer\'s gradient factors, for the ceiling too',
    () {
      final path =
          '${testDataDir().path}/logs/fit/453 Tioman Island, Bahara Rocks.fit';
      final dive = parseLogFile(path, File(path).readAsBytesSync())!.single;
      expect((dive.gfLow, dive.gfHigh), (40, 85));
      // A no-deco dive at 40/85: no ceiling (at the engine's 30/70 one
      // was drawn on the owner's X50i dive of 2026-12-09); its own NDL kept.
      expect(dive.waypoints.every((wp) => (wp.ceiling ?? 0) == 0), isTrue);
      expect(dive.waypoints.where((wp) => wp.ndl != null), isNotEmpty);
    },
    skip: skipIfNoTestData('logs/fit'),
  );
}
