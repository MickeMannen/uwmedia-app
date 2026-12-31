/// A subject followed through a video, made into the crop window's
/// keyframes (roadmap v0.2.0 D5, spec §10.123): the boxes a tracker gives
/// frame by frame are steadied, the stretches where the tracker may be on
/// something else are marked, and the window's way is thinned to the few
/// keyframes that say it. Pure Dart.
library;

import 'dart:math' as math;

import 'package:uwmedia_app/core/crop/crop_track.dart';

/// Where a tracker has the subject in one frame: a box in fractions of
/// the picture (from its top left), and how sure the tracker says it is.
class TrackedBox {
  const TrackedBox(
    this.seconds,
    this.x,
    this.y,
    this.width,
    this.height, {
    this.confidence = 1,
  });

  final double seconds;
  final double x;
  final double y;
  final double width;
  final double height;
  final double confidence;

  double get centreX => x + width / 2;
  double get centreY => y + height / 2;
  double get area => width * height;
}

/// What following a subject gave.
class Followed {
  const Followed({
    this.boxes = const [],
    this.doubtful = const [],
    this.lostAt,
  });

  /// The subject's boxes as the tracker gave them, in order of time.
  final List<TrackedBox> boxes;

  /// The stretches (start and end, seconds) to look at: where the tracker
  /// may have gone on to something else.
  final List<(double, double)> doubtful;

  /// When the tracker gave up, if it did before the end.
  final double? lostAt;

  bool get isEmpty => boxes.isEmpty;

  /// The time of the first and of the last box.
  double get start => boxes.isEmpty ? 0 : boxes.first.seconds;
  double get end => boxes.isEmpty ? 0 : boxes.last.seconds;
}

/// Under this confidence the tracker is doubted.
const followDoubtConfidence = 0.4;

/// A box that moves further than this between two frames (fractions of
/// the picture's width) has jumped.
const followJump = 0.08;

/// A box whose area changes by more than this factor within
/// [followWithin] seconds has changed what it is on, as far as can be
/// told.
const followAreaFactor = 2.0;
const followWithin = 0.5;

/// Doubt shorter than this is not shown; two stretches closer than this
/// are one.
const followShortest = 0.25;

/// The stretches of [boxes] to doubt, and the tracker's giving up as a
/// last one: the tracker's own confidence says little (it stayed at 0.8
/// on a cloud of bubbles, spec §10.123), so a jump and a sudden change of
/// the box's size count as well.
List<(double, double)> doubtfulStretches(
  List<TrackedBox> boxes, {
  double? lostAt,
}) {
  final marks = <(double, double)>[];
  var back = 0;
  for (var i = 0; i < boxes.length; i++) {
    final box = boxes[i];
    if (box.confidence < followDoubtConfidence) {
      marks.add((box.seconds, box.seconds));
    }
    if (i > 0) {
      final before = boxes[i - 1];
      final moved = math.sqrt(
        math.pow(box.centreX - before.centreX, 2) +
            math.pow(box.centreY - before.centreY, 2),
      );
      if (moved > followJump) {
        marks.add((before.seconds, box.seconds + followShortest));
      }
    }
    while (box.seconds - boxes[back].seconds > followWithin) {
      back++;
    }
    final earlier = boxes[back];
    if (earlier.area > 0 && box.area > 0) {
      final factor = box.area / earlier.area;
      if (factor > followAreaFactor || factor < 1 / followAreaFactor) {
        marks.add((earlier.seconds, box.seconds));
      }
    }
  }
  if (lostAt != null) {
    marks.add((lostAt, lostAt + followShortest));
  }
  marks.sort((a, b) => a.$1.compareTo(b.$1));
  final joined = <(double, double)>[];
  for (final mark in marks) {
    if (joined.isNotEmpty && mark.$1 - joined.last.$2 < followShortest) {
      final last = joined.removeLast();
      joined.add((last.$1, math.max(last.$2, mark.$2)));
    } else {
      joined.add(mark);
    }
  }
  return [
    for (final (from, to) in joined)
      // A single frame's dip in confidence is not a stretch; the
      // tracker's giving up always is.
      if (to - from >= followShortest || from == lostAt) (from, to),
  ];
}

/// The Smoothness a follow starts with (spec §10.123, §10.268).
const followSmoothness = 0.6;

/// The seconds a box's place is averaged over, to take the tracker's
/// tremble out of the window's way, for the page's Smoothness (0 to 1,
/// spec §10.268): 0.3 s at 0, 0.8 s at the 0.6 it starts with, 1.5 s
/// at 1, straight between. 0.8 s takes Android's tracker as calm as
/// Vision was at the 0.5 s of before (2026-12-26, on L6a's clips).
double followSteadySeconds([double smoothness = followSmoothness]) {
  final s = smoothness.isNaN ? followSmoothness : smoothness.clamp(0.0, 1.0);
  return s <= followSmoothness
      ? 0.3 + (0.8 - 0.3) * s / followSmoothness
      : 0.8 + (1.5 - 0.8) * (s - followSmoothness) / (1 - followSmoothness);
}

/// How far the window may be off the steadied way where keyframes are
/// left out, as a share of the room it has to move in.
const followTolerance = 0.01;

