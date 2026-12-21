// The subject stage of the Color page (lib/pages/color/subject_stage.dart,
// spec §10.120): the still frame, playing with the correction asked for
// along the video, pausing, the box around the subject, and playing where
// the engine has no player.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/crop/crop_track.dart';
import 'package:uwmedia_app/core/crop/subject_follow.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart'
    show EngineException;
import 'package:uwmedia_app/engine/mobile_engine.dart' show SubjectTracker;
import 'package:uwmedia_app/pages/color/subject_stage.dart';
import 'package:uwmedia_app/pages/color/subject_stage_page.dart'
    show followingText;

class FakeTracker implements SubjectTracker {
  final asked =
      <(double, ({double x, double y, double width, double height}))>[];
  final ways = <bool>[];
  final ends = <double?>[];
  List<TrackedBox> boxes = [];
  List<TrackedBox> backBoxes = [];
  double? lost;
  double? backLost;
  EngineException? error;
  int stops = 0;
  final told = <double>[];

  @override
  Future<({List<TrackedBox> boxes, double? lost, bool stopped})> track(
    String path, {
    required double start,
    required ({double x, double y, double width, double height}) box,
    double? end,
    bool backward = false,
    void Function(double fraction)? onProgress,
  }) async {
    asked.add((start, box));
    ways.add(backward);
    ends.add(end);
    onProgress?.call(0.5);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    onProgress?.call(1);
    if (error != null) {
      throw error!;
    }
    return backward
        ? (boxes: backBoxes, lost: backLost, stopped: false)
        : (boxes: boxes, lost: lost, stopped: false);
  }

  @override
  Future<void> stopTracking() async => stops++;
}

class FakePlayer implements FramePlayer {
  final asked = <(double, double, int, int)>[];

  /// How many frames a play gives.
  int count = 5;

  /// Whether it plays here; a frame at a time is asked for when not.
  @override
  bool plays = true;

  @override
  bool get readsTwoAtOnce => false;

  /// Set when the listener stopped before the frames ran out.
  bool cut = false;

  @override
  Stream<(double, RgbImage)> playFrames(
    String path,
    double seconds,
    double fps,
    int width,
    int height,
  ) async* {
    asked.add((seconds, fps, width, height));
    var given = 0;
    try {
      for (; given < count; given++) {
        yield (
          seconds + given / fps,
          RgbImage(width, height, Uint8List(width * height * 3)),
        );
      }
    } finally {
      cut = given < count;
    }
  }
}

