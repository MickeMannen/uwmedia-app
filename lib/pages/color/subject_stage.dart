/// The subject stage of the Color page (spec §10.120, roadmap v0.2.0 D1
/// and D3): one video shown large over the page, played with the page's
/// colour correction on, and a box drawn around the subject that the crop
/// is to follow. Following it is not built yet: the stage keeps the box
/// and the time it was drawn at.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/played_filter.dart';
import 'package:uwmedia_app/core/crop/crop_track.dart';
import 'package:uwmedia_app/core/crop/subject_follow.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart'
    show EngineException;
import 'package:uwmedia_app/engine/mobile_engine.dart' show SubjectTracker;

/// An engine that can give a video's frames one after the other, quickly
/// enough to play it. Without one the stage asks for a frame at a time.
abstract interface class FramePlayer {
  /// Whether it plays where the app runs; where it does not, the stage
  /// asks for a frame at a time.
  bool get plays;

  /// Whether a second reading of a video may start while one is going
  /// (ffmpeg's: a process each); a phone's engine reads one at a time.
  bool get readsTwoAtOnce;

  /// The frames of [path] from [seconds] on, [fps] a second, as RGB at
  /// [width] by [height], each with its time in the video. The listener
  /// sets the pace; one that stops listening ends the reading.
  Stream<(double, RgbImage)> playFrames(
    String path,
    double seconds,
    double fps,
    int width,
    int height,
  );
}

/// The frames of [played]; where it gives none (an engine's player that
/// cannot read this video, such as Android's with an HDR clip), those of
/// [grabbed], asked for only then.
Stream<(double, RgbImage)> playedOrGrabbed(
  Stream<(double, RgbImage)> played,
  Stream<(double, RgbImage)> Function() grabbed,
) async* {
  var any = false;
  await for (final frame in played) {
    any = true;
    yield frame;
  }
  if (!any) {
    yield* grabbed();
  }
}

/// A playing preview's frames across changes of the speed (spec §10.189,
/// §10.221), each with the speed it is shown at. [open] gives the frames
/// from a time at a speed; when [speed] says another, they are opened
/// anew from the last frame given, and the frames already given are not
/// given again. With [overlap] the old reading goes on, at the new speed,
/// until the new one's first frame is in: an ffmpeg started anew takes
/// half a second or more on Windows, and ending the old one a quarter,
/// and the picture stood still that long (owner on Windows, 2026-12-18).
/// Without it (a phone's engine reads one video at a time) the old one is
/// ended first.
Stream<(double, RgbImage, double)> switchingFrames(
  Stream<(double, RgbImage)> Function(double from, double speed) open, {
  required double from,
  required double Function() speed,
  bool overlap = false,
}) async* {
  var shown = speed();
  var current = StreamIterator(open(from, shown));
  StreamIterator<(double, RgbImage)>? next;
  Future<bool>? nextFirst;
  var nextSpeed = shown;
  var nextIn = false;
  var last = from;
  var started = false;
  // After a change: the frames of the new reading up to the last one
  // given are passed over; whether one is left.
  Future<bool> skipShown() async {
    while (current.current.$1 <= last) {
      if (!await current.moveNext()) {
        return false;
      }
    }
    return true;
  }

  try {
    while (true) {
      final wanted = speed();
      if (next == null && wanted != shown) {
        if (overlap) {
          nextSpeed = wanted;
          nextIn = false;
          final reading = StreamIterator(open(last, wanted));
          next = reading;
          final first = nextFirst = reading.moveNext();
          unawaited(
            first.then(
              (_) => nextIn = true,
              onError: (Object _) => nextIn = true,
            ),
          );
        } else {
          await current.cancel();
          shown = wanted;
          current = StreamIterator(open(last, wanted));
          if (!await current.moveNext() || !await skipShown()) {
            return;
          }
          last = current.current.$1;
          yield (last, current.current.$2, shown);
          continue;
        }
      }
      final reading = next;
      if (reading != null && nextIn) {
        final has = await nextFirst!;
        unawaited(current.cancel());
        current = reading;
        next = null;
        shown = nextSpeed;
        if (!has || !await skipShown()) {
          return;
        }
        last = current.current.$1;
        yield (last, current.current.$2, shown);
        continue;
      }
      if (!await current.moveNext()) {
        if (reading == null) {
          return;
        }
        // The old reading ended first: on with the new one.
        await nextFirst!.then((_) {}, onError: (Object _) {});
        nextIn = true;
        continue;
      }
      final (at, frame) = current.current;
      if (started && at <= last) {
        continue;
      }
      started = true;
      last = at;
      yield (at, frame, reading != null ? nextSpeed : shown);
    }
  } finally {
    await current.cancel();
    await next?.cancel();
  }
}

