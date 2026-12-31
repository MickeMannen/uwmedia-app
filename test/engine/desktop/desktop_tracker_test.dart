// Following a subject on the computers without a tracker of their own
// (lib/engine/desktop/desktop_tracker.dart, spec §10.283): the loop over
// the frames with a follower of the test's own (forward, backward in
// pieces, lost after a second, Stop, the progress), and the real
// follower in its isolate where ONNX Runtime's library is at hand
// (UWMEDIA_ONNXRUNTIME, or build/onnxruntime/).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart' show EngineOs;
import 'package:uwmedia_app/core/track/vit_track.dart';
import 'package:uwmedia_app/engine/desktop/desktop_tracker.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart'
    show EngineException;
import 'package:uwmedia_app/engine/desktop/onnx_runtime.dart';

// A follower that reads the box from the frame's first bytes: x in the
// first, and whether the subject is found in the second.
class _Fake implements BoxFollower {
  final seen = <int>[];
  bool closed = false;

  @override
  Future<void> init(Uint8List rgb, int width, int height, VitBox box) async =>
      seen.add(rgb[0]);

  @override
  Future<({VitBox box, double score, bool found})> update(
    Uint8List rgb,
    int width,
    int height,
  ) async {
    seen.add(rgb[0]);
    final found = rgb[1] == 0;
    return (
      box: (x: rgb[0], y: 10, width: 96, height: 54),
      score: found ? 0.8 : 0.1,
      found: found,
    );
  }

  @override
  Future<void> close() async => closed = true;
}