void main() {
  late List<(double, int, int)> grabbed;
  late List<int> looked;
  late List<SubjectLook?> drawnWith;
  // The pictures drawn to the end ([drawnWith] counts those begun).
  late int drawnDone;
  final look = (const ColorProfile(), Float32List(11));

  SubjectStage stage({
    FramePlayer? player,
    double fps = 50,
    double seconds = 10,
    double at = 0,
    bool color = true,
    int playWidth = subjectPlayWidth,
  }) => SubjectStage(
    path: '/m/Abyss.MP4',
    fps: fps,
    seconds: seconds,
    width: 3840,
    height: 2160,
    stillWidth: 1920,
    playWidth: playWidth,
    frameAt: (seconds, width, height) async {
      grabbed.add((seconds, width, height));
      return RgbImage(width, height, Uint8List(width * height * 3));
    },
    player: player,
    lookOf: (frame) async {
      looked.add(frame.width);
      return color ? look : null;
    },
    imageOf: (frame, look) async {
      drawnWith.add(look);
      final image = await createTestImage(width: 4, height: 2);
      drawnDone++;
      return image;
    },
    at: at,
  );

  setUp(() {
    grabbed = [];
    looked = [];
    drawnWith = [];
    drawnDone = 0;
  });

  // Until the still frame asked for is grabbed and drawn to the end: a
  // check made while `createTestImage` still runs is refused by the test
  // framework (GitHub's macOS runner, 0.3.4: a fixed 50 ms was too short).
  Future<void> stillDrawn() async {
    for (var i = 0; i < 300; i++) {
      if (grabbed.isNotEmpty && drawnDone == drawnWith.length) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  testWidgets('a still frame: at the preview size, the latest asked for', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final s = stage(at: 2.5);
      expect(s.position, 2.5);
      expect(s.image, isNull);
      await s.seek(2.5);
      expect(grabbed.single, (2.5, 1920, 1080));
      expect(s.image, isNotNull);
      expect(drawnWith.single, look);
      expect(s.loading, isFalse);

      // The slider dragged: the first is read, then the last, not those
      // between; the slider stands where it was put at once.
      grabbed.clear();
      final first = s.seek(4);
      unawaited(s.seek(5));
      unawaited(s.seek(6));
      expect(s.position, 6);
      await first;
      expect([for (final g in grabbed) g.$1], [4, 6]);
      expect(s.position, 6);

      // Never past the ends.
      await s.seek(99);
      expect(s.position, 10);
      await s.seek(-1);
      expect(s.position, 0);
      s.dispose();
    });
  });

  testWidgets('playing: half the frames of a 50 fps clip, corrected', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final player = FakePlayer();
      final s = stage(player: player, at: 1);
      expect(s.playFps, 25);
      final positions = <double>[];
      s.addListener(() {
        if (s.playing && s.image != null) {
          positions.add(s.position);
        }
      });
      await s.play();
      // From where it stood, at the play size, even numbers.
      expect(player.asked.single, (1.0, 25.0, 960, 540));
      expect(positions.toSet(), {1.0, 1.04, 1.08, 1.12, 1.16});
      expect(s.playing, isFalse);
      expect(s.position, closeTo(1.16, 1e-9));
      // The first frame's own correction, on every frame shown.
      expect(looked, [960]);
      expect(drawnWith, everyElement(look));
      expect(drawnWith, hasLength(5));
      expect(grabbed, isEmpty);
      s.dispose();
    });
  });

  testWidgets('playing on a computer: wider (owner on Windows, 2026-12-18; '
      'spec §10.222)', (tester) async {
    await tester.runAsync(() async {
      final player = FakePlayer();
      final s = stage(player: player, at: 1, playWidth: desktopPlayWidth);
      await s.play();
      expect(player.asked.single, (1.0, 25.0, 1280, 720));
      expect(looked, [1280]);
      s.dispose();
    });
  });

  testWidgets('playing: the correction is looked at again a second on', (
    tester,
  ) async {
    await tester.runAsync(() async {
      // Two frames a second, so that five frames are two seconds.
      final player = FakePlayer();
      final s = stage(player: player, fps: 2, seconds: 60);
      await s.play();
      // At 0, and at the frames a second and two seconds on.
      expect(looked, hasLength(3));
      s.dispose();
    });
  });

  testWidgets('playing with the correction off, and from the end', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final player = FakePlayer()..count = 2;
      final s = stage(player: player, at: 10, color: false);
      await s.play();
      // At its end it starts over.
      expect(player.asked.single.$1, 0);
      expect(drawnWith, [null, null]);
      s.dispose();
    });
  });

  testWidgets('playing stays within the part the run keeps', (tester) async {
    await tester.runAsync(() async {
      SubjectStage parted(FakePlayer player, double at) => SubjectStage(
        path: '/m/Abyss.MP4',
        fps: 50,
        seconds: 10,
        width: 3840,
        height: 2160,
        stillWidth: 1920,
        frameAt: (seconds, w, h) async => RgbImage(w, h, Uint8List(w * h * 3)),
        player: player,
        lookOf: (frame) async => null,
        imageOf: (frame, look) => createTestImage(width: 4, height: 2),
        at: at,
        // The Color page's part: from the third second to a tenth past it.
        partStart: 3,
        partEnd: 3.1,
      );
      // Inside the part: from where it stands, to the part's end and no
      // further, though the player has more frames.
      var player = FakePlayer()..count = 1000;
      var s = parted(player, 3.04);
      await s.play();
      expect(player.asked.single.$1, 3.04);
      expect(s.position, lessThanOrEqualTo(3.1 + 1e-6));
      expect(s.position, greaterThan(3.04));
      expect(s.playing, isFalse);
      expect(player.cut, isTrue);
      // Played to the part's end: again from the part's start, not from
      // the video's (owner, 2026-11-29).
      player = FakePlayer()..count = 1000;
      await s.seek(3.1);
      s = parted(player, 3.1);
      await s.play();
      expect(player.asked.single.$1, 3);
      // Standing before the part, or after it: from the part's start.
      for (final at in [0.0, 9.5]) {
        player = FakePlayer()..count = 1000;
        s = parted(player, at);
        await s.play();
        expect(player.asked.single.$1, 3, reason: '$at');
        s.dispose();
      }
    });
  });

  testWidgets('pause: the reading ends, the frame is shown at full size', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final player = FakePlayer()..count = 1000;
      final s = stage(player: player);
      final playing = s.play();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(s.playing, isTrue);
      s.pause();
      expect(s.playing, isFalse);
      await playing;
      expect(player.cut, isTrue);
      final stopped = s.position;
      expect(stopped, greaterThan(0));
      expect(stopped, lessThan(1));
      // The still frame of where it stopped.
      await stillDrawn();
      expect(grabbed.single, (stopped, 1920, 1080));
      expect(s.position, stopped);

      // A seek while playing stops it too.
      final again = s.play();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await s.seek(7);
      await again;
      expect(s.playing, isFalse);
      expect(s.position, 7);
      s.dispose();
    });
  });

  testWidgets('a player that does not play here: a frame at a time', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final player = FakePlayer()..plays = false;
      final s = stage(player: player, fps: 25, seconds: 0.2);
      await s.play();
      expect(player.asked, isEmpty);
      expect(grabbed, isNotEmpty);
      s.dispose();
    });
  });

  testWidgets('no player: a frame at a time, as the clock goes', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final s = stage(fps: 25, seconds: 0.2);
      await s.play();
      expect(s.playing, isFalse);
      expect(grabbed, isNotEmpty);
      expect(grabbed.first, (0.0, 960, 540));
      // In order, none at or past the end.
      final times = [for (final g in grabbed) g.$1];
      expect(times, orderedEquals([...times]..sort()));
      expect(times.last, lessThan(0.2));
      s.dispose();
    });
  });

  SubjectStage windowed({CropTrack? track, double at = 0}) => SubjectStage(
    path: '/m/Abyss.MP4',
    fps: 50,
    seconds: 10,
    width: 3840,
    height: 2160,
    stillWidth: 1920,
    frameAt: (seconds, width, height) async {
      grabbed.add((seconds, width, height));
      return RgbImage(width, height, Uint8List(width * height * 3));
    },
    player: null,
    lookOf: (frame) async {
      looked.add(frame.width);
      return look;
    },
    imageOf: (frame, look) async {
      drawnWith.add(look);
      return createTestImage(width: 4, height: 2);
    },
    at: at,
    shapes: const [
      ShareShape.asShot,
      ShareShape.portraitCropped,
      ShareShape.squareCropped,
    ],
    shape: ShareShape.squareCropped,
    track: track,
  );

  test('the window: its shape and size, where it rests, moved', () {
    final s = windowed();
    // A square as high as the picture, in the middle.
    expect(s.shape, ShareShape.squareCropped);
    expect(s.windowSize, 1);
    final first = s.window!;
    expect(first.height, 1);
    expect(first.width, closeTo(2160 / 3840, 1e-9));
    expect(first.center.dx, closeTo(0.5, 1e-3));

    // Moved a tenth of the picture to the right: no keyframe, it rests
    // there for the whole video.
    s.moveWindow(0.1, 0.3);
    expect(s.track.isEmpty, isTrue);
    expect(s.window!.center.dx, closeTo(0.6, 1e-3));
    expect(s.windowAt(9)!.center.dx, closeTo(0.6, 1e-3));
    // No room up and down for a window as high as the picture.
    expect(s.window!.top, 0);
    // Never past the edge.
    s.moveWindow(5, 0);
    expect(s.window!.right, closeTo(1, 1e-3));
    expect(s.restAt, 1);

    // Smaller: half the largest square.
    s.setWindowSize(0.5);
    expect(s.window!.height, closeTo(0.5, 1e-3));
    s.setWindowSize(0.01);
    expect(s.windowSize, minCropSize);

    // Another shape starts at its largest; one not offered is not taken.
    s.setShape(ShareShape.portraitCropped);
    expect(s.shape, ShareShape.portraitCropped);
    expect(s.windowSize, 1);
    s.setShape(ShareShape.landscapeCropped);
    expect(s.shape, ShareShape.portraitCropped);
    // The whole picture as shot: no window.
    s.setShape(ShareShape.asShot);
    expect(s.window, isNull);
    final rest = s.restAt;
    s.moveWindow(0.1, 0.1);
    expect(s.restAt, rest);
    s.dispose();
  });

  test('another size or shape keeps the window on its spot of the picture '
      '(spec §10.163)', () {
    // Where it rests.
    final s = windowed()..moveWindow(0.1, 0);
    expect(s.window!.center.dx, closeTo(0.6, 1e-3));
    s.setWindowSize(0.5);
    expect(s.window!.center.dx, closeTo(0.6, 1e-3));
    expect(s.window!.center.dy, closeTo(0.5, 1e-3));
    s.setShape(ShareShape.portraitCropped);
    expect(s.window!.center.dx, closeTo(0.6, 1e-3));
    s.dispose();

    // A keyframe set by hand, and the place between two.
    final k = windowed()
      ..setWindowSize(0.5)
      ..centreWindowOn(0.3, 0.4, keyframe: true);
    expect(k.track.keyframes.single.byHand, isTrue);
    final before = k.window!.center;
    expect(before.dx, closeTo(0.3, 1e-3));
    expect(before.dy, closeTo(0.4, 1e-3));
    k.setWindowSize(0.8);
    expect(k.window!.center.dx, closeTo(0.3, 2e-3));
    expect(k.window!.center.dy, closeTo(0.4, 2e-3));
    // As far as the edges allow: the largest square has no room up and
    // down.
    k.setWindowSize(1);
    expect(k.window!.center.dx, closeTo(0.3, 2e-3));
    expect(k.window!.center.dy, closeTo(0.5, 1e-3));
    k.dispose();
  });

  testWidgets('keyframes: added where the video stands, moved, removed', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final s = windowed();
      s.addKeyframe();
      expect(s.track.keyframes.single, const CropKeyframe(0, 0.5, 0.5));
      // With a keyframe, moving the window sets one where the video
      // stands; at the same time it is the same one.
      await s.seek(4);
      s.moveWindow(0.2, 0);
      expect(s.track.keyframes, hasLength(2));
      expect(s.track.keyframes.last.seconds, 4);
      expect(s.track.keyframes.last.byHand, isTrue);
      s.moveWindow(0.01, 0);
      expect(s.track.keyframes, hasLength(2));
      // Between the two the window is on its way: half way at 2 seconds,
      // whatever the smoothness.
      final end = s.windowAt(4)!.center.dx;
      expect(end, closeTo(0.71, 1e-3));
      expect(s.windowAt(2)!.center.dx, closeTo((0.5 + end) / 2, 1e-3));
      s.setSmoothness(0);
      final straight = s.windowAt(1)!.center.dx;
      s.setSmoothness(1);
      expect(s.windowAt(1)!.center.dx, lessThan(straight));
      s.setSmoothness(7);
      expect(s.smoothness, 1);

      // The window centred on the subject: a keyframe too.
      await s.seek(8);
      s
        ..setBox(const ui.Rect.fromLTRB(0.3, 0.4, 0.5, 0.6))
        ..centreOnSubject();
      expect(s.track.keyframes, hasLength(3));
      expect(s.window!.center.dx, closeTo(0.4, 1e-3));

      s.removeKeyframe(1);
      expect([for (final k in s.track.keyframes) k.seconds], [0, 8]);
      s.removeKeyframe(9);
      expect(s.track.keyframes, hasLength(2));
      // Cleared: the window rests where it was at this time.
      s.clearKeyframes();
      expect(s.track.isEmpty, isTrue);
      expect(s.window!.center.dx, closeTo(0.4, 1e-3));
      // The last one removed: it rests where that one had it.
      s
        ..addKeyframe()
        ..removeKeyframe(0);
      expect(s.track.isEmpty, isTrue);
      expect(s.window!.center.dx, closeTo(0.4, 1e-3));
      s.dispose();
    });
  });

  testWidgets('a frame at a time, the original, the speed', (tester) async {
    await tester.runAsync(() async {
      final s = windowed(at: 1);
      await s.step(1);
      expect(s.position, closeTo(1.02, 1e-9));
      await s.step(-2);
      expect(s.position, closeTo(0.98, 1e-9));
      expect(drawnWith, [look, look]);

      // The original: the frame shown again, uncorrected; and back.
      s.setOriginal(true);
      expect(s.original, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(drawnWith.last, isNull);
      s.setOriginal(false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(drawnWith.last, look);

      s.setAsCropped(true);
      expect(s.asCropped, isTrue);
      s.setSpeed(2);
      expect(s.speed, 2);
      s.setSpeed(99);
      expect(s.speed, 4);
      s.dispose();
    });
  });

  testWidgets('twice as fast: the frames come in half the time', (
    tester,
  ) async {
    await tester.runAsync(() async {
      Future<int> timed(double speed) async {
        final player = FakePlayer()..count = 6;
        // Five frames a second: six frames are a second of video.
        final s = stage(player: player, fps: 5, seconds: 60)..setSpeed(speed);
        final watch = Stopwatch()..start();
        await s.play();
        s.dispose();
        return watch.elapsedMilliseconds;
      }

      final normal = await timed(1);
      final fast = await timed(4);
      expect(normal, greaterThan(900));
      expect(fast, lessThan(600));
    });
  });

  testWidgets('following: the tracker\'s boxes become the keyframes', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final tracker = FakeTracker();
      final s = SubjectStage(
        path: '/m/Abyss.MP4',
        fps: 50,
        seconds: 10,
        width: 3840,
        height: 2160,
        stillWidth: 1920,
        frameAt: (seconds, w, h) async => RgbImage(w, h, Uint8List(w * h * 3)),
        player: null,
        lookOf: (frame) async => null,
        imageOf: (frame, look) => createTestImage(width: 4, height: 2),
        shapes: const [ShareShape.asShot, ShareShape.squareCropped],
        shape: ShareShape.squareCropped,
        tracker: tracker,
      );
      // Nothing to follow without a box.
      expect(s.canFollow, isFalse);
      await s.follow();
      expect(tracker.asked, isEmpty);

      await s.seek(2);
      s.setBox(const ui.Rect.fromLTRB(0.3, 0.4, 0.4, 0.6));
      expect(s.canFollow, isTrue);
      // A keyframe by hand before the box, one after it, and an earlier
      // followed one after it.
      s.addKeyframe();
      await s.seek(1);
      s.addKeyframe();
      await s.seek(2);

      // The subject goes right from 0.35 to 0.65 between 2 and 8 seconds,
      // and jumps at 6.
      tracker.boxes = [
        for (var i = 0; i <= 300; i++)
          TrackedBox(
            2 + i / 50,
            0.3 + 0.3 * i / 300 + (i >= 200 ? 0.15 : 0),
            0.4,
            0.1,
            0.2,
            confidence: 0.9,
          ),
      ];
      final going = s.follow();
      expect(s.following, isTrue);
      expect(s.canFollow, isFalse);
      await going;
      expect(s.following, isFalse);
      expect(s.followError, isNull);
      // From where the box was drawn, with the box.
      expect(tracker.asked.single.$1, 2);
      expect(tracker.asked.single.$2.x, closeTo(0.3, 1e-9));
      expect(tracker.asked.single.$2.height, closeTo(0.2, 1e-9));

      expect((s.followed.start, s.followed.end), (2, 8));
      // The jump is doubted.
      expect(s.followed.doubtful, hasLength(1));
      expect(s.followed.doubtful.single.$1, closeTo(2 + 199 / 50, 1e-9));
      // The keyframes: those by hand kept, the followed ones few.
      final hand = s.track.keyframes.where((k) => k.byHand).toList();
      expect([for (final k in hand) k.seconds], [1, 2]);
      final followed = s.track.keyframes.where((k) => !k.byHand).toList();
      expect(followed.length, inInclusiveRange(2, 20));
      expect(followed.first.seconds, 2);
      expect(followed.last.seconds, 8);
      // The window's middle is on the subject's (0.5 at 4 seconds: its
      // box's left edge is 0.4 then, 0.1 wide).
      expect(s.windowAt(4)!.center.dx, closeTo(0.45, 0.02));

      // Another size: the followed keyframes are made again for it, the
      // window still on the subject.
      s.setWindowSize(0.5);
      expect(s.windowAt(4)!.center.dx, closeTo(0.45, 0.02));
      expect(s.track.keyframes.where((k) => k.byHand), hasLength(2));

      // Followed again from a later box: the earlier followed keyframes
      // before it stay, those after it are replaced.
      await s.seek(5);
      s.setBox(const ui.Rect.fromLTRB(0.1, 0.1, 0.2, 0.2));
      tracker.boxes = [
        for (var i = 0; i <= 100; i++)
          TrackedBox(5 + i / 50, 0.1, 0.1, 0.1, 0.1, confidence: 0.9),
      ];
      await s.follow();
      final again = s.track.keyframes.where((k) => !k.byHand).toList();
      expect(again.first.seconds, 2);
      expect(again.last.seconds, 7);
      expect(again.where((k) => k.seconds > 7), isEmpty);
      expect(s.followed.doubtful, isEmpty);

      // The tracker gives nothing, and the engine fails: said, the
      // keyframes left as they were.
      final before = s.track.keyframes.length;
      tracker.boxes = [];
      await s.follow();
      expect(s.followError, 'The subject could not be followed from here.');
      tracker.error = const EngineException('No video track');
      await s.follow();
      expect(s.followError, 'No video track');
      expect(s.track.keyframes, hasLength(before));
      expect(s.following, isFalse);

      // Stop reaches the tracker only while it is going; clearing the
      // keyframes clears what following gave.
      s.stopFollowing();
      expect(tracker.stops, 0);
      s.clearKeyframes();
      expect(s.followed.isEmpty, isTrue);
      s.dispose();
    });
  });

  testWidgets('following stays within the part the run keeps (spec '
      '§10.152)', (tester) async {
    await tester.runAsync(() async {
      final tracker = FakeTracker();
      final s = SubjectStage(
        path: '/m/Abyss.MP4',
        fps: 50,
        seconds: 10,
        width: 3840,
        height: 2160,
        stillWidth: 1920,
        frameAt: (seconds, w, h) async => RgbImage(w, h, Uint8List(w * h * 3)),
        player: null,
        lookOf: (frame) async => null,
        imageOf: (frame, look) => createTestImage(width: 4, height: 2),
        shapes: const [ShareShape.asShot, ShareShape.squareCropped],
        shape: ShareShape.squareCropped,
        partStart: 3,
        partEnd: 7,
        tracker: tracker,
      );
      await s.seek(4);
      s.setBox(const ui.Rect.fromLTRB(0.3, 0.4, 0.4, 0.6));
      tracker.boxes = [
        for (var t = 4.0; t <= 7 + 1e-9; t += 0.02)
          TrackedBox(t, 0.4, 0.4, 0.1, 0.2, confidence: 0.9),
      ];
      await s.follow(way: FollowWay.both);
      // Back to the part's start, on to its end: not to the video's.
      expect(tracker.ways, [true, false]);
      expect(tracker.ends, [3.0, 7.0]);
      // The line and the frame steps stay within the part too (owner,
      // 2026-12-13; spec §10.160 d).
      await s.seek(1);
      expect(s.position, 3);
      await s.step(-1);
      expect(s.position, 3);
      await s.seek(9.5);
      expect(s.position, 7);
      await s.step(1);
      expect(s.position, 7);
      await s.seek(5);
      expect(s.position, 5);
      s.dispose();
    });
  });

  testWidgets('following back, and both ways, with how far it is '
      '(spec §10.137)', (tester) async {
    await tester.runAsync(() async {
      final tracker = FakeTracker();
      final s = SubjectStage(
        path: '/m/Abyss.MP4',
        fps: 50,
        seconds: 10,
        width: 3840,
        height: 2160,
        stillWidth: 1920,
        frameAt: (seconds, w, h) async => RgbImage(w, h, Uint8List(w * h * 3)),
        player: null,
        lookOf: (frame) async => null,
        imageOf: (frame, look) => createTestImage(width: 4, height: 2),
        shapes: const [ShareShape.asShot, ShareShape.squareCropped],
        shape: ShareShape.squareCropped,
        tracker: tracker,
      );
      await s.seek(4);
      s.setBox(const ui.Rect.fromLTRB(0.3, 0.4, 0.4, 0.6));
      List<TrackedBox> along(double from, double to, double x) => [
        for (var t = from; t <= to + 1e-9; t += 0.02)
          TrackedBox(t, x, 0.4, 0.1, 0.2, confidence: 0.9),
      ];
      // Forward first: 4 to 8.
      tracker.boxes = along(4, 8, 0.5);
      final told = <double?>[];
      s.addListener(() => told.add(s.followProgress));
      await s.follow();
      expect(s.followed.start, 4);
      expect(s.followed.end, closeTo(8, 1e-6));
      // How far it is, then nothing when done.
      expect(told, containsAllInOrder([0.5, 1.0]));
      expect(s.followProgress, isNull);

      // Then back: 1 to 4. What forward set stays, before it is added.
      tracker.backBoxes = along(1, 4, 0.3);
      tracker.backLost = 1;
      await s.follow(way: FollowWay.backward);
      expect(tracker.ways, [false, true]);
      expect(s.followed.start, closeTo(1, 1e-6));
      expect(s.followed.end, closeTo(8, 1e-6));
      final followed = s.track.keyframes.where((k) => !k.byHand).toList();
      expect(followed.first.seconds, closeTo(1, 1e-6));
      expect(followed.last.seconds, closeTo(8, 1e-6));
      // Before the box the window is on the subject followed back, after
      // it on the one followed forward.
      expect(s.windowAt(2)!.center.dx, closeTo(0.35, 0.02));
      expect(s.windowAt(6)!.center.dx, closeTo(0.55, 0.02));
      // Where it was lost going back is doubted.
      expect(s.followed.doubtful.first.$2, 1);
      expect(s.followed.lostAt, 1);

      // Both ways at once: back first, then forward, each half of the way.
      tracker.ways.clear();
      told.clear();
      tracker.backLost = null;
      tracker.backBoxes = along(0.5, 4, 0.3);
      tracker.boxes = along(4, 9, 0.3);
      await s.follow(way: FollowWay.both);
      expect(tracker.ways, [true, false]);
      expect(told, containsAllInOrder([0.25, 0.5, 0.75, 1.0]));
      expect(s.followed.start, closeTo(0.5, 1e-6));
      expect(s.followed.end, closeTo(9, 1e-6));
      expect(s.followed.doubtful, isEmpty);
      // One box at the drawn box's time, not two.
      expect(
        s.followed.boxes.where((b) => (b.seconds - 4).abs() < 1e-6),
        hasLength(1),
      );
      s.dispose();
    });
  });

  testWidgets('followed again: the corrections by hand go, the keyframes '
      'by hand stay (spec §10.155)', (tester) async {
    await tester.runAsync(() async {
      final tracker = FakeTracker();
      final s = SubjectStage(
        path: '/m/Abyss.MP4',
        fps: 50,
        seconds: 10,
        width: 3840,
        height: 2160,
        stillWidth: 1920,
        frameAt: (seconds, w, h) async => RgbImage(w, h, Uint8List(w * h * 3)),
        player: null,
        lookOf: (frame) async => null,
        imageOf: (frame, look) => createTestImage(width: 4, height: 2),
        shapes: const [ShareShape.asShot, ShareShape.squareCropped],
        shape: ShareShape.squareCropped,
        tracker: tracker,
      );
      await s.seek(2);
      s.setBox(const ui.Rect.fromLTRB(0.3, 0.4, 0.4, 0.6));
      // The subject goes right between 2 and 8 seconds, and jumps at 6.
      tracker.boxes = [
        for (var i = 0; i <= 300; i++)
          TrackedBox(
            2 + i / 50,
            0.3 + 0.3 * i / 300 + (i >= 200 ? 0.15 : 0),
            0.4,
            0.1,
            0.2,
            confidence: 0.9,
          ),
      ];
      await s.follow();
      expect(s.followed.doubtful, hasLength(1));
      s.setRight(0, right: true);
      expect(s.right, hasLength(1));

      // Put right by a touch in the guide at 4 seconds and at 1, before
      // the box; a keyframe by hand at 6.
      await s.seek(4);
      s.centreWindowOn(0.8, 0.5, correction: true);
      await s.seek(6);
      s.centreWindowOn(0.2, 0.5, keyframe: true);
      await s.seek(1);
      s.centreWindowOn(0.5, 0.5, correction: true);
      List<double> byHand() => [
        for (final k in s.track.keyframes)
          if (k.byHand) k.seconds,
      ];
      List<double> corrections() => [
        for (final k in s.track.keyframes)
          if (k.correction) k.seconds,
      ];
      expect(byHand(), [1, 4, 6]);
      expect(corrections(), [1, 4]);

      // Another size of the window: what was followed is the same, and
      // so are the corrections of it.
      s.setWindowSize(0.8);
      expect(byHand(), [1, 4, 6]);

      // Followed forward again from the box: the correction after it
      // goes, the one before it and the keyframe by hand stay; nothing of
      // it is looked at yet.
      await s.seek(2);
      await s.follow();
      expect(byHand(), [1, 6]);
      expect(corrections(), [1]);
      expect(s.right, isEmpty);

      // From another box, both ways: no correction is left.
      await s.seek(3);
      s.setBox(const ui.Rect.fromLTRB(0.3, 0.4, 0.4, 0.6));
      await s.follow(way: FollowWay.both);
      expect(byHand(), [6]);
      expect(corrections(), isEmpty);
      expect(s.track.keyframes.where((k) => !k.byHand), isNotEmpty);
      s.dispose();
    });
  });

  test('the doubtful places found right: by their times, none that is no '
      'longer doubted', () {
    final s = SubjectStage(
      path: '/m/Abyss.MP4',
      fps: 50,
      seconds: 10,
      width: 3840,
      height: 2160,
      stillWidth: 1920,
      frameAt: (seconds, w, h) async => null,
      player: null,
      lookOf: (frame) async => null,
      imageOf: (frame, look) => createTestImage(width: 4, height: 2),
      shapes: const [ShareShape.asShot, ShareShape.squareCropped],
      shape: ShareShape.squareCropped,
      followed: const Followed(
        boxes: [
          TrackedBox(1, 0.4, 0.4, 0.1, 0.1),
          TrackedBox(5, 0.4, 0.4, 0.1, 0.1),
        ],
        doubtful: [(1.0, 1.5), (3.0, 3.5)],
      ),
      // One of them, and one of an earlier following.
      right: const [(1.0, 1.5), (8.0, 8.5)],
    );
    var told = 0;
    s.addListener(() => told++);
    expect(s.right, {(1.0, 1.5)});
    expect((s.isRight(0), s.isRight(1), s.isRight(2)), (true, false, false));
    s.setRight(1, right: true);
    expect(s.right, {(1.0, 1.5), (3.0, 3.5)});
    expect(told, 1);
    // Said again, or of a stretch there is not: nothing changes.
    s
      ..setRight(1, right: true)
      ..setRight(5, right: true);
    expect(told, 1);
    s.setRight(0, right: false);
    expect(s.right, {(3.0, 3.5)});
    // The keyframes cleared: nothing followed, nothing found right.
    s.clearKeyframes();
    expect(s.right, isEmpty);
    s.dispose();
  });

  test('what the stage says while it follows', () {
    expect(followingText(null), 'Following the subject…');
    expect(followingText(0), 'Following the subject…');
    expect(followingText(0.426), 'Following the subject… 42 %');
  });

  test('no tracker, or no window: nothing to follow with', () {
    final s = stage()..setBox(const ui.Rect.fromLTRB(0.1, 0.1, 0.5, 0.5));
    expect(s.tracker, isNull);
    expect(s.canFollow, isFalse);
    s.dispose();
  });

  test('the box around the subject', () {
    final s = stage(at: 3);
    var told = 0;
    s.addListener(() => told++);
    expect(s.box, isNull);
    s.setBox(const ui.Rect.fromLTRB(0.2, 0.3, 0.5, 0.7));
    expect(s.box, const ui.Rect.fromLTRB(0.2, 0.3, 0.5, 0.7));
    expect(s.boxAt, 3);
    // Held inside the picture.
    s.setBox(const ui.Rect.fromLTRB(-0.5, 0.5, 1.5, 2));
    expect(s.box, const ui.Rect.fromLTRB(0, 0.5, 1, 1));
    // Too small to hold anything: none.
    s.setBox(const ui.Rect.fromLTRB(0.5, 0.5, 0.505, 0.9));
    expect(s.box, isNull);
    expect(s.boxAt, isNull);
    s
      ..setBox(const ui.Rect.fromLTRB(0.1, 0.1, 0.2, 0.2))
      ..setBox(null);
    expect(s.box, isNull);
    expect(told, 5);
    s.dispose();
  });

  test('an upright video keeps its shape, with even sides', () async {
    final s = SubjectStage(
      path: '/m/Up.MP4',
      fps: 30,
      seconds: 5,
      width: 1080,
      height: 1920,
      stillWidth: 1920,
      frameAt: (seconds, width, height) async {
        grabbed.add((seconds, width, height));
        return null;
      },
      player: null,
      lookOf: (frame) async => null,
      imageOf: (frame, look) => createTestImage(width: 2, height: 2),
    );
    expect(s.playFps, 30);
    await s.seek(1);
    // Not made larger than the video is.
    expect(grabbed.single, (1.0, 1080, 1920));
    // No frame there: nothing shown, and nothing left waiting.
    expect(s.image, isNull);
    expect(s.loading, isFalse);
    s.dispose();
  });
}
