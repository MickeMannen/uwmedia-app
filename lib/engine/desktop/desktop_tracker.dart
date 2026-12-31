/// Following a subject through a video on the computers with no tracker
/// of their own (Windows, Linux; spec §10.283): ffmpeg reads the frames,
/// VitTrack on ONNX Runtime follows the box through them, in a worker of
/// its own so the window stays alive. The loop is Android's
/// (`MediaEngine.kt`, spec §10.267): every frame at 960 on its longer
/// side; under a score of 0.2 the box is kept, and a whole second of
/// that is "lost"; backward reads the video forward a piece at a time.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/color/color_engine.dart' show RgbImage;
import 'package:uwmedia_app/core/crop/subject_follow.dart';
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart' show EngineOs;
import 'package:uwmedia_app/core/track/vit_track.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart'
    show EngineException;
import 'package:uwmedia_app/engine/desktop/onnx_runtime.dart';
import 'package:uwmedia_app/engine/desktop/vit_tracker.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart' show SubjectTracker;

/// ONNX Runtime's library and the tracker's model in the folder of the
/// tools the app ships with; `null` when one of them is not there (a
/// build without them: the window is then moved by hand).
({String library, String model})? desktopTrackerFiles(
  String? bundledBinDir,
  EngineOs os,
) {
  final library = onnxRuntimeIn(bundledBinDir, os);
  if (library == null) {
    return null;
  }
  final model = p.join(bundledBinDir!, vitTrackModelName);
  return File(model).existsSync() ? (library: library, model: model) : null;
}

/// What follows a box from one frame to the next. Frames are RGB,
/// upright, three bytes a pixel.
abstract interface class BoxFollower {
  /// Starts on the subject in [box] of the frame [rgb].
  Future<void> init(Uint8List rgb, int width, int height, VitBox box);

  /// The box in the next frame and its score; `found` is false when the
  /// follower did not find the subject and kept the box.
  Future<({VitBox box, double score, bool found})> update(
    Uint8List rgb,
    int width,
    int height,
  );

  Future<void> close();
}

/// What the tracker needs to know of a video: its picture upright, its
/// frames a second and its length in seconds.
typedef TrackedVideo = ({int width, int height, double fps, double duration});

/// The longer side of the frames the tracker looks at (Android's).
const trackSide = 960;

/// The most frames a piece of a backward follow holds (some 90 MB at 960
/// by 540).
const trackPieceFrames = 60;

/// How long the box may be kept without the subject found before it is
/// lost, in seconds.
const trackLostAfter = 1.0;

/// The size the tracker reads a [width] by [height] video at: [trackSide]
/// on its longer side at most, both sides even.
(int, int) trackSize(int width, int height) {
  final scale = math.min(1.0, trackSide / math.max(width, height));
  int even(double v) => math.max(2, (v / 2).round() * 2);
  return (even(width * scale), even(height * scale));
}

class DesktopSubjectTracker implements SubjectTracker {
  DesktopSubjectTracker({
    required this.probe,
    required this.frames,
    required this.follower,
  });

  /// The video at a path; throws when it cannot be read.
  final Future<TrackedVideo> Function(String path) probe;

  /// The frames of a video from [seconds] on, [fps] a second, at [width]
  /// by [height], each with its time; ended when the listener leaves.
  final Stream<(double, RgbImage)> Function(
    String path,
    double seconds,
    double fps,
    int width,
    int height,
  )
  frames;

  /// A follower for one follow; closed at its end.
  final Future<BoxFollower> Function() follower;

  bool _stop = false;

  @override
  Future<void> stopTracking() async => _stop = true;

