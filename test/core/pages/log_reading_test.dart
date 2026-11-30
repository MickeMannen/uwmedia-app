import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/pages/log_reading.dart';

void main() {
  test('the count, then the time left at the pace so far', () {
    expect(logReadingText(0, 0, Duration.zero), 'Reading new dive logs…');
    expect(
      logReadingText(0, 5000, Duration.zero),
      'Reading new dive logs: 0 of 5000',
    );
    // Too early to tell.
    expect(
      logReadingText(100, 5000, const Duration(seconds: 2)),
      'Reading new dive logs: 100 of 5000',
    );
    // 1240 in 50 s: the 3760 left take some 152 s.
    expect(
      logReadingText(1240, 5000, const Duration(seconds: 50)),
      'Reading new dive logs: 1240 of 5000 (about 3 min left)',
    );
    expect(
      logReadingText(4900, 5000, const Duration(seconds: 200)),
      'Reading new dive logs: 4900 of 5000 (less than a minute left)',
    );
    expect(logReadingLeft(5000, 5000, const Duration(minutes: 3)), isNull);
    expect(
      logReadingLeft(100, 400, const Duration(seconds: 10)),
      const Duration(seconds: 30),
    );
  });

  test('the Color page\'s caption', () {
    expect(logReadingCaption(0, 0), 'Reading the dive logs…');
    expect(logReadingCaption(240, 5000), 'Reading the dive logs: 240 of 5000…');
  });
}
