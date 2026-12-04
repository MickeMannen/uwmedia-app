// A dive's start set by hand (spec §10.153): what is kept, and a dive
// moved by it.
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/dive_times.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

void main() {
  final logged = naive(2026, 11, 9, 10, 15);

  test('kept by the file and the start the computer logged', () {
    var times = const DiveTimes();
    expect(times.shiftOf('a.uddf', logged), Duration.zero);
    times = times.moved('a.uddf', logged, const Duration(hours: -1));
    expect(times.shiftOf('a.uddf', logged), const Duration(hours: -1));
    // Another dive of the file, or another file: not moved.
    expect(times.shiftOf('a.uddf', naive(2026, 11, 9, 13)), Duration.zero);
    expect(times.shiftOf('b.uddf', logged), Duration.zero);
    expect(times.markOf('a.uddf'), 'a.uddf|2026-11-09T10:15:00=-3600');
    expect(times.markOf('b.uddf'), '');
    // Through its file, and put back with nothing kept.
    final again = DiveTimes.fromJson(times.toJson());
    expect(again.shiftOf('a.uddf', logged), const Duration(hours: -1));
    expect(again.moved('a.uddf', logged, Duration.zero).isEmpty, isTrue);
    expect(DiveTimes.fromJson('nonsense').isEmpty, isTrue);
  });

  test('a dive moved: its start, its end and every sample', () {
    final dive = Dive(
      startTime: logged,
      endTime: logged.add(const Duration(minutes: 40)),
      waypoints: [
        for (final t in [0, 60, 2400])
          Waypoint(
            timestamp: logged.add(Duration(seconds: t)),
            timeSinceStart: t,
          ),
      ],
    );
    expect(
      dive.getWaypointAt(logged.add(const Duration(seconds: 70))),
      isNotNull,
    );
    dive.shiftTime(const Duration(hours: 1));
    expect(dive.startTime, naive(2026, 11, 9, 11, 15));
    expect(dive.endTime, naive(2026, 11, 9, 11, 55));
    expect(dive.duration, 2400);
    expect(dive.waypoints.map((w) => w.timestamp.hour), [11, 11, 11]);
    // Found at the new time, not the old.
    expect(
      dive.getWaypointAt(naive(2026, 11, 9, 11, 16, 10))!.timeSinceStart,
      60,
    );
  });
}
