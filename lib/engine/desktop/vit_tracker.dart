/// OpenCV's VitTrack tracker on ONNX Runtime, for the computers with no
/// tracker of their own (Windows, Linux; spec §10.283): the model Android
/// follows with (§10.267), the steps of `lib/core/track/vit_track.dart`
/// around it. Frames are RGB, upright, three bytes a pixel; boxes are
/// whole pixels of the frame.
library;

import 'dart:typed_data';

import 'package:uwmedia_app/core/track/vit_track.dart';
import 'package:uwmedia_app/engine/desktop/onnx_runtime.dart';

/// The model's file name, beside the library.
const vitTrackModelName = 'vittrack.onnx';

class VitTracker {
  /// A tracker on the network in [model], run by [runtime].
  VitTracker(OnnxRuntime runtime, Uint8List model, {int threads = 2})
    : _session = runtime.session(model, threads: threads);

  final OnnxSession _session;
  Float32List? _template;

  /// The box followed.
  VitBox box = (x: 0, y: 0, width: 0, height: 0);

  /// The last frame's score (OpenCV's getTrackingScore).
  double score = 1;

  /// Starts on the subject in [start] of the frame [rgb].
  void init(Uint8List rgb, int width, int height, VitBox start) {
    final cut = vitCrop(rgb, width, height, start, 2);
    _template = vitBlob(cut.rgb, cut.size, vitTemplateSide);
    box = start;
    score = 1;
  }

  /// Follows the box into the next frame; false when the score is under
  /// [vitLost] (the box is then kept where it was, as OpenCV keeps it).
  bool update(Uint8List rgb, int width, int height) {
    final template = _template;
    if (template == null) {
      throw StateError('init first');
    }
    final cut = vitCrop(rgb, width, height, box, 4);
    final out = _session.run(
      {
        'template': (
          values: template,
          shape: const [1, 3, vitTemplateSide, vitTemplateSide],
        ),
        'search': (
          values: vitBlob(cut.rgb, cut.size, vitSearchSide),
          shape: const [1, 3, vitSearchSide, vitSearchSide],
        ),
      },
      const ['output1', 'output2', 'output3'],
    );
    final read = vitRead(
      conf: out[0],
      sizes: out[1],
      offsets: out[2],
      last: box,
      size: cut.size,
      width: width,
      height: height,
    );
    score = read.score;
    final found = read.box;
    if (found == null) {
      return false;
    }
    box = found;
    return true;
  }

  void close() => _session.close();
}
