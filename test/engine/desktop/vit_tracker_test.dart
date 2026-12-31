// The tracker of the computers without one of their own
// (lib/engine/desktop/vit_tracker.dart on onnx_runtime.dart, spec
// §10.283) against the Python tracker that was checked against OpenCV's
// (spike/android-follow/vittrack_fixture.py made the fixture): the same
// boxes and scores over frames both sides make from one formula. Needs
// ONNX Runtime's library: the file UWMEDIA_ONNXRUNTIME names, or the one
// in build/onnxruntime/; skipped without it.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart' show EngineOs;
import 'package:uwmedia_app/core/track/vit_track.dart';
import 'package:uwmedia_app/engine/desktop/onnx_runtime.dart';
import 'package:uwmedia_app/engine/desktop/vit_tracker.dart';

const _width = 320;
const _height = 240;
const _patchWidth = 60;
const _patchHeight = 44;

// The frame at step [t], as vittrack_fixture.py's frame(t).
Uint8List _frame(int t) {
  final rgb = Uint8List(_width * _height * 3);
  for (var y = 0; y < _height; y++) {
    for (var x = 0; x < _width; x++) {
      final at = (y * _width + x) * 3;
      rgb[at] = 40 + (x * 3 + y) % 48;
      rgb[at + 1] = 70 + (x + y * 2) % 40;
      rgb[at + 2] = 110 + (x * 2 + y * 3) % 56;
    }
  }
  final px = 60 + 5 * t;
  final py = 50 + 3 * t;
  for (var yy = 0; yy < _patchHeight; yy++) {
    for (var xx = 0; xx < _patchWidth; xx++) {
      final at = ((py + yy) * _width + px + xx) * 3;
      final check = ((xx ~/ 6 + yy ~/ 6) % 2) * 120;
      rgb[at] = 110 + check;
      rgb[at + 1] = 60 + (xx * 5 + yy * 7) % 90;
      rgb[at + 2] = 20 + check ~/ 4;
    }
  }
  return rgb;
}

void main() {
  final os = Platform.isWindows
      ? EngineOs.windows
      : Platform.isMacOS
      ? EngineOs.macos
      : EngineOs.linux;
  final library =
      Platform.environment['UWMEDIA_ONNXRUNTIME'] ??
      p.join('build', 'onnxruntime', onnxRuntimeName(os));
  final has = File(library).existsSync();
  final model = File('android/app/src/main/assets/vittrack.onnx');

  test('the library in the tools folder, by its name on each system', () {
    final tmp = Directory.systemTemp.createTempSync('uwmedia_onnx_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    expect(onnxRuntimeIn(null, EngineOs.windows), isNull);
    expect(onnxRuntimeIn(tmp.path, EngineOs.windows), isNull);
    File(p.join(tmp.path, 'onnxruntime.dll')).writeAsStringSync('x');
    expect(
      onnxRuntimeIn(tmp.path, EngineOs.windows),
      p.join(tmp.path, 'onnxruntime.dll'),
    );
    expect(onnxRuntimeIn(tmp.path, EngineOs.linux), isNull);
    expect(onnxRuntimeName(EngineOs.linux), 'libonnxruntime.so');
    // A file that is no library says so, and does not bring the app down.
    expect(
      () => OnnxRuntime.open(p.join(tmp.path, 'onnxruntime.dll')),
      throwsA(isA<OnnxException>()),
    );
  });

  test('the same boxes and scores as the Python tracker', () {
    final fixture = jsonDecode(
      File('test/fixtures/track/vittrack_run.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(fixture['width'], _width);
    expect(fixture['height'], _height);
    final start = (fixture['start'] as List).cast<int>();
    final runtime = OnnxRuntime.open(library);
    expect(runtime.version, matches(RegExp(r'^\d+\.\d+')));
    final tracker = VitTracker(runtime, model.readAsBytesSync(), threads: 1);
    addTearDown(tracker.close);
    tracker.init(_frame(0), _width, _height, (
      x: start[0],
      y: start[1],
      width: start[2],
      height: start[3],
    ));
    final steps = (fixture['steps'] as List).cast<Map<String, dynamic>>();
    expect(steps, hasLength(11));
    for (var t = 1; t <= steps.length; t++) {
      final step = steps[t - 1];
      final found = tracker.update(_frame(t), _width, _height);
      expect(found, step['box'] != null, reason: 'frame $t');
      expect(
        tracker.score,
        closeTo((step['score'] as num).toDouble(), 0.01),
        reason: 'score of frame $t',
      );
      // A pixel's difference at most: the two sides round their
      // floats apart.
      final box = (step['box'] as List).cast<int>();
      final VitBox now = tracker.box;
      expect((now.x - box[0]).abs(), lessThanOrEqualTo(1), reason: '$t x');
      expect((now.y - box[1]).abs(), lessThanOrEqualTo(1), reason: '$t y');
      expect(
        (now.width - box[2]).abs(),
        lessThanOrEqualTo(1),
        reason: '$t width',
      );
      expect(
        (now.height - box[3]).abs(),
        lessThanOrEqualTo(1),
        reason: '$t height',
      );
    }
    // Closed twice does nothing; used after it says so.
    tracker
      ..close()
      ..close();
    expect(() => tracker.update(_frame(1), _width, _height), throwsStateError);
  }, skip: has ? false : 'no ONNX Runtime library at $library');

  test('a model that is none is refused with what the library says', () {
    final runtime = OnnxRuntime.open(library);
    expect(
      () => runtime.session(Uint8List.fromList(List.filled(64, 7))),
      throwsA(isA<OnnxException>()),
    );
  }, skip: has ? false : 'no ONNX Runtime library at $library');
}