/// A video's frames asked for one at a time with [frameAt], each at the
/// time the clock has come to (never less than a frame of [fps] on from
/// the one before): what plays where the engine has no player, with
/// fewer frames the slower a frame comes. From [from] up to [until]
/// seconds, while [live] says so. At [speed] times the clock (2 plays
/// twice as fast).
Stream<(double, RgbImage)> grabbedFrames(
  Future<RgbImage?> Function(double seconds, int width, int height) frameAt, {
  required double from,
  required double until,
  required double fps,
  required int width,
  required int height,
  required bool Function() live,
  double speed = 1,
}) async* {
  final watch = Stopwatch()..start();
  var at = from;
  while (at < until && live()) {
    final frame = await frameAt(at, width, height);
    if (frame == null) {
      return;
    }
    yield (at, frame);
    at = math.max(at + 1 / fps, from + watch.elapsedMicroseconds / 1e6 * speed);
  }
}

/// The colour correction of a frame: the profile and the filter of an
/// analysis. `null` where the page's correction is off.
typedef SubjectLook = (ColorProfile profile, Float32List filter);

/// The seconds of video a correction's analysis is used for while
/// playing, before a later frame is analysed.
const subjectLookSeconds = 1.0;

/// The width a video is played at on a phone (a still frame is shown at
/// the preview's working width).
const subjectPlayWidth = 960;

/// The width a video is played at on a computer, whose window shows it
/// larger: 960 looked soft there (owner on Windows, 2026-12-18; spec
/// §10.222). ffmpeg gives as many frames a second at this width as at
/// 960 on the owner's Windows PC; the decoding of the video is what
/// takes the time.
const desktopPlayWidth = 1280;

/// How gently the window moves between keyframes, and how much a
/// followed subject's way is steadied (spec §10.268), until the user
/// says otherwise.
const subjectSmoothness = followSmoothness;

/// Which way [SubjectStage.follow] follows the subject from its box.
enum FollowWay { forward, backward, both }

class SubjectStage extends ChangeNotifier {
  SubjectStage({
    required this.path,
    required this.fps,
    required this.seconds,
    required this.width,
    required this.height,
    required this.stillWidth,
    this.playWidth = subjectPlayWidth,
    required this.frameAt,
    required this.player,
    required this.lookOf,
    required this.imageOf,
    double at = 0,
    this._box,
    this._boxAt,
    this.shapes = const [ShareShape.asShot],
    this.partStart = 0,
    double? partEnd,
    this._shape = ShareShape.asShot,
    double cropAt = 0.5,
    double cropAtY = 0.5,
    double cropSize = 1,
    CropTrack? track,
    double smoothness = subjectSmoothness,
    this.tracker,
    this._followed = const Followed(),
    Iterable<(double, double)> right = const [],
  }) : _position = at.clamp(0.0, math.max(0.0, seconds)),
       partEnd = partEnd ?? seconds,
       _restAt = cropAt.clamp(0.0, 1.0),
       _restAtY = cropAtY.clamp(0.0, 1.0),
       _windowSize = cropSize.clamp(minCropSize, 1.0),
       _track = track ?? CropTrack(),
       _smoothness = smoothness.clamp(0.0, 1.0),
       _right = {...right};

  final String path;

  /// The video's frame rate and length.
  final double fps;
  final double seconds;

  /// The video's size as shown (turned upright).
  final int width;
  final int height;

  /// The width a still frame is read at.
  final int stillWidth;

  /// The width the video is played at.
  final int playWidth;

  /// A frame of the video at a time, at a size.
  final Future<RgbImage?> Function(double seconds, int width, int height)
  frameAt;

  /// The engine's player; `null` where it has none.
  final FramePlayer? player;

  /// The correction of a frame, and a frame as a picture with it.
  final Future<SubjectLook?> Function(RgbImage frame) lookOf;
  final Future<ui.Image> Function(RgbImage frame, SubjectLook? look) imageOf;