  @override
  Future<({List<TrackedBox> boxes, double? lost, bool stopped})> track(
    String path, {
    required double start,
    required ({double x, double y, double width, double height}) box,
    double? end,
    bool backward = false,
    void Function(double fraction)? onProgress,
  }) async {
    _stop = false;
    final TrackedVideo video;
    try {
      video = await probe(path);
    } on Object {
      throw EngineException('The video cannot be read');
    }
    if (video.width <= 0 || video.height <= 0) {
      throw EngineException('The video cannot be read');
    }
    final (width, height) = trackSize(video.width, video.height);
    final fps = video.fps > 0 ? video.fps : 30.0;
    final first = (
      x: (box.x * width).round(),
      y: (box.y * height).round(),
      width: math.max(1, (box.width * width).round()),
      height: math.max(1, (box.height * height).round()),
    );
    final BoxFollower following;
    try {
      following = await follower();
    } on Object catch (e) {
      throw EngineException('The subject cannot be followed: $e');
    }
    try {
      final run = _Run(
        following,
        width,
        height,
        first,
        onProgress,
        () => _stop,
      );
      return backward
          ? await _backward(run, path, fps, start, end ?? 0)
          : await _forward(run, path, fps, start, end, video.duration);
    } on EngineException {
      rethrow;
    } on Object catch (e) {
      throw EngineException('The subject could not be followed: $e');
    } finally {
      await following.close();
    }
  }

  Future<({List<TrackedBox> boxes, double? lost, bool stopped})> _forward(
    _Run run,
    String path,
    double fps,
    double from,
    double? to,
    double duration,
  ) async {
    final until = math.min(to ?? duration, duration);
    await for (final (seconds, frame) in frames(
      path,
      from,
      fps,
      run.width,
      run.height,
    )) {
      if (run.stopAsked()) {
        run.stopped = true;
        break;
      }
      if (to != null && seconds > to) {
        break;
      }
      if (!await run.step(seconds, frame.rgb, forward: true)) {
        break;
      }
      if (until > from) {
        run.progress((seconds - from) / (until - from));
      }
    }
    return run.result(reversed: false);
  }

  // Back from [from] to [to] (spec §10.137): the video read forward a
  // piece at a time, each piece's frames followed from its last to its
  // first, the pieces from the latest to the earliest.
  Future<({List<TrackedBox> boxes, double? lost, bool stopped})> _backward(
    _Run run,
    String path,
    double fps,
    double from,
    double to,
  ) async {
    final piece = trackPieceFrames / math.max(1.0, fps);
    final earliest = math.max(0.0, math.min(to, from));
    // The earliest time a box was found for: the next piece ends before
    // it.
    var before = from + 0.0005;
    var pieceEnd = from;
    outer:
    while (pieceEnd > earliest || !run.begun) {
      final pieceStart = math.max(earliest, pieceEnd - piece);
      final read = <(double, Uint8List)>[];
      await for (final (seconds, frame) in frames(
        path,
        pieceStart,
        fps,
        run.width,
        run.height,
      )) {
        if (run.stopAsked()) {
          run.stopped = true;
          break outer;
        }
        if (seconds >= before || read.length >= 2 * trackPieceFrames) {
          break;
        }
        if (seconds >= earliest - 0.0005) {
          read.add((seconds, frame.rgb));
        }
      }
      for (final (seconds, rgb) in read.reversed) {
        if (run.stopAsked()) {
          run.stopped = true;
          break outer;
        }
        if (!await run.step(seconds, rgb, forward: false)) {
          break outer;
        }
        before = seconds;
        if (from > earliest) {
          run.progress((from - seconds) / (from - earliest));
        }
      }
      if (read.isEmpty && pieceStart <= earliest) {
        break;
      }
      if (!run.begun) {
        // Nothing at or before the start.
        break;
      }
      pieceEnd = pieceStart;
    }
    return run.result(reversed: true);
  }
}

// One follow: the boxes so far, and when the subject was last not found.
class _Run {
  _Run(
    this.follower,
    this.width,
    this.height,
    this.first,
    this.onProgress,
    this.stopAsked,
  );

  final BoxFollower follower;
  final int width;
  final int height;
  final VitBox first;
  final void Function(double fraction)? onProgress;
  final bool Function() stopAsked;

  final boxes = <TrackedBox>[];
  double? lost;
  bool stopped = false;
  bool begun = false;
  double? _low;

  void progress(double fraction) => onProgress?.call(fraction.clamp(0.0, 1.0));

