/// A crop window that moves through a video (roadmap v0.2.0 D4, spec
/// §10.121; `docs/design/dynamic-tracking.md`): where the window is at
/// some times, and where it is between them.
///
/// The window has one shape and one size through a clip (owner,
/// 2026-11-19); what moves is its place, given as the Color page gives a
/// still window's (`cropWindow` of `share_sizes.dart`): `at` of the way
/// from left to right and `atY` of the way from top to bottom, each 0 to
/// 1. Pure Dart.
library;

/// Where the window is at one time.
class CropKeyframe {
  const CropKeyframe(
    this.seconds,
    this.at,
    this.atY, {
    this.byHand = true,
    this.correction = false,
  });

  /// The time in the video.
  final double seconds;

  /// The window's place: 0 to 1 from left to right and from top to bottom
  /// of the room it has to move in.
  final double at;
  final double atY;

  /// Set by the user, not by following a subject.
  final bool byHand;

  /// Set by hand to put right what following gave (a touch on the picture
  /// in the guide, spec §10.155): it goes when the subject is followed
  /// again over its time, where a keyframe set by hand otherwise stays.
  final bool correction;

  @override
  bool operator ==(Object other) =>
      other is CropKeyframe &&
      other.seconds == seconds &&
      other.at == at &&
      other.atY == atY &&
      other.byHand == byHand &&
      other.correction == correction;

  @override
  int get hashCode => Object.hash(seconds, at, atY, byHand, correction);

  @override
  String toString() =>
      'CropKeyframe($seconds, $at, $atY${byHand ? '' : ', followed'}'
      '${correction ? ', a correction' : ''})';
}

/// Two keyframes closer than this are one: a second one set there takes
/// the first one's place.
const cropKeyframeApart = 0.02;

/// The keyframes of a video, in order of time.
class CropTrack {
  CropTrack([Iterable<CropKeyframe> keyframes = const []])
    : keyframes = List.unmodifiable(
        <CropKeyframe>[...keyframes]
          ..sort((a, b) => a.seconds.compareTo(b.seconds)),
      );

  final List<CropKeyframe> keyframes;

  bool get isEmpty => keyframes.isEmpty;
  bool get isNotEmpty => keyframes.isNotEmpty;

  /// The keyframe at [seconds], within [cropKeyframeApart]; -1 for none.
  int indexAt(double seconds) => keyframes.indexWhere(
    (k) => (k.seconds - seconds).abs() < cropKeyframeApart,
  );

  /// The track with [keyframe], in place of one at the same time.
  CropTrack withKeyframe(CropKeyframe keyframe) {
    final at = indexAt(keyframe.seconds);
    return CropTrack([
      for (var i = 0; i < keyframes.length; i++)
        if (i != at) keyframes[i],
      keyframe,
    ]);
  }

  /// The track with every time [by] seconds later (earlier when
  /// negative): the times counted from another start.
  CropTrack shifted(double by) => CropTrack([
    for (final k in keyframes)
      CropKeyframe(
        k.seconds + by,
        k.at,
        k.atY,
        byHand: k.byHand,
        correction: k.correction,
      ),
  ]);

  /// The track for a window that went from [oldW] by [oldH] to [newW] by
  /// [newH] (fractions of the picture), each keyframe's window with its
  /// middle on the spot of the picture it was on ([cropPlaceKept]; spec
  /// §10.163).
  CropTrack keptFor({
    required double oldW,
    required double oldH,
    required double newW,
    required double newH,
  }) {
    if (oldW == newW && oldH == newH) {
      return this;
    }
    return CropTrack([
      for (final k in keyframes)
        () {
          final (at, atY) = cropPlaceKept(
            k.at,
            k.atY,
            oldW: oldW,
            oldH: oldH,
            newW: newW,
            newH: newH,
          );
          return CropKeyframe(
            k.seconds,
            at,
            atY,
            byHand: k.byHand,
            correction: k.correction,
          );
        }(),
    ]);
  }

  /// The track with every place moved by [dx] and [dy] (fractions of the
  /// picture) for a window of [width] by [height]: the whole way moved
  /// as one (spec §10.165). A place stops at the picture's edge.
  CropTrack movedBy(
    double dx,
    double dy, {
    required double width,
    required double height,
  }) {
    if (dx == 0 && dy == 0) {
      return this;
    }
    return CropTrack([
      for (final k in keyframes)
        () {
          final (at, atY) = cropPlaceCentredOn(
            width / 2 + k.at * (1 - width) + dx,
            height / 2 + k.atY * (1 - height) + dy,
            width,
            height,
          );
          return CropKeyframe(
            k.seconds,
            at,
            atY,
            byHand: k.byHand,
            correction: k.correction,
          );
        }(),
    ]);
  }

  /// Whether the window is in more than one place.
  bool get moves => keyframes.any(
    (k) => k.at != keyframes.first.at || k.atY != keyframes.first.atY,
  );

  /// The track without its keyframe number [index].
  CropTrack without(int index) => CropTrack([
    for (var i = 0; i < keyframes.length; i++)
      if (i != index) keyframes[i],
  ]);