  bool _disposed = false;

  // Counts what was asked for: a frame read for an earlier seek or play
  // is not shown.
  int _ticket = 0;

  /// The frame shown; the stage's own.
  ui.Image? get image => _image;
  ui.Image? _image;

  /// Where the video stands, in seconds.
  double get position => _position;
  double _position;

  bool get playing => _playing;
  bool _playing = false;

  /// Whether a frame asked for is still being read.
  bool get loading => _loading;
  bool _loading = false;

  /// The box around the subject, in fractions of the picture (0 to 1 from
  /// its top left), and the time in the video it was drawn at.
  ui.Rect? get box => _box;
  ui.Rect? _box;
  double? get boxAt => _boxAt;
  double? _boxAt;

  // -- the window ------------------------------------------------------------

  /// The part of the video the run keeps (set on the Color page).
  final double partStart;
  final double partEnd;

  /// The shapes the window can have.
  final List<ShareShape> shapes;

  /// The window's shape, and its size as a share of the largest window of
  /// that shape the picture holds (one size through the clip).
  ShareShape get shape => _shape;
  ShareShape _shape;
  double get windowSize => _windowSize;
  double _windowSize;

  /// Where the window is while it has no keyframes.
  double get restAt => _restAt;
  double _restAt;
  double get restAtY => _restAtY;
  double _restAtY;

  /// Where the window is through the video; empty while it stands still.
  CropTrack get track => _track;
  CropTrack _track;

  /// How gently the window starts and stops between two keyframes, 0 to
  /// 1.
  double get smoothness => _smoothness;
  double _smoothness;

  /// The window's place at [at]: the track's, or where it rests.
  (double, double) placeAt(double at) =>
      _track.placeAt(at, smoothness: _smoothness) ?? (_restAt, _restAtY);

  /// The window at [at] in fractions of the picture; `null` when the
  /// whole picture is kept.
  ui.Rect? windowAt(double at) {
    final (x, y) = placeAt(at);
    final crop = shapeCrop(
      _shape,
      width,
      height,
      at: x,
      atY: y,
      size: _windowSize,
    );
    return crop == null
        ? null
        : ui.Rect.fromLTWH(
            crop.x / width,
            crop.y / height,
            crop.width / width,
            crop.height / height,
          );
  }

  /// The window where the video stands.
  ui.Rect? get window => windowAt(_position);

  void setShape(ShareShape value) {
    if (value == _shape || !shapes.contains(value)) {
      return;
    }
    _resized(() {
      _shape = value;
      // Another shape's window is another window: the largest again.
      _windowSize = 1;
    });
    notifyListeners();
  }

  void setWindowSize(double value) {
    _resized(() => _windowSize = value.clamp(minCropSize, 1.0));
    notifyListeners();
  }

  // The window's width and height, fractions of the picture; the whole
  // picture when all of it is kept.
  // (From the window's own size, not from a rectangle's edges, whose
  // difference is rounded with where the window stands.)
  (double, double) get _windowShare {
    final crop = shapeCrop(_shape, width, height, size: _windowSize);
    return crop == null ? (1, 1) : (crop.width / width, crop.height / height);
  }

  // The window given another shape or size by [change]: where it rests
  // and its keyframes stay on their spots of the picture (spec §10.163),
  // and the followed keyframes are made again for the window's size.
  void _resized(void Function() change) {
    final (oldW, oldH) = _windowShare;
    change();
    final (newW, newH) = _windowShare;
    final (at, atY) = cropPlaceKept(
      _restAt,
      _restAtY,
      oldW: oldW,
      oldH: oldH,
      newW: newW,
      newH: newH,
    );
    _restAt = at;
    _restAtY = atY;
    _track = _track.keptFor(oldW: oldW, oldH: oldH, newW: newW, newH: newH);
    _applyFollowed();
  }

  void setSmoothness(double value) {
    _smoothness = value.clamp(0.0, 1.0);
    // The followed keyframes made again, steadied as much (spec §10.268).
    _applyFollowed();
    notifyListeners();
  }

