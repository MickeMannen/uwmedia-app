// SAC and gas time against the Python app: the cases of its
// tests/test_gas_consumption.py, then the parity fixture made by
// tool/python_reference/deco_fixture.py.
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/deco/gas_consumption.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/core/util/py_round.dart';

import '../../helpers/python_reference.dart';

/// A steady dive at [depthM] burning [barPerMin] of tank pressure (not
/// surface-normalised) per tank.
List<Waypoint> _dive(
  double depthM, {
  required double barPerMin,
  int seconds = 600,
  int tanks = 1,
  double startBar = 200.0,
}) {
  final t0 = naive(2026);
  return [
    for (var t = 0; t <= seconds; t += 10)
      Waypoint(
        timestamp: t0.add(Duration(seconds: t)),
        depth: depthM,
        timeSinceStart: t,
        tanks: {
          for (var i = 0; i < tanks; i++)
            'T${i + 1}': TankData(
              pressureBar: startBar - barPerMin * t / 60.0,
              o2Percent: 21.0,
            ),
        },
      ),
  ];
}

void main() {
  group('tests/test_gas_consumption.py', () {
    test(
      'test_sac_is_the_two_minute_pressure_rate_at_the_surface_equivalent',
      () {
        // 3 bar/min at 3 ata = 1.0 bar/min SAC.
        final wps = _dive(20.0, barPerMin: 3.0);
        fillSacAndGtr(wps);
        // The first 30 s: nothing yet ("wait").
        expect(wps[3].pressureSac, isNull);
        // Less than half the window collected.
        expect(wps[6].pressureSac, isNull);
        expect(wps.last.pressureSac, closeTo(1.0, 0.02));
      },
    );

    test('test_gtr_counts_reserve_and_the_ascent_at_10m_per_min', () {
      final wps = _dive(20.0, barPerMin: 3.0, seconds: 300);
      fillSacAndGtr(wps, reserveBar: 50.0);
      final wp = wps.last;
      final pressure = wp.tanks['T1']!.pressureBar; // 185 bar
      const ascentMin = 2.0; // 20 m at 10 m/min
      const pAscent = 1.0 * ascentMin * 2.0; // SAC x minutes x 2 ata
      final expectedMin = (pressure! - 50.0 - pAscent) / (1.0 * 3.0);
      expect(wp.airRemaining! / 60.0, closeTo(expectedMin, 0.5));
    });

    test('test_sidemount_pair_sums_both_tanks_and_keeps_a_reserve_in_each', () {
      // 2 bar/min total at 2 ata = 1.0 SAC.
      final wps = _dive(10.0, barPerMin: 1.0, seconds: 300, tanks: 2);
      fillSacAndGtr(wps, reserveBar: 50.0);
      final wp = wps.last;
      expect(wp.pressureSac, closeTo(1.0, 0.02));
      final total = wp.tanks.values.fold(0.0, (sum, t) => sum + t.pressureBar!);
      final expectedMin = (total - 100.0 - 1.0 * 1.0 * 1.5) / (1.0 * 2.0);
      expect(wp.airRemaining! / 60.0, closeTo(expectedMin, 0.5));
    });

    test('test_logged_values_are_left_alone', () {
      final wps = _dive(20.0, barPerMin: 3.0, seconds: 300);
      wps.last.pressureSac = 9.9;
      wps.last.airRemaining = 42;
      fillSacAndGtr(wps);
      expect((wps.last.pressureSac, wps.last.airRemaining), (9.9, 42));
      expect(wps[wps.length - 2].pressureSac, isNotNull);
    });
  });

  group('parity with the Python fill', () {
    final cases = jsonObjects(
      pythonReference('deco/deco_cases.json')['sac_gtr'],
    );
    for (final c in cases) {
      test(c['name'] as String, () {
        final waypoints = [
          for (final w in jsonObjects(c['waypoints'])) Waypoint.fromJson(w),
        ];
        final args = c['args'] as Map<String, dynamic>;
        fillSacAndGtr(
          waypoints,
          reserveBar:
              (args['reserve_bar'] as num?)?.toDouble() ?? defaultReserveBar,
          windowSec: args['window_sec'] as int? ?? sacWindowSec,
          warmupSec: args['warmup_sec'] as int? ?? sacWarmupSec,
        );
        // Rounded to two decimals and to whole seconds in both, so exact.
        expect([for (final wp in waypoints) wp.pressureSac], c['pressure_sac']);
        expect([
          for (final wp in waypoints) wp.airRemaining,
        ], c['air_remaining']);
      });
    }
  });

  test('pySum is the compensated sum Python uses', () {
    // Left to right these give 0.0 and 0.30000000000000004.
    expect(pySum([1e100, 1.0, -1e100]), 1.0);
    expect(pySum([0.1, 0.1, 0.1]), 0.30000000000000004);
    expect(pySum([0.1, 0.2, 0.3, -0.6]), 2.7755575615628914e-17);
    expect(pySum([]), 0.0);
  });

  group('VSAC from the tank sizes (spec §10.54)', () {
    test('the gas used in two minutes at the surface equivalent', () {
      // 3 bar/min at 3 ata from an 11.1 l tank: 1.0 bar/min, 11.1 l/min.
      final wps = _dive(20.0, barPerMin: 3.0);
      fillVolumeSac(wps, {'T1': 11.1});
      expect(wps[3].volumeSac, isNull);
      expect(wps[6].volumeSac, isNull);
      expect(wps.last.volumeSac, closeTo(11.1, 0.01));
    });

    test('two tanks of their own sizes add up', () {
      // Each drains 3 bar/min at 3 ata: (11.1 + 7) / 3 per minute.
      final wps = _dive(20.0, barPerMin: 3.0, tanks: 2);
      fillVolumeSac(wps, {'T1': 11.1, 'T2': 7.0});
      expect(wps.last.volumeSac, closeTo(18.1, 0.01));
    });

    test('nothing without every size, or when the log has VSAC', () {
      final unsized = _dive(20.0, barPerMin: 3.0, tanks: 2);
      fillVolumeSac(unsized, {'T1': 11.1});
      expect(unsized.map((wp) => wp.volumeSac), everyElement(isNull));

      final none = _dive(20.0, barPerMin: 3.0);
      fillVolumeSac(none, {});
      expect(none.map((wp) => wp.volumeSac), everyElement(isNull));

      final logged = _dive(20.0, barPerMin: 3.0);
      logged[40].volumeSac = 15.0;
      fillVolumeSac(logged, {'T1': 11.1});
      expect(logged.last.volumeSac, isNull);
      expect(logged[40].volumeSac, 15.0);
    });
  });

  group('a log that is not sampled evenly (spec §10.198)', () {
    // Samples 10 s apart, but for one of 7 s: after it no sample has
    // another exactly two minutes before it for two minutes.
    List<Waypoint> uneven() {
      final t0 = naive(2026);
      final times = <int>[];
      for (var t = 0; t <= 600; t += t == 200 ? 7 : 10) {
        times.add(t);
      }
      return [
        for (final t in times)
          Waypoint(
            timestamp: t0.add(Duration(seconds: t)),
            depth: 20.0,
            timeSinceStart: t,
            tanks: {'T1': TankData(pressureBar: 200.0 - 3.0 * t / 60.0)},
          ),
      ];
    }

    test('the Python way leaves gaps, the second pass fills them', () {
      final waypoints = uneven();
      fillSacAndGtr(waypoints);
      final after = waypoints.where((wp) => wp.timeSinceStart >= 120);
      expect(after.where((wp) => wp.pressureSac == null), isNotEmpty);

      fillSacAndGtr(waypoints, anchored: true);
      expect(after.where((wp) => wp.pressureSac == null), isEmpty);
      expect(after.where((wp) => wp.airRemaining == null), isEmpty);
      // 3 bar a minute at 3 ata: 1 bar a minute at the surface.
      for (final wp in after) {
        expect(wp.pressureSac, closeTo(1.0, 0.011));
      }
      // Nothing before the first value.
      expect(
        waypoints
            .where((wp) => wp.timeSinceStart < 120)
            .every((wp) => wp.pressureSac == null),
        isTrue,
      );
    });

    test('an evenly sampled log is the same with and without it', () {
      final plain = _dive(20, barPerMin: 3);
      final both = _dive(20, barPerMin: 3);
      fillSacAndGtr(plain);
      fillSacAndGtr(both);
      fillSacAndGtr(both, anchored: true);
      expect(
        [for (final wp in both) (wp.pressureSac, wp.airRemaining)],
        [for (final wp in plain) (wp.pressureSac, wp.airRemaining)],
      );
    });

    test('a log that says "wait" at its start is not filled there', () {
      final waypoints = uneven();
      for (final wp in waypoints) {
        // The log's own SAC, from four minutes on.
        if (wp.timeSinceStart >= 240) {
          wp.pressureSac = 1.5;
        }
      }
      fillSacAndGtr(waypoints, anchored: true);
      expect(
        waypoints
            .where((wp) => wp.timeSinceStart < 240)
            .every((wp) => wp.pressureSac == null),
        isTrue,
      );
    });

    test('no value over a hole of more than two windows', () {
      final waypoints = uneven();
      for (final wp in waypoints) {
        if (wp.timeSinceStart > 150 && wp.timeSinceStart < 450) {
          wp.tanks = {};
        }
      }
      fillSacAndGtr(waypoints);
      fillSacAndGtr(waypoints, anchored: true);
      final first = waypoints.firstWhere((wp) => wp.timeSinceStart >= 450);
      expect(first.pressureSac, isNull);
    });

    test('VSAC has no gaps either', () {
      final waypoints = uneven();
      fillVolumeSac(waypoints, {'T1': 12.0});
      final after = waypoints.where((wp) => wp.timeSinceStart >= 120);
      expect(after.where((wp) => wp.volumeSac == null), isEmpty);
      for (final wp in after) {
        expect(wp.volumeSac, closeTo(12.0, 0.15));
      }
    });
  });
}
