// A followed subject made into keyframes (lib/core/crop/subject_follow.dart,
// spec §10.123): the window's way steadied and thinned, and the stretches
// to doubt.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/crop/crop_track.dart';
import 'package:uwmedia_app/core/crop/subject_follow.dart';

void main() {
  // A box a tenth of the picture each way with its middle at (x, y).
  TrackedBox at(
    double seconds,
    double x,
    double y, {
    double size = 0.1,
    double confidence = 0.9,
  }) => TrackedBox(
    seconds,
    x - size / 2,
    y - size / 2,
    size,
    size,
    confidence: confidence,
  );

  group('the keyframes', () {
    test('a subject that stands still: the first and the last', () {
      final boxes = [for (var i = 0; i <= 100; i++) at(i / 50, 0.5, 0.5)];
      final keys = followedKeyframes(
        boxes,
        windowWidth: 0.5,
        windowHeight: 0.5,
      );
      expect(keys, hasLength(2));
      expect(keys.first, const CropKeyframe(0, 0.5, 0.5, byHand: false));
      expect(keys.last.seconds, 2);
      expect(
        followedKeyframes(const [], windowWidth: 1, windowHeight: 1),
        isEmpty,
      );
    });

    test('a subject that goes straight across: two say it', () {
      // From 0.3 to 0.7 of the width in four seconds, 50 frames a second.
      final boxes = [
        for (var i = 0; i <= 200; i++) at(i / 50, 0.3 + 0.4 * i / 200, 0.5),
      ];
      final keys = followedKeyframes(boxes, windowWidth: 0.5, windowHeight: 1);
      // The averaging flattens the two ends a little, so a few more than
      // two; far fewer than the 201 boxes.
      expect(keys.length, lessThan(8));
      expect(keys.every((k) => !k.byHand), isTrue);
      // The window's middle is on the subject's: at 2 s the subject is at
      // 0.5, the window half the picture wide, so half way of its room.
      final track = CropTrack(keys);
      expect(track.placeAt(2)!.$1, closeTo(0.5, 0.01));
      expect(track.placeAt(1)!.$1, closeTo((0.4 - 0.25) / 0.5, 0.015));
      // No room up and down for a window as high as the picture.
      expect(track.placeAt(1)!.$2, 0.5);
    });

    test('a turn is kept, the tracker\'s tremble is not', () {
      final random = math.Random(7);
      // Right for two seconds, then back, with a tremble of a hundredth.
      final boxes = [
        for (var i = 0; i <= 200; i++)
          at(
            i / 50,
            0.3 +
                0.3 * (i <= 100 ? i / 100 : (200 - i) / 100) +
                (random.nextDouble() - 0.5) * 0.02,
            0.5 + (random.nextDouble() - 0.5) * 0.02,
          ),
      ];
      // Steadied over half a second (the Smoothness that gives it), as
      // the follow was before §10.268.
      final keys = followedKeyframes(
        boxes,
        windowWidth: 0.4,
        windowHeight: 0.4,
        smoothness: 0.24,
      );
      expect(keys.length, lessThan(20));
      // One near the turn.
      expect(keys.any((k) => (k.seconds - 2).abs() < 0.4), isTrue);
      final track = CropTrack(keys);
      // The window stays on the subject's steadied way.
      for (var i = 20; i <= 180; i += 10) {
        final x = 0.3 + 0.3 * (i <= 100 ? i / 100 : (200 - i) / 100);
        final want = (x - 0.2) / 0.6;
        expect(
          track.placeAt(i / 50)!.$1,
          closeTo(want, 0.05),
          reason: 'at ${i / 50}',
        );
      }
      // At the Smoothness a follow starts with (0.8 s) the turn is
      // rounded a little more: the price of a calmer way. Within 0.06 of
      // the room at the turn, 0.05 elsewhere.
      final calm = CropTrack(
        followedKeyframes(boxes, windowWidth: 0.4, windowHeight: 0.4),
      );
      for (var i = 20; i <= 180; i += 10) {
        final x = 0.3 + 0.3 * (i <= 100 ? i / 100 : (200 - i) / 100);
        expect(
          calm.placeAt(i / 50)!.$1,
          closeTo((x - 0.2) / 0.6, (i - 100).abs() <= 10 ? 0.06 : 0.05),
          reason: 'at ${i / 50}',
        );
      }
    });

    test('Smoothness sets how long the way is steadied (spec §10.268)', () {
      expect(followSteadySeconds(0), closeTo(0.3, 1e-9));
      expect(followSteadySeconds(), closeTo(0.8, 1e-9));
      expect(followSteadySeconds(followSmoothness), closeTo(0.8, 1e-9));
      expect(followSteadySeconds(1), closeTo(1.5, 1e-9));
      expect(followSteadySeconds(0.3), closeTo(0.55, 1e-9));
      expect(followSteadySeconds(2), closeTo(1.5, 1e-9));
      expect(followSteadySeconds(double.nan), closeTo(0.8, 1e-9));
      // A subject going steadily right with a tremble: the smoother, the
      // calmer the window's way and the fewer keyframes.
      final random = math.Random(3);
      final boxes = [
        for (var i = 0; i <= 300; i++)
          at(
            i / 50,
            0.3 + 0.4 * i / 300 + (random.nextDouble() - 0.5) * 0.03,
            0.5,
          ),
      ];
      double restless(double smoothness) {
        final track = CropTrack(
          followedKeyframes(
            boxes,
            windowWidth: 0.3,
            windowHeight: 1,
            smoothness: smoothness,
          ),
        );
        // How much the speed changes from one frame to the next.
        var sum = 0.0;
        double? speed;
        for (var i = 51; i < 250; i++) {
          final v = track.placeAt(i / 50)!.$1 - track.placeAt((i - 1) / 50)!.$1;
          if (speed != null) {
            sum += (v - speed).abs();
          }
          speed = v;
        }
        return sum;
      }

      expect(restless(1), lessThan(restless(followSmoothness)));
      expect(restless(followSmoothness), lessThan(restless(0)));
    });

    test('at the picture\'s edge the window stops', () {
      final boxes = [
        for (var i = 0; i <= 50; i++) at(i / 50, 0.02 + 0.1 * i / 50, 0.5),
      ];
      final keys = followedKeyframes(
        boxes,
        windowWidth: 0.5,
        windowHeight: 0.5,
      );
      expect(keys.every((k) => k.at == 0), isTrue);
    });
  });

  group('the stretches to doubt', () {
    final steady = [for (var i = 0; i <= 250; i++) at(i / 50, 0.5, 0.5)];

    test('a steady, sure subject: none', () {
      expect(doubtfulStretches(steady), isEmpty);
      expect(doubtfulStretches(const []), isEmpty);
    });

    test('low confidence for a while, not for a frame', () {
      final boxes = [
        for (var i = 0; i <= 250; i++)
          at(
            i / 50,
            0.5,
            0.5,
            confidence: (i >= 100 && i <= 150) || i == 200 ? 0.2 : 0.9,
          ),
      ];
      final doubt = doubtfulStretches(boxes);
      expect(doubt, hasLength(1));
      expect(doubt.single.$1, closeTo(2, 1e-9));
      expect(doubt.single.$2, closeTo(3, 1e-9));
    });

    test('a jump', () {
      final boxes = [
        for (var i = 0; i <= 250; i++) at(i / 50, i < 120 ? 0.3 : 0.6, 0.5),
      ];
      final doubt = doubtfulStretches(boxes);
      expect(doubt, hasLength(1));
      expect(doubt.single.$1, closeTo(119 / 50, 1e-9));
      expect(doubt.single.$2, greaterThan(2.6));
    });

    test('the box suddenly much smaller', () {
      final boxes = [
        for (var i = 0; i <= 250; i++)
          at(i / 50, 0.5, 0.5, size: i < 100 ? 0.2 : 0.1),
      ];
      final doubt = doubtfulStretches(boxes);
      expect(doubt, hasLength(1));
      expect(doubt.single.$1, lessThanOrEqualTo(2));
      expect(doubt.single.$2, closeTo(2.5, 0.05));
      // Slowly smaller is the subject swimming away: no doubt.
      final away = [
        for (var i = 0; i <= 250; i++)
          at(i / 50, 0.5, 0.5, size: 0.2 - 0.1 * i / 250),
      ];
      expect(doubtfulStretches(away), isEmpty);
    });

    test('the tracker giving up is always one, and close ones are one', () {
      final doubt = doubtfulStretches(steady.sublist(0, 100), lostAt: 2);
      expect(doubt.single.$1, 2);
      final boxes = [
        for (var i = 0; i <= 250; i++)
          at(
            i / 50,
            0.5,
            0.5,
            confidence: (i >= 100 && i <= 120) || (i >= 125 && i <= 150)
                ? 0.1
                : 0.9,
          ),
      ];
      expect(doubtfulStretches(boxes), hasLength(1));
    });
  });

  test('why a stretch is doubted', () {
    final steady = [for (var i = 0; i <= 250; i++) at(i / 50, 0.5, 0.5)];
    // The tracker gave up.
    expect(
      followDoubtOf(steady.sublist(0, 100), (2, 2.25), lostAt: 2),
      FollowDoubt.lost,
    );
    // A jump.
    final jumped = [
      for (var i = 0; i <= 250; i++) at(i / 50, i < 120 ? 0.3 : 0.6, 0.5),
    ];
    expect(
      followDoubtOf(jumped, doubtfulStretches(jumped).single),
      FollowDoubt.jumped,
    );
    // Suddenly smaller.
    final smaller = [
      for (var i = 0; i <= 250; i++)
        at(i / 50, 0.5, 0.5, size: i < 100 ? 0.2 : 0.1),
    ];
    expect(
      followDoubtOf(smaller, doubtfulStretches(smaller).single),
      FollowDoubt.resized,
    );
    // Only the tracker's own doubt.
    final unsure = [
      for (var i = 0; i <= 250; i++)
        at(i / 50, 0.5, 0.5, confidence: i >= 100 && i <= 150 ? 0.2 : 0.9),
    ];
    expect(
      followDoubtOf(unsure, doubtfulStretches(unsure).single),
      FollowDoubt.unsure,
    );
  });

  test('what following gave: its ends', () {
    const none = Followed();
    expect(none.isEmpty, isTrue);
    expect((none.start, none.end), (0, 0));
    final some = Followed(boxes: [at(3, 0.5, 0.5), at(9, 0.5, 0.5)]);
    expect((some.start, some.end), (3, 9));
    expect(at(0, 0.5, 0.25).centreY, closeTo(0.25, 1e-12));
    expect(at(0, 0.5, 0.5, size: 0.2).area, closeTo(0.04, 1e-12));
  });
}