  // The window's middle put on ([x], [y]) of the picture where the video
  // stands: where it rests while it has no keyframes, else a keyframe
  // here.
  void _centreOn(
    double x,
    double y, {
    bool keyframe = false,
    bool correction = false,
  }) {
    final now = window;
    if (now == null) {
      return;
    }
    final (at, atY) = cropPlaceCentredOn(x, y, now.width, now.height);
    if (_track.isEmpty && !keyframe) {
      _restAt = at;
      _restAtY = atY;
    } else {
      _track = _track.withKeyframe(
        CropKeyframe(_position, at, atY, correction: correction),
      );
    }
    notifyListeners();
  }

  /// Moves the window by [dx] and [dy], fractions of the picture.
  void moveWindow(double dx, double dy) {
    final now = window;
    if (now != null) {
      _centreOn(now.center.dx + dx, now.center.dy + dy);
    }
  }

  /// Puts the window's middle on ([x], [y]) of the picture (fractions,
  /// from its top left) where the video stands, as far as the picture's
  /// edges allow: what a finger on the subject does. With [keyframe] that
  /// is a keyframe here also when the window has none yet; without, a
  /// window with no keyframes rests there for the whole video. With
  /// [correction] a keyframe it sets puts right what following gave
  /// (the guide's touch on the picture): it goes when the subject is
  /// followed again over its time (spec §10.155).
  void centreWindowOn(
    double x,
    double y, {
    bool keyframe = false,
    bool correction = false,
  }) => _centreOn(x, y, keyframe: keyframe, correction: correction);

  /// Puts the window's middle on the subject's box.
  void centreOnSubject() {
    final subject = _box;
    if (subject != null) {
      _centreOn(subject.center.dx, subject.center.dy);
    }
  }

  /// A keyframe where the video stands, with the window as it is there.
  void addKeyframe() {
    final (at, atY) = placeAt(_position);
    _track = _track.withKeyframe(CropKeyframe(_position, at, atY));
    notifyListeners();
  }

  void removeKeyframe(int index) {
    if (index < 0 || index >= _track.keyframes.length) {
      return;
    }
    if (_track.keyframes.length == 1) {
      // The last one: the window rests where it was.
      _restAt = _track.keyframes.first.at;
      _restAtY = _track.keyframes.first.atY;
    }
    _track = _track.without(index);
    notifyListeners();
  }

  void clearKeyframes() {
    final (at, atY) = placeAt(_position);
    _restAt = at;
    _restAtY = atY;
    _track = CropTrack();
    _followed = const Followed();
    _right.clear();
    notifyListeners();
  }

  /// Whether there is anything [startOver] would drop.
  bool get hasWork => _box != null || _track.isNotEmpty || !_followed.isEmpty;

  /// Everything set on the stage dropped (0.2 fixing FIX2): the
  /// subject's box, the keyframes and what following gave; the window
  /// rests in the middle. Its shape and size stay, as the first step
  /// chooses them.
  void startOver() {
    stopFollowing();
    _box = null;
    _boxAt = null;
    _track = CropTrack();
    _followed = const Followed();
    _right.clear();
    _followError = null;
    _restAt = 0.5;
    _restAtY = 0.5;
    _asCropped = false;
    notifyListeners();
  }

  // -- how it is shown ---------------------------------------------------------

  /// How fast it plays: 1 is the video's own pace.
  double get speed => _speed;
  double _speed = 1;

  void setSpeed(double value) {
    _speed = value.clamp(0.25, 4.0);
    notifyListeners();
  }

  /// Shown without the colour correction.
  bool get original => _original;
  bool _original = false;

  void setOriginal(bool value) {
    if (value == _original) {
      return;
    }
    _original = value;
    notifyListeners();
    if (!_playing) {
      unawaited(seek(_position));
    }
  }

  /// Shown as the window cuts it, not the whole picture.
  bool get asCropped => _asCropped;
  bool _asCropped = false;

  void setAsCropped(bool value) {
    _asCropped = value;
    notifyListeners();
  }

  /// [frames] of the video on (or back, when negative), standing still.
  Future<void> step(int frames) =>
      seek(_position + frames / math.max(1.0, fps));

  // -- following the subject (spec §10.123) ------------------------------

  /// What follows a subject; `null` where the system has nothing that
  /// does.
  final SubjectTracker? tracker;

  /// What following gave last: the subject's boxes, the stretches to
  /// look at and where the tracker gave up. Empty until a subject was
  /// followed, and again when its keyframes are cleared.
  Followed get followed => _followed;
  Followed _followed;