  /// The window's place at [seconds]; `null` without keyframes. Before
  /// the first keyframe it is the first one's and after the last the
  /// last one's. Between two it goes from one to the other: in a straight
  /// line at an even pace with [smoothness] 0, and with 1 starting and
  /// ending gently (the pace of a smoothstep), in between a blend of the
  /// two.
  (double at, double atY)? placeAt(double seconds, {double smoothness = 0}) {
    if (keyframes.isEmpty) {
      return null;
    }
    if (seconds <= keyframes.first.seconds) {
      return (keyframes.first.at, keyframes.first.atY);
    }
    if (seconds >= keyframes.last.seconds) {
      return (keyframes.last.at, keyframes.last.atY);
    }
    var next = 1;
    while (keyframes[next].seconds < seconds) {
      next++;
    }
    final a = keyframes[next - 1];
    final b = keyframes[next];
    final span = b.seconds - a.seconds;
    final t = span <= 0 ? 1.0 : (seconds - a.seconds) / span;
    final eased = t * t * (3 - 2 * t);
    final s = smoothness.isNaN ? 0.0 : smoothness.clamp(0.0, 1.0);
    final k = t + (eased - t) * s;
    return (a.at + (b.at - a.at) * k, a.atY + (b.atY - a.atY) * k);
  }
}

/// The place that puts the middle of a window on a point of the picture:
/// the point is [x] and [y] and the window [windowW] by [windowH], all in
/// fractions of the picture. Held to 0..1: near an edge the window stops
/// at the edge and the point is off its middle. A window as wide (or as
/// high) as the picture has no room that way and stays in the middle.
(double at, double atY) cropPlaceCentredOn(
  double x,
  double y,
  double windowW,
  double windowH,
) {
  double along(double point, double window) {
    final room = 1 - window;
    if (room <= 1e-9) {
      return 0.5;
    }
    return ((point - window / 2) / room).clamp(0.0, 1.0);
  }

  return (along(x, windowW), along(y, windowH));
}

/// The place of a window [newW] by [newH] whose middle is where the
/// middle of a window [oldW] by [oldH] at [at], [atY] is (all sizes
/// fractions of the picture), as far as the picture's edges allow. A
/// place is a share of the room the window has, which changes with the
/// window's size: this keeps the spot of the picture instead (spec
/// §10.163).
(double at, double atY) cropPlaceKept(
  double at,
  double atY, {
  required double oldW,
  required double oldH,
  required double newW,
  required double newH,
}) => cropPlaceCentredOn(
  oldW / 2 + at * (1 - oldW),
  oldH / 2 + atY * (1 - oldH),
  newW,
  newH,
);

/// A window of one size moving over a picture: its top-left corner at
/// each time, in pixels of the picture. What an engine crops by.
class CropMotion {
  CropMotion({
    required this.width,
    required this.height,
    required this.roomX,
    required this.roomY,
    required this.track,
    this.smoothness = 0,
  });

  /// The window's size, and how far its corner can go right and down.
  final int width;
  final int height;
  final int roomX;
  final int roomY;

  /// Where the window is, with the times counted from the start of what
  /// is written (a part's start, not the video's).
  final CropTrack track;
  final double smoothness;

  /// The corner at [seconds].
  (double x, double y) cornerAt(double seconds) {
    final (at, atY) =
        track.placeAt(seconds, smoothness: smoothness) ?? (0.5, 0.5);
    return (roomX * at, roomY * atY);
  }

  /// The corner every [step] seconds from 0 to [duration], and at each
  /// keyframe between: an engine that goes in a straight line from one
  /// to the next is on the window's way to within a pixel or two.
  List<(double seconds, double x, double y)> samples(
    double duration, {
    double step = 0.1,
  }) {
    final times = <double>{
      for (var i = 0; i * step < duration; i++) i * step,
      duration,
      for (final k in track.keyframes)
        if (k.seconds > 0 && k.seconds < duration) k.seconds,
    }.toList()..sort();
    return [
      for (final t in times)
        () {
          final (x, y) = cornerAt(t);
          return (t, x, y);
        }(),
    ];
  }

  /// The corner's x and y as ffmpeg expressions of `t`, the frame's time
  /// in seconds: the same way as [cornerAt].
  String get ffmpegX => _expression((k) => roomX * k.at);
  String get ffmpegY => _expression((k) => roomY * k.atY);

  String _expression(double Function(CropKeyframe key) value) {
    String n(double v) {
      final text = v.toStringAsFixed(3);
      // ffmpeg reads "-0.000" as it stands; no sign for nothing.
      return double.parse(text) == 0 ? '0' : text;
    }

    // One a time: the later of two at the same time is the one in force.
    final keys = <CropKeyframe>[];
    for (final key in track.keyframes) {
      if (keys.isNotEmpty && key.seconds <= keys.last.seconds) {
        keys.removeLast();
      }
      keys.add(key);
    }
    if (keys.isEmpty) {
      return n(value(const CropKeyframe(0, 0.5, 0.5)));
    }
    final s = smoothness.isNaN ? 0.0 : smoothness.clamp(0.0, 1.0);
    var expression = n(value(keys.last));
    for (var i = keys.length - 2; i >= 0; i--) {
      final a = keys[i];
      final b = keys[i + 1];
      final from = value(a);
      final to = value(b);
      final String between;
      if ((to - from).abs() < 0.0005) {
        between = n(from);
      } else {
        final u = '((t-${n(a.seconds)})/${n(b.seconds - a.seconds)})';
        final pace = s == 0 ? u : '($u+($u*$u*(3-2*$u)-$u)*${n(s)})';
        between = '(${n(from)}+${n(to - from)}*$pace)';
      }
      expression = 'if(lt(t,${n(b.seconds)}),$between,$expression)';
    }
    return 'if(lt(t,${n(keys.first.seconds)}),${n(value(keys.first))},'
        '$expression)';
  }
}