/// The keyframes that take a window of [windowWidth] by [windowHeight]
/// (fractions of the picture) along with the subject of [boxes], its
/// middle on the subject's as far as the picture's edges allow: each
/// box's middle averaged over [followSteadySeconds] of [smoothness], and
/// of the places that gives only those kept that the way cannot do
/// without (within [followTolerance]). Marked as not set by hand.
List<CropKeyframe> followedKeyframes(
  List<TrackedBox> boxes, {
  required double windowWidth,
  required double windowHeight,
  double smoothness = followSmoothness,
  double tolerance = followTolerance,
}) {
  final steadySeconds = followSteadySeconds(smoothness);
  if (boxes.isEmpty) {
    return const [];
  }
  // Each box's place, steadied: the mean of the middles around it.
  final places = <(double, double, double)>[];
  var from = 0;
  var to = 0;
  var sumX = 0.0;
  var sumY = 0.0;
  for (var i = 0; i < boxes.length; i++) {
    final t = boxes[i].seconds;
    while (to < boxes.length && boxes[to].seconds <= t + steadySeconds / 2) {
      sumX += boxes[to].centreX;
      sumY += boxes[to].centreY;
      to++;
    }
    while (boxes[from].seconds < t - steadySeconds / 2) {
      sumX -= boxes[from].centreX;
      sumY -= boxes[from].centreY;
      from++;
    }
    final n = to - from;
    final (at, atY) = cropPlaceCentredOn(
      sumX / n,
      sumY / n,
      windowWidth,
      windowHeight,
    );
    places.add((t, at, atY));
  }
  // Thinned (Ramer, Douglas and Peucker's way, over time): between two
  // places kept, the one furthest off the straight line is kept too
  // while it is further off than the tolerance.
  final keep = List<bool>.filled(places.length, false);
  keep[0] = true;
  keep[places.length - 1] = true;
  final open = <(int, int)>[(0, places.length - 1)];
  while (open.isNotEmpty) {
    final (a, b) = open.removeLast();
    if (b - a < 2) {
      continue;
    }
    final (ta, xa, ya) = places[a];
    final (tb, xb, yb) = places[b];
    var worst = 0.0;
    var at = -1;
    for (var i = a + 1; i < b; i++) {
      final (t, x, y) = places[i];
      final k = tb == ta ? 0.0 : (t - ta) / (tb - ta);
      final off = math.max(
        (x - (xa + (xb - xa) * k)).abs(),
        (y - (ya + (yb - ya) * k)).abs(),
      );
      if (off > worst) {
        worst = off;
        at = i;
      }
    }
    if (worst > tolerance) {
      keep[at] = true;
      open
        ..add((a, at))
        ..add((at, b));
    }
  }
  return [
    for (var i = 0; i < places.length; i++)
      if (keep[i])
        CropKeyframe(places[i].$1, places[i].$2, places[i].$3, byHand: false),
  ];
}

/// The [track] with its followed keyframes made again from what
/// [followed] has, for a window of [windowWidth] by [windowHeight]
/// (fractions of the picture), steadied by [smoothness]: what a change of
/// the window's shape or size, or of the Smoothness, asks for, so that
/// the window stays on the subject (spec §10.123 (c), §10.268). The
/// keyframes set by hand stay, and so do followed ones outside
/// what was followed; with [replaced], the followed ones and the
/// corrections ([CropKeyframe.correction]) at the times it says go too:
/// the subject followed again there.
CropTrack trackWithFollowed(
  CropTrack track,
  Followed followed, {
  required double windowWidth,
  required double windowHeight,
  double smoothness = followSmoothness,
  bool Function(double seconds)? replaced,
}) {
  if (followed.isEmpty) {
    return track;
  }
  bool within(double t) =>
      t >= followed.start - cropKeyframeApart &&
      t <= followed.end + cropKeyframeApart;
  bool goes(CropKeyframe k) {
    final again = replaced != null && replaced(k.seconds);
    if (k.byHand) {
      return k.correction && again;
    }
    return within(k.seconds) || again;
  }

  return CropTrack([
    for (final k in track.keyframes)
      if (!goes(k)) k,
    ...followedKeyframes(
      followed.boxes,
      windowWidth: windowWidth,
      windowHeight: windowHeight,
      smoothness: smoothness,
    ),
  ]);
}

/// Why a stretch is doubted.
enum FollowDoubt {
  /// The tracker gave up there.
  lost,

  /// The box jumped from one frame to the next.
  jumped,

  /// The box suddenly got much larger or smaller.
  resized,

  /// The tracker itself was unsure.
  unsure,
}

/// Why the [stretch] of [boxes] (one of [doubtfulStretches]) is doubted:
/// the weightiest of what is found in it.
FollowDoubt followDoubtOf(
  List<TrackedBox> boxes,
  (double, double) stretch, {
  double? lostAt,
}) {
  final (from, to) = stretch;
  if (lostAt != null && lostAt >= from && lostAt <= to) {
    return FollowDoubt.lost;
  }
  var resized = false;
  var back = 0;
  for (var i = 0; i < boxes.length; i++) {
    final box = boxes[i];
    while (box.seconds - boxes[back].seconds > followWithin) {
      back++;
    }
    if (box.seconds < from || box.seconds > to) {
      continue;
    }
    if (i > 0) {
      final before = boxes[i - 1];
      final moved = math.sqrt(
        math.pow(box.centreX - before.centreX, 2) +
            math.pow(box.centreY - before.centreY, 2),
      );
      if (moved > followJump) {
        return FollowDoubt.jumped;
      }
    }
    final earlier = boxes[back];
    if (earlier.area > 0 && box.area > 0) {
      final factor = box.area / earlier.area;
      resized =
          resized || factor > followAreaFactor || factor < 1 / followAreaFactor;
    }
  }
  return resized ? FollowDoubt.resized : FollowDoubt.unsure;
}