  // The doubtful stretches found right ("Looks right" at the check, spec
  // §10.124): kept with what was followed, by their times, so that they
  // are still there when the stage opens again.
  final Set<(double, double)> _right;

  /// The stretches of [followed]'s doubtful ones that were found right:
  /// never one that is no longer doubted.
  Set<(double, double)> get right => {
    for (final stretch in _followed.doubtful)
      if (_right.contains(stretch)) stretch,
  };

  /// Whether the doubtful stretch number [index] was found right.
  bool isRight(int index) =>
      index >= 0 &&
      index < _followed.doubtful.length &&
      _right.contains(_followed.doubtful[index]);

  /// Says whether the doubtful stretch number [index] looks right.
  void setRight(int index, {required bool right}) {
    if (index < 0 || index >= _followed.doubtful.length) {
      return;
    }
    final stretch = _followed.doubtful[index];
    if (right ? _right.add(stretch) : _right.remove(stretch)) {
      notifyListeners();
    }
  }

  /// Whether a subject is being followed now.
  bool get following => _following;
  bool _following = false;

  /// Why following failed last time; `null` when it did not.
  String? get followError => _followError;
  String? _followError;

  /// Whether there is all that following needs: a tracker, the subject's
  /// box and a window to move.
  bool get canFollow =>
      tracker != null && _box != null && window != null && !_following;

  // The followed keyframes, from the boxes and the window as it is now.
  // Those set by hand stay; earlier followed ones from the first box on
  // go.
  // A follow from [from] the way [way] replaces what was followed on its
  // side of the box, to the video's end or start: the followed keyframes
  // there go, as well as those within what is followed now; those on the
  // other side stay (a follow back keeps what a follow forward set).
  // The corrections by hand (the guide's touches on the picture) on
  // that side go with them: the subject is followed again there (spec
  // §10.155).
  void _applyFollowed({double? from, FollowWay? way}) {
    if (_followed.isEmpty || window == null) {
      return;
    }
    final (windowWidth, windowHeight) = _windowShare;
    _track = trackWithFollowed(
      _track,
      _followed,
      windowWidth: windowWidth,
      windowHeight: windowHeight,
      smoothness: _smoothness,
      replaced: from == null
          ? null
          : (t) =>
                (way != FollowWay.backward && t >= from) ||
                (way != FollowWay.forward && t <= from),
    );
  }

  /// How far a [follow] is, 0 to 1; `null` while none goes on (spec
  /// §10.137).
  double? get followProgress => _followProgress;
  double? _followProgress;