void main() {
  const fps = 10.0;
  const video = (width: 1920, height: 1080, fps: fps, duration: 6.0);
  // Frame n of the video (at n / fps seconds): its number in the first
  // byte; [hidden] frames say the subject is not found.
  RgbImage frame(int n, int w, int h, Set<int> hidden) {
    final rgb = Uint8List(w * h * 3);
    rgb[0] = n;
    rgb[1] = hidden.contains(n) ? 1 : 0;
    return RgbImage(w, h, rgb);
  }

  final opened = <double>[];
  DesktopSubjectTracker tracker(
    _Fake fake, {
    Set<int> hidden = const {},
    void Function(int n)? onFrame,
  }) => DesktopSubjectTracker(
    probe: (path) async =>
        path == 'gone.mp4' ? throw const FileSystemException('gone') : video,
    frames: (path, seconds, f, w, h) async* {
      opened.add(seconds);
      expect((w, h), (960, 540));
      for (var n = (seconds * fps).round(); n < 60; n++) {
        onFrame?.call(n);
        yield (n / fps, frame(n, w, h, hidden));
      }
    },
    follower: () async => fake,
  );
  setUp(opened.clear);
  const box = (x: 0.25, y: 0.5, width: 0.1, height: 0.1);

  test('the tracker\'s files in the tools folder: both, or none', () {
    final tmp = Directory.systemTemp.createTempSync('uwmedia_track_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    expect(desktopTrackerFiles(null, EngineOs.windows), isNull);
    expect(desktopTrackerFiles(tmp.path, EngineOs.windows), isNull);
    File(p.join(tmp.path, 'onnxruntime.dll')).writeAsStringSync('x');
    expect(desktopTrackerFiles(tmp.path, EngineOs.windows), isNull);
    File(p.join(tmp.path, 'vittrack.onnx')).writeAsStringSync('x');
    expect(desktopTrackerFiles(tmp.path, EngineOs.windows), (
      library: p.join(tmp.path, 'onnxruntime.dll'),
      model: p.join(tmp.path, 'vittrack.onnx'),
    ));
    expect(desktopTrackerFiles(tmp.path, EngineOs.linux), isNull);
  });

  test('the size the frames are read at: 960 on the longer side, even', () {
    expect(trackSize(1920, 1080), (960, 540));
    expect(trackSize(1080, 1920), (540, 960));
    expect(trackSize(3840, 2160), (960, 540));
    expect(trackSize(640, 360), (640, 360));
    expect(trackSize(1000, 563), (960, 540));
  });

  test('forward: a box a frame from the start to the end asked, in '
      'fractions of the picture, with the progress', () async {
    final fake = _Fake();
    final progress = <double>[];
    final got = await tracker(fake)
        .track('a.mp4', start: 1, end: 2, box: box, onProgress: progress.add);
    expect(got.lost, isNull);
    expect(got.stopped, isFalse);
    expect(
      [for (final b in got.boxes) b.seconds],
      [for (var n = 10; n <= 20; n++) n / fps],
    );
    // The first is the box drawn, in whole pixels of the frame read.
    expect(got.boxes.first.x, 240 / 960);
    expect(got.boxes.first.y, 270 / 540);
    expect(got.boxes.first.width, 96 / 960);
    expect(got.boxes.first.confidence, 1);
    expect(got.boxes[3].x, 13 / 960);
    expect(got.boxes[3].confidence, 0.8);
    expect(progress.last, 1);
    expect(progress, orderedEquals([...progress]..sort()));
    expect(fake.closed, isTrue);
    expect(opened, [1.0]);
  });

  test('forward: a second without the subject is lost, at its start; a '
      'shorter while is not', () async {
    // Frames 15 to 19 hidden (half a second), then 30 on.
    final hidden = {
      for (var n = 15; n < 20; n++) n,
      for (var n = 30; n < 60; n++) n,
    };
    final got = await tracker(
      _Fake(),
      hidden: hidden,
    ).track('a.mp4', start: 1, box: box);
    expect(got.lost, 3.0);
    // The boxes kept during the doubt are among them, with a low score;
    // the frame that made it a second is not.
    expect(got.boxes.last.seconds, 3.9);
    expect(got.boxes.last.confidence, 0.1);
    expect(got.boxes[5].confidence, 0.1);
    expect(got.boxes[10].confidence, 0.8);
  });

  test('backward: the frames read forward in pieces and followed from '
      'the last to the first, the boxes in order of time', () async {
    final fake = _Fake();
    final progress = <double>[];
    final got = await tracker(fake).track(
      'a.mp4',
      start: 5,
      end: 0.5,
      backward: true,
      box: box,
      onProgress: progress.add,
    );
    expect(got.lost, isNull);
    expect(
      [for (final b in got.boxes) b.seconds],
      [for (var n = 5; n <= 50; n++) n / fps],
    );
    // Followed from frame 50 down to 5, no frame twice.
    expect(fake.seen, [for (var n = 50; n >= 5; n--) n]);
    // Pieces of 60 frames: one read from the end asked.
    expect(opened, [0.5]);
    expect(progress.last, 1);
  });

  test('backward over more than a piece, and lost on the way', () async {
    const quick = (width: 1920, height: 1080, fps: 100.0, duration: 6.0);
    final starts = <double>[];
    final fake = _Fake();
    final tracker = DesktopSubjectTracker(
      probe: (path) async => quick,
      frames: (path, seconds, f, w, h) async* {
        starts.add(seconds);
        for (var n = (seconds * 100).round(); n < 600; n++) {
          final rgb = Uint8List(w * h * 3);
          rgb[0] = n % 200;
          // Not found before 1.5 s.
          rgb[1] = n < 150 ? 1 : 0;
          yield (n / 100, RgbImage(w, h, rgb));
        }
      },
      follower: () async => fake,
    );
    final got = await tracker.track(
      'a.mp4',
      start: 3,
      end: 0,
      backward: true,
      box: box,
    );
    // Pieces of 0.6 s from 3 s down.
    expect(starts.take(3), [2.4, closeTo(1.8, 1e-9), closeTo(1.2, 1e-9)]);
    expect(got.lost, closeTo(1.49, 1e-9));
    expect(got.boxes.first.seconds, closeTo(0.5, 1e-9));
    expect(got.boxes.last.seconds, 3.0);
    for (var i = 1; i < got.boxes.length; i++) {
      expect(
        got.boxes[i].seconds,
        closeTo(got.boxes[i - 1].seconds + 0.01, 1e-9),
      );
    }
  });

  test('Stop gives what it has', () async {
    final fake = _Fake();
    late DesktopSubjectTracker made;
    made = tracker(
      fake,
      onFrame: (n) {
        if (n == 14) {
          made.stopTracking();
        }
      },
    );
    final got = await made.track('a.mp4', start: 1, box: box);
    expect(got.stopped, isTrue);
    expect(got.boxes.length, 4);
    expect(fake.closed, isTrue);
    // The next follow is not stopped by the last one's Stop.
    final again = await tracker(_Fake())
        .track('a.mp4', start: 1, end: 1.2, box: box);
    expect(again.stopped, isFalse);
    expect(again.boxes, hasLength(3));
  });

  test('a video that cannot be read, a follower that cannot start', () async {
    await expectLater(
      tracker(_Fake()).track('gone.mp4', start: 0, box: box),
      throwsA(isA<EngineException>()),
    );
    final none = DesktopSubjectTracker(
      probe: (path) async => video,
      frames: (path, seconds, f, w, h) => const Stream.empty(),
      follower: () async => throw OnnxException('no library'),
    );
    await expectLater(
      none.track('a.mp4', start: 0, box: box),
      throwsA(
        isA<EngineException>().having(
          (e) => e.message,
          'message',
          contains('no library'),
        ),
      ),
    );
  });

  final os = Platform.isWindows
      ? EngineOs.windows
      : Platform.isMacOS
      ? EngineOs.macos
      : EngineOs.linux;
  final library =
      Platform.environment['UWMEDIA_ONNXRUNTIME'] ??
      p.join('build', 'onnxruntime', onnxRuntimeName(os));
  final has = File(library).existsSync();

  test('the real follower in its isolate follows a patch that moves', () async {
    final model = File('android/app/src/main/assets/vittrack.onnx')
        .readAsBytesSync();
    // A checked patch moving 5 px right and 3 px down a frame over soft
    // bands (the frames of vit_tracker_test.dart, at the size read).
    RgbImage moving(int t, int w, int h) {
      final rgb = Uint8List(w * h * 3);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final at = (y * w + x) * 3;
          rgb[at] = 40 + (x * 3 + y) % 48;
          rgb[at + 1] = 70 + (x + y * 2) % 40;
          rgb[at + 2] = 110 + (x * 2 + y * 3) % 56;
        }
      }
      for (var yy = 0; yy < 44; yy++) {
        for (var xx = 0; xx < 60; xx++) {
          final at = ((50 + 3 * t + yy) * w + 60 + 5 * t + xx) * 3;
          final check = ((xx ~/ 6 + yy ~/ 6) % 2) * 120;
          rgb[at] = 110 + check;
          rgb[at + 1] = 60 + (xx * 5 + yy * 7) % 90;
          rgb[at + 2] = 20 + check ~/ 4;
        }
      }
      return RgbImage(w, h, rgb);
    }

    final real = DesktopSubjectTracker(
      probe: (path) async =>
          (width: 320, height: 240, fps: 10.0, duration: 1.2),
      frames: (path, seconds, f, w, h) async* {
        for (var t = (seconds * 10).round(); t < 12; t++) {
          yield (t / 10, moving(t, w, h));
        }
      },
      follower: () => IsolateBoxFollower.start(library, model),
    );
    const start = (x: 60 / 320, y: 50 / 240, width: 60 / 320, height: 44 / 240);
    final forward = await real.track('a.mp4', start: 0, box: start);
    expect(forward.lost, isNull);
    expect(forward.boxes, hasLength(12));
    // At the last frame the patch is at (115, 83).
    expect(forward.boxes.last.x * 320, closeTo(115, 4));
    expect(forward.boxes.last.y * 240, closeTo(83, 4));
    expect(forward.boxes.last.confidence, greaterThan(0.5));
    // And back from there to the start.
    final last = forward.boxes.last;
    final back = await real.track(
      'a.mp4',
      start: 1.1,
      end: 0,
      backward: true,
      box: (x: last.x, y: last.y, width: last.width, height: last.height),
    );
    expect(back.boxes, hasLength(12));
    expect(back.boxes.first.seconds, 0);
    expect(back.boxes.first.x * 320, closeTo(60, 4));
    expect(back.boxes.first.y * 240, closeTo(50, 4));
  }, skip: has ? false : 'no ONNX Runtime library at $library');

  test('a follower on a file that is no library says so', () async {
    final tmp = Directory.systemTemp.createTempSync('uwmedia_follow_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final none = File(p.join(tmp.path, 'none.bin'))..writeAsStringSync('x');
    await expectLater(
      IsolateBoxFollower.start(none.path, Uint8List(4)),
      throwsA(isA<OnnxException>()),
    );
  });
}
