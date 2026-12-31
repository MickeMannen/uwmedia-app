// A playing video's correction held steady (spec §10.290).

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/played_filter.dart';

Float32List _f(double a, [double b = 0]) => Float32List.fromList([a, b]);

void main() {
  test('nothing before the first analysis; the first as it is', () {
    final played = PlayedFilter();
    expect(played.at(0), isNull);
    played.add(2, _f(1, 5));
    expect(played.at(2), [1, 5]);
    expect(played.at(9), [1, 5]);
  });

  test('one odd analysis has no say: the median of the last three', () {
    final played = PlayedFilter()
      ..add(0, _f(1))
      ..add(1, _f(1))
      // A shark in front of the water.
      ..add(2, _f(9));
    expect(played.at(3)![0], 1);
    played.add(3, _f(1));
    expect(played.at(4)![0], 1);
  });

  test('a real change is crossed over several analyses, a share at a time, '
      'and faded to within the second', () {
    final played = PlayedFilter()..add(0, _f(0));
    played.add(1, _f(10));
    // The median of 0 and 10 is 5; three tenths of the way.
    expect(played.at(2)![0], closeTo(1.5, 1e-6));
    // Half a second in: half of that step.
    expect(played.at(1.5)![0], closeTo(0.75, 1e-6));
    expect(played.at(1)![0], 0);
    played.add(2, _f(10));
    // The median of 0, 10, 10 is 10: 1.5 + 8.5 * 0.3.
    expect(played.at(3)![0], closeTo(4.05, 1e-6));
    var last = played.at(3)![0];
    for (var t = 3; t < 30; t++) {
      played.add(t.toDouble(), _f(10));
      final now = played.at(t + 1.0)![0];
      expect(now, greaterThan(last));
      last = now;
    }
    expect(last, closeTo(10, 0.01));
  });

  test('an analysis that arrives during a fade starts from what is shown', () {
    final played = PlayedFilter()
      ..add(0, _f(0))
      ..add(1, _f(10));
    // Shown at 1.5: 0.75. The next goes on from there, with no jump.
    played.add(1.5, _f(10));
    expect(played.at(1.5)![0], closeTo(0.75, 1e-6));
  });
}