  /// Follows the subject from where its box was drawn: to the video's end
  /// ([FollowWay.forward]), back to its start ([FollowWay.backward]), or
  /// both, back first (spec §10.137). Sets the window's keyframes by it:
  /// its middle on the subject's. Goes to the end and marks what it
  /// doubts (owner, 2026-11-19); [stopFollowing] ends it early with what
  /// it has. What an earlier follow found on the other side of the box
  /// is kept.
  Future<void> follow({FollowWay way = FollowWay.forward}) async {
    final subject = _box;
    final from = _boxAt;
    final follower = tracker;
    if (!canFollow || subject == null || from == null || follower == null) {
      return;
    }
    _stopPlaying();
    _following = true;
    _followError = null;
    _followProgress = 0;
    notifyListeners();
    final box = (
      x: subject.left,
      y: subject.top,
      width: subject.width,
      height: subject.height,
    );
    // Back first when both: half of the way each.
    final both = way == FollowWay.both;
    void progress(double share, double base) {
      if (!_disposed) {
        _followProgress = base + share * (both ? 0.5 : 1);
        notifyListeners();
      }
    }

    try {
      ({List<TrackedBox> boxes, double? lost, bool stopped})? back;
      ({List<TrackedBox> boxes, double? lost, bool stopped})? ahead;
      if (way != FollowWay.forward) {
        back = await follower.track(
          path,
          start: from,
          box: box,
          // Within the part the run keeps and no further (owner,
          // 2026-12-03: followed past the part's ends; spec §10.152).
          end: math.min(from, partStart),
          backward: true,
          onProgress: (f) => progress(f, 0),
        );
      }
      if (way != FollowWay.backward && !(back?.stopped ?? false)) {
        ahead = await follower.track(
          path,
          start: from,
          box: box,
          end: math.max(from, partEnd),
          onProgress: (f) => progress(f, both ? 0.5 : 0),
        );
      }
      if (_disposed) {
        return;
      }
      // Before the box, what was followed back now, else what was kept;
      // after it, the same with forward.
      final before = back != null
          ? [
              for (final b in back.boxes)
                if (b.seconds < from) b,
            ]
          : [
              for (final b in _followed.boxes)
                if (b.seconds < from) b,
            ];
      final after = ahead != null
          ? ahead.boxes
          : [
              for (final b in _followed.boxes)
                if (b.seconds >= from) b,
            ];
      // The box's own frame, from following back, when nothing is ahead.
      final atBox = ahead == null && back != null
          ? [
              for (final b in back.boxes)
                if (b.seconds >= from) b,
            ]
          : const <TrackedBox>[];
      final boxes = [...before, ...atBox, ...after];
      final found = (back?.boxes.length ?? 0) + (ahead?.boxes.length ?? 0);
      if (found == 0) {
        _followError = 'The subject could not be followed from here.';
      } else {
        final lostAhead = ahead?.lost;
        final lostBack = back?.lost;
        // The doubts of what was followed now, each way on its own (the
        // box drawn anew is no jump), and those kept of the other side.
        final kept = _followed.doubtful;
        _followed = Followed(
          boxes: boxes,
          doubtful: [
            if (back == null)
              for (final d in kept)
                if (d.$2 <= from) d,
            if (back != null) ...[
              // Where it was lost going back: the moment before it.
              if (lostBack != null)
                (math.max(0.0, lostBack - followShortest), lostBack),
              ...doubtfulStretches([...before, ...atBox]),
            ],
            if (ahead != null)
              ...doubtfulStretches(ahead.boxes, lostAt: lostAhead)
            else
              for (final d in kept)
                if (d.$1 >= from) d,
          ],
          lostAt:
              lostAhead ??
              lostBack ??
              (ahead == null ? _followed.lostAt : null),
        );
        // Followed again: nothing of it looked at yet.
        _right.clear();
        _applyFollowed(from: from, way: way);
      }
    } on EngineException catch (e) {
      _followError = e.message;
    } finally {
      _following = false;
      _followProgress = null;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Ends a [follow] that is going.
  void stopFollowing() {
    if (_following) {
      unawaited(tracker?.stopTracking());
    }
  }

  /// The frames a second the video is played at: its own up to 30, half
  /// of them over that.
  double get playFps => fps > 30 ? fps / 2 : math.max(1, fps);

  (int, int) _sized(int w) {
    final wide = math.min(w, width);
    // Even, as a video's sizes are.
    final high = math.max(2, (wide * height / width / 2).round() * 2);
    return (math.max(2, wide ~/ 2 * 2), high);
  }

  void _show(ui.Image next, double at) {
    _image?.dispose();
    _image = next;
    _position = at;
    notifyListeners();
  }

  // -- a still frame -------------------------------------------------------

  double? _seekWanted;
  bool _seeking = false;

  /// Stops playing and shows the frame at [to]. While the slider is
  /// dragged the frames are read one at a time, the latest asked for next.
  Future<void> seek(double to) async {
    _stopPlaying();
    // Within the part the run keeps, as the Color page's own line holds
    // it (owner, 2026-12-13: the guide's line went outside the part, and
    // showed there what is never written; spec §10.160 d).
    final last = math.max(0.0, seconds);
    final first = math.min(math.max(0.0, partStart), last);
    _position = math.min(
      math.max(to, first),
      math.max(first, math.min(partEnd, last)),
    );
    _seekWanted = _position;
    notifyListeners();
    if (_seeking) {
      return;
    }
    _seeking = true;
    _loading = true;
    try {
      while (_seekWanted != null && !_disposed) {
        final want = _seekWanted!;
        _seekWanted = null;
        final ticket = _ticket;
        final (w, h) = _sized(stillWidth);
        final frame = await frameAt(want, w, h);
        if (frame == null || ticket != _ticket || _disposed) {
          continue;
        }
        final next = await imageOf(
          frame,
          _original ? null : await lookOf(frame),
        );
        if (ticket != _ticket || _disposed) {
          next.dispose();
          continue;
        }
        _show(next, want);
      }
    } finally {
      _seeking = false;
      _loading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  // -- playing ---------------------------------------------------------------

  void _stopPlaying() {
    _ticket++;
    _playing = false;
  }

  /// Stops at the frame shown.
  void pause() {
    if (!_playing) {
      return;
    }
    final at = _position;
    _stopPlaying();
    notifyListeners();
    // The frame at full size in place of the smaller one played.
    unawaited(seek(at));
  }

  /// Plays from where the video stands (from the start when it stands at
  /// its end), colour corrected as the page is set.
  Future<void> play() async {
    if (_playing || _disposed) {
      return;
    }
    _seekWanted = null;
    final ticket = ++_ticket;
    _playing = true;
    // Within the part the run keeps (set on the Color page): from where
    // the video stands, or from the part's start when it stands at the
    // part's end or outside it (owner, 2026-11-29: played to the end, it
    // started again from the video's beginning).
    final outside =
        _position >= partEnd - 1 / playFps || _position < partStart - 1e-6;
    final from = outside ? partStart : _position;
    _position = from;
    notifyListeners();
    final (w, h) = _sized(playWidth);
    final streamed = player;
    final frames = streamed != null && streamed.plays
        ? playedOrGrabbed(
            streamed.playFrames(path, from, playFps, w, h),
            () => _grabbed(from, w, h, ticket),
          )
        : _grabbed(from, w, h, ticket);
    final watch = Stopwatch()..start();
    SubjectLook? look;
    // The analyses held steady and faded, as the run's are (spec
    // §10.290).
    final steady = PlayedFilter();
    var shownAt = 0.0;
    var lookAt = double.negativeInfinity;
    var looking = false;
    var first = true;
    try {
      await for (final (at, frame) in frames) {
        // To the part's end and no further.
        if (ticket != _ticket || _disposed || at > partEnd + 1e-6) {
          break;
        }
        if (first) {
          // The first frame waits for its own correction.
          final own = await lookOf(frame);
          look = own;
          if (own != null) {
            steady.add(at, own.$2);
          }
          shownAt = at;
          lookAt = at;
          first = false;
          watch.reset();
        } else if (at - lookAt >= subjectLookSeconds && !looking) {
          // A later one is analysed beside the playing.
          looking = true;
          lookAt = at;
          unawaited(
            lookOf(frame)
                .then((fresh) {
                  if (ticket == _ticket) {
                    look = fresh;
                    if (fresh != null) {
                      steady.add(shownAt, fresh.$2);
                    }
                  }
                })
                .whenComplete(() => looking = false),
          );
        }
        // No earlier than its time; a frame that is late is shown at once.
        final due =
            ((at - from) / _speed * 1e6).round() - watch.elapsedMicroseconds;
        if (due > 0) {
          await Future<void>.delayed(Duration(microseconds: due));
        }
        if (ticket != _ticket || _disposed) {
          break;
        }
        final now = look;
        final next = await imageOf(
          frame,
          _original || now == null ? null : (now.$1, steady.at(at) ?? now.$2),
        );
        shownAt = at;
        if (ticket != _ticket || _disposed) {
          next.dispose();
          break;
        }
        _show(next, math.min(at, seconds));
      }
    } finally {
      if (ticket == _ticket && !_disposed) {
        // The video's end.
        _playing = false;
        notifyListeners();
      }
    }
  }

  // What plays where the engine has no player: a frame at a time.
  Stream<(double, RgbImage)> _grabbed(double from, int w, int h, int ticket) =>
      grabbedFrames(
        frameAt,
        from: from,
        until: partEnd,
        fps: playFps,
        width: w,
        height: h,
        live: () => ticket == _ticket && !_disposed,
      );

  // -- the subject -------------------------------------------------------------

  /// The box around the subject, drawn on the frame shown; `null` takes
  /// it away. A box too small to hold anything is none.
  void setBox(ui.Rect? box) {
    if (box == null) {
      _box = null;
      _boxAt = null;
    } else {
      final held = ui.Rect.fromLTRB(
        box.left.clamp(0.0, 1.0),
        box.top.clamp(0.0, 1.0),
        box.right.clamp(0.0, 1.0),
        box.bottom.clamp(0.0, 1.0),
      );
      if (held.width < 0.01 || held.height < 0.01) {
        _box = null;
        _boxAt = null;
      } else {
        _box = held;
        _boxAt = _position;
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticket++;
    _image?.dispose();
    _image = null;
    super.dispose();
  }
}