  // The frame at [seconds] followed; false when the subject is lost
  // there (the frame is then not among the boxes).
  Future<bool> step(
    double seconds,
    Uint8List rgb, {
    required bool forward,
  }) async {
    var box = first;
    var score = 1.0;
    if (!begun) {
      await follower.init(rgb, width, height, first);
      begun = true;
    } else {
      final now = await follower.update(rgb, width, height);
      box = now.box;
      score = now.score;
      if (now.found) {
        _low = null;
      } else {
        final low = _low ??= seconds;
        if ((forward ? seconds - low : low - seconds) >= trackLostAfter) {
          lost = low;
          return false;
        }
      }
    }
    boxes.add(
      TrackedBox(
        seconds,
        box.x / width,
        box.y / height,
        box.width / width,
        box.height / height,
        confidence: score.clamp(0.0, 1.0),
      ),
    );
    return true;
  }

  ({List<TrackedBox> boxes, double? lost, bool stopped}) result({
    required bool reversed,
  }) => (
    boxes: reversed ? boxes.reversed.toList() : boxes,
    lost: lost,
    stopped: stopped,
  );
}

/// [VitTracker] in an isolate of its own: the network's run does not
/// hold the window up. [library] is ONNX Runtime's file, [model] the
/// network's bytes.
class IsolateBoxFollower implements BoxFollower {
  IsolateBoxFollower._(this._isolate, this._to, this._from, this._replies);

  static Future<IsolateBoxFollower> start(
    String library,
    Uint8List model, {
    int threads = 2,
  }) async {
    final from = ReceivePort();
    final replies = StreamIterator<Object?>(from);
    final isolate = await Isolate.spawn(_work, (
      from.sendPort,
      library,
      TransferableTypedData.fromList([model]),
      threads,
    ));
    Object? first;
    if (await replies.moveNext()) {
      first = replies.current;
    }
    if (first is! SendPort) {
      from.close();
      isolate.kill();
      throw OnnxException(
        first is String ? first : 'the tracker did not start',
      );
    }
    return IsolateBoxFollower._(isolate, first, from, replies);
  }

  final Isolate _isolate;
  final SendPort _to;
  final ReceivePort _from;
  final StreamIterator<Object?> _replies;
  bool _closed = false;

  Future<Object?> _ask(Object? message) async {
    if (_closed) {
      throw StateError('the follower is closed');
    }
    _to.send(message);
    if (!await _replies.moveNext()) {
      throw OnnxException('the tracker ended');
    }
    final reply = _replies.current;
    if (reply is String) {
      throw OnnxException(reply);
    }
    return reply;
  }

  @override
  Future<void> init(Uint8List rgb, int width, int height, VitBox box) =>
      _ask((rgb, width, height, [box.x, box.y, box.width, box.height]));

  @override
  Future<({VitBox box, double score, bool found})> update(
    Uint8List rgb,
    int width,
    int height,
  ) async {
    final reply = (await _ask((rgb, width, height, null)))! as List<Object?>;
    return (
      box: (
        x: reply[0]! as int,
        y: reply[1]! as int,
        width: reply[2]! as int,
        height: reply[3]! as int,
      ),
      score: reply[4]! as double,
      found: reply[5]! as bool,
    );
  }

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    _to.send(null);
    _from.close();
    await _replies.cancel();
    _isolate.kill();
  }

  // The worker: a frame in, the box out; a text is an error's. `null`
  // ends it.
  static Future<void> _work(
    (SendPort, String, TransferableTypedData, int) start,
  ) async {
    final (to, library, model, threads) = start;
    final VitTracker tracker;
    try {
      tracker = VitTracker(
        OnnxRuntime.open(library),
        model.materialize().asUint8List(),
        threads: threads,
      );
    } on Object catch (e) {
      to.send('$e');
      return;
    }
    final port = ReceivePort();
    to.send(port.sendPort);
    await for (final message in port) {
      if (message == null) {
        break;
      }
      try {
        final (rgb, width, height, box) =
            message as (Uint8List, int, int, List<int>?);
        if (box != null) {
          tracker.init(rgb, width, height, (
            x: box[0],
            y: box[1],
            width: box[2],
            height: box[3],
          ));
          to.send(true);
        } else {
          final found = tracker.update(rgb, width, height);
          final now = tracker.box;
          to.send([now.x, now.y, now.width, now.height, tracker.score, found]);
        }
      } on Object catch (e) {
        to.send('$e');
      }
    }
    tracker.close();
    port.close();
  }
}
