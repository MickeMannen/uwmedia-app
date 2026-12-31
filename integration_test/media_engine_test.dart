// The phone's media engine in the runner (MediaEngine.kt, the iOS
// runner's MediaEngine) on a simulator or a phone, without the pages: each
// call on a clip ffmpeg made on the Mac (a simulator reads the Mac's
// files), and the pictures of the result looked at. Run:
//   flutter test integration_test/media_engine_test.dart -d <device> \
//     [--dart-define=CLIP=/path/clip.mp4] [--dart-define=OUT=/folder]
// The clip: 1920x1080, 4 s or longer, with sound. A simulator is given the
// Mac's path; on a phone, without CLIP, the test asks for one with the
// file picker: the platform check's perf_clip.mp4, already on the phone,
// will do.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uwmedia_app/app/hud_kit.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';
import 'package:uwmedia_app/core/engine/compare.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';
import 'package:uwmedia_app/engine/compare_pictures.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart'
    show EngineException;
import 'package:uwmedia_app/engine/media_file_dates.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart';
import 'package:uwmedia_app/engine/mobile_video_run.dart';
import 'package:uwmedia_app/engine/photo_run.dart';
import 'package:uwmedia_app/engine/raw_photo.dart';

import 'platform_check/screens.dart';

const _clipArg = String.fromEnvironment('CLIP');

/// The clip: CLIP, or the one picked on the phone (once, by the first test
/// that needs it).
String? _picked;

Future<String> _clipPath(WidgetTester tester) async {
  if (_clipArg.isNotEmpty) {
    return _clipArg;
  }
  if (_picked == null) {
    final picked = Completer<String?>();
    _picked = await waitOnScreen<String?>(
      tester,
      PickClipScreen(picked, fileName: 'a 1080p clip'),
      picked,
      timeout: const Duration(minutes: 5),
      onTimeout: () => null,
    );
  }
  return _picked ?? (throw StateError('no clip: pass CLIP or pick one'));
}

const _out = String.fromEnvironment('OUT');

// On an Android emulator (tool/emu_engine_test.sh): its software HEVC
// encoder writes no 1080p (Media3 falls back to 480x270, 0.2 fixing
// FIX20), so the 1080p encodes of "every kind of encode" are H.264 there.
const _emulator = bool.fromEnvironment('EMULATOR');

// More clips for the fit, each optional: any sizes (a 4K one, one taken
// upright with a rotation, one with sound an MP4 cannot hold).
const _more = String.fromEnvironment('MORE');

/// A LUT of [size]³ that makes every colour ([r], [g], [b]).
Uint8List _flatLut(int size, int r, int g, int b) {
  final lut = Uint8List(size * size * size * 3);
  for (var i = 0; i < lut.length; i += 3) {
    lut[i] = r;
    lut[i + 1] = g;
    lut[i + 2] = b;
  }
  return lut;
}

/// A LUT that makes white where red is over half and black elsewhere:
/// a red pixel goes black if the engine reads the table in another order.
/// Grey reads the same whatever YUV matrix a frame is read with (the
/// frame grab reads with BT.601 as Python does, the engine works in the
/// clip's own), where a swap of colours would not.
Uint8List _redStepLut(int size) {
  final lut = Uint8List(size * size * size * 3);
  var o = 0;
  for (var b = 0; b < size; b++) {
    for (var g = 0; g < size; g++) {
      for (var r = 0; r < size; r++) {
        final v = 2 * r >= size ? 255 : 0;
        lut[o++] = v;
        lut[o++] = v;
        lut[o++] = v;
      }
    }
  }
  return lut;
}

/// A pixel of [image], away from its edges, whose 5x5 square all passes
/// [test]; `null` when there is none.
(int, int)? _findPixel(
  RgbImage image,
  bool Function(int r, int g, int b) test,
) {
  bool steady(int x, int y) {
    for (var dy = -2; dy <= 2; dy++) {
      for (var dx = -2; dx <= 2; dx++) {
        final (r, g, b) = _pixel(image, x + dx, y + dy);
        if (!test(r, g, b)) {
          return false;
        }
      }
    }
    return true;
  }

  for (var y = 8; y < image.height - 8; y += 4) {
    for (var x = 8; x < image.width - 8; x += 4) {
      if (steady(x, y)) {
        return (x, y);
      }
    }
  }
  return null;
}

Future<Uint8List> _whitePng(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final image = await recorder.endRecording().toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

(int, int, int) _pixel(RgbImage image, int x, int y) {
  final i = (y * image.width + x) * 3;
  return (image.rgb[i], image.rgb[i + 1], image.rgb[i + 2]);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const engine = PlatformMediaEngine();

  testWidgets('a conversion keeps the whole picture, fitted and padded', (
    tester,
  ) async {
    final tmp = _out.isNotEmpty ? _out : (await getTemporaryDirectory()).path;
    Directory(tmp).createSync(recursive: true);
    for (final source in _more.split(',').where((path) => path.isNotEmpty)) {
      final clip = await engine.probe(source);
      final name = source.split('/').last.split('.').first;
      final output = '$tmp/fit_$name.mp4';
      const box = (1280, 720);
      await MobileVideoRun(
        engine: engine,
        tempDir: (prefix) => Directory(tmp).createTempSync(prefix),
      ).convert(input: source, output: output, size: box, bitrate: 6000000);
      final made = await engine.probe(output);
      debugPrint('fit $name ${clip.width}x${clip.height}');
      expect((made.width, made.height), box);
      // The source as it should lie in the box, and the output.
      final scale = [
        box.$1 / clip.width,
        box.$2 / clip.height,
      ].reduce((a, b) => a < b ? a : b);
      final w = (clip.width * scale).round();
      final h = (clip.height * scale).round();
      final x0 = (box.$1 - w) ~/ 2;
      final y0 = (box.$2 - h) ~/ 2;
      final want = (await engine.frameAt(
        source,
        0.5,
        maxWidth: w,
        maxHeight: h,
        exact: true,
      ))!;
      final got = (await engine.frameAt(
        output,
        0.5,
        maxWidth: box.$1,
        maxHeight: box.$2,
        exact: true,
      ))!;
      expect((got.width, got.height), box);
      // A point may lie on the pattern's fine lines, which the two
      // scalings draw differently: all but one must agree.
      var agree = 0;
      const points = [
        (0.1, 0.1),
        (0.9, 0.1),
        (0.1, 0.9),
        (0.9, 0.9),
        (0.5, 0.5),
        (0.3, 0.7),
      ];
      for (final (fx, fy) in points) {
        final x = (fx * (want.width - 1)).round();
        final y = (fy * (want.height - 1)).round();
        final a = _pixel(want, x, y);
        final b = _pixel(got, x0 + x, y0 + y);
        debugPrint('  at $fx,$fy: source $a output $b');
        if ([
          a.$1 - b.$1,
          a.$2 - b.$2,
          a.$3 - b.$3,
        ].every((d) => d.abs() < 16)) {
          agree++;
        }
      }
      debugPrint('fit $name: $agree of ${points.length} agree, at $x0,$y0');
      expect(agree, greaterThanOrEqualTo(points.length - 1), reason: name);
      if (x0 > 8) {
        expect(_pixel(got, 2, box.$2 ~/ 2).$1, lessThan(24), reason: 'padding');
      }
    }
  });

  testWidgets('two parts of a video joined by the engine: a cut, and a fade '
      'where it fades (spec §10.167)', (tester) async {
    final clipFile = await _clipPath(tester);
    final tmp = (await getTemporaryDirectory()).path;
    final clip = await engine.probe(clipFile);
    // Two seconds made green all over and three made blue.
    final parts = <String>[];
    for (final (i, (start, end, r, g, b)) in [
      (1.0, 3.0, 0, 255, 0),
      (5.0, 8.0, 0, 0, 255),
    ].indexed) {
      final output = '$tmp/join_part_$i.mp4';
      await engine.encode(
        EncodeJob(
          input: clipFile,
          output: output,
          frameWidth: clip.width,
          frameHeight: clip.height,
          fit: (640, 360),
          bitrate: 2000000,
          luts: [(seconds: 0, lut: _flatLut(lutSize, r, g, b))],
          part: (start: start, end: end),
        ),
      );
      parts.add(output);
    }
    bool green((int, int, int) c) => c.$2 > 150 && c.$1 < 90 && c.$3 < 90;
    bool blue((int, int, int) c) => c.$3 > 150 && c.$1 < 90 && c.$2 < 90;
    Future<(int, int, int)> middle(String file, double seconds) async {
      final frame = await engine.frameAt(
        file,
        seconds,
        maxWidth: 320,
        maxHeight: 180,
        exact: true,
      );
      return _pixel(frame!, frame.width ~/ 2, frame.height ~/ 2);
    }

    // A cut: five seconds, green to the join and blue from it.
    final cut = '$tmp/joined_cut.mp4';
    final percents = <double>[];
    await engine.join(parts, cut, onProgress: percents.add);
    final joined = await engine.probe(cut);
    debugPrint(
      'joined with a cut: ${joined.durationSeconds} s, '
      '${joined.totalFrames} frames, ${joined.width}x${joined.height}',
    );
    expect(joined.durationSeconds, closeTo(5, 0.15));
    expect((joined.width, joined.height), (640, 360));
    expect(green(await middle(cut, 1)), isTrue);
    expect(green(await middle(cut, 1.8)), isTrue);
    expect(blue(await middle(cut, 2.2)), isTrue);
    expect(blue(await middle(cut, 4.5)), isTrue);
    expect(percents.last, 100);

    // A fade of half a second: half a second shorter, and in the middle
    // of the fade as much green as blue. Android's engine cuts only.
    final fade = '$tmp/joined_fade.mp4';
    if (Platform.isAndroid) {
      await expectLater(
        engine.join(parts, fade, fade: 0.5),
        throwsA(isA<EngineException>()),
      );
    } else {
      await engine.join(parts, fade, fade: 0.5);
      final faded = await engine.probe(fade);
      debugPrint('joined with a fade: ${faded.durationSeconds} s');
      expect(faded.durationSeconds, closeTo(4.5, 0.15));
      expect(green(await middle(fade, 1)), isTrue);
      expect(blue(await middle(fade, 3)), isTrue);
      final (_, g, b) = await middle(fade, 1.75);
      expect(g, inInclusiveRange(60, 200));
      expect(b, inInclusiveRange(60, 200));
    }
    for (final file in [...parts, cut, fade]) {
      if (File(file).existsSync()) {
        File(file).deleteSync();
      }
    }
  });

  testWidgets('a crop: the layer on what is kept, the fit after, H.264', (
    tester,
  ) async {
    final clipFile = await _clipPath(tester);
    final tmp = (await getTemporaryDirectory()).path;
    final clip = await engine.probe(clipFile);
    // The right-hand 9:16 window of the picture, halved.
    final h = clip.height;
    final w = (h * 9 / 16).round() ~/ 2 * 2;
    final x = clip.width - w;
    final picture = File('$tmp/crop_layer.png')
      ..writeAsBytesSync(await _whitePng(100, 60));
    final output = '$tmp/cropped.mp4';
    await engine.encode(
      EncodeJob(
        input: clipFile,
        output: output,
        frameWidth: clip.width,
        frameHeight: clip.height,
        crop: (x: x, y: 0, width: w, height: h),
        fit: (w ~/ 2, h ~/ 2),
        h264: true,
        bitrate: 4000000,
        layers: [
          (x: 20, y: 20, pictures: [(path: picture.path, seconds: 0.0)]),
        ],
      ),
    );
    final made = await engine.probe(output);
    debugPrint('cropped ${made.width}x${made.height} ${made.mime}');
    expect((made.width, made.height), (w ~/ 2, h ~/ 2));
    expect(made.mime, 'video/avc');
    final got = (await engine.frameAt(
      output,
      1,
      maxWidth: w ~/ 2,
      maxHeight: h ~/ 2,
      exact: true,
    ))!;
    final source = (await engine.frameAt(
      clipFile,
      1,
      maxWidth: clip.width ~/ 2,
      maxHeight: clip.height ~/ 2,
      exact: true,
    ))!;
    // The layer lies at (20, 20) of the kept part, 100 by 60: halved,
    // (10, 10) to (60, 40).
    final inside = _pixel(got, 35, 25);
    debugPrint(
      'layer $inside, source there ${_pixel(source, x ~/ 2 + 35, 25)}',
    );
    expect([inside.$1, inside.$2, inside.$3], everyElement(greaterThan(225)));
    // Elsewhere the kept part is the source's right end.
    var agree = 0;
    const points = [(100, 200), (200, 400), (250, 100), (50, 500), (150, 300)];
    for (final (px, py) in points) {
      final a = _pixel(got, px, py);
      final b = _pixel(source, x ~/ 2 + px, py);
      if ((a.$1 - b.$1).abs() < 40 &&
          (a.$2 - b.$2).abs() < 40 &&
          (a.$3 - b.$3).abs() < 40) {
        agree++;
      }
    }
    debugPrint('crop: $agree of ${points.length} agree');
    expect(agree, greaterThanOrEqualTo(points.length - 1));
  });

  testWidgets('following a subject forward and back (spec §10.137)', (
    tester,
  ) async {
    // A yellow square going right, 180 pixels a second, on a 1280 by 720
    // clip of 5 s: TRACK_CLIP, made by ffmpeg (a 120 square overlaid at
    // x = 100 + 180 t, y 300, on a noisy blue). The Apple engine follows
    // with Vision, Android's with VitTrack (spec §10.267).
    const clip = String.fromEnvironment('TRACK_CLIP');
    if (clip.isEmpty ||
        !(Platform.isMacOS || Platform.isIOS || Platform.isAndroid)) {
      return;
    }
    double expectedX(double t) => (100 + 180 * t + 60) / 1280;
    const from = 2.5;
    final box = (
      x: (100 + 180 * from) / 1280,
      y: 300 / 720,
      width: 120 / 1280,
      height: 120 / 720,
    );
    final told = <double>[];
    final back = await engine.track(
      clip,
      start: from,
      box: box,
      backward: true,
      onProgress: told.add,
    );
    final ahead = await engine.track(clip, start: from, box: box);
    debugPrint(
      'back: ${back.boxes.length} boxes from ${back.boxes.first.seconds} '
      'to ${back.boxes.last.seconds}, lost ${back.lost}; ahead '
      '${ahead.boxes.length} to ${ahead.boxes.last.seconds}; told $told',
    );
    // In order of time, from near the start to the box's time.
    for (var i = 1; i < back.boxes.length; i++) {
      expect(back.boxes[i].seconds, greaterThan(back.boxes[i - 1].seconds));
    }
    expect(back.boxes.first.seconds, lessThan(0.2));
    expect(back.boxes.last.seconds, closeTo(from, 0.05));
    expect(ahead.boxes.first.seconds, closeTo(from, 0.05));
    // On the square, both ways.
    for (final b in [...back.boxes, ...ahead.boxes]) {
      expect(
        b.x + b.width / 2,
        closeTo(expectedX(b.seconds), 0.03),
        reason: '${b.seconds}',
      );
    }
  });

  testWidgets('a crop that moves: the left end first, the right at the end', (
    tester,
  ) async {
    // Spec §10.122; Android's engine since 2026-11-30 (roadmap D4).
    final clipFile = await _clipPath(tester);
    final tmp = (await getTemporaryDirectory()).path;
    final clip = await engine.probe(clipFile);
    final h = clip.height;
    final w = (h * 9 / 16).round() ~/ 2 * 2;
    final right = (clip.width - w).toDouble();
    final end = clip.durationSeconds;
    final output = '$tmp/moving_crop.mp4';
    await engine.encode(
      EncodeJob(
        input: clipFile,
        output: output,
        frameWidth: clip.width,
        frameHeight: clip.height,
        crop: (x: 0, y: 0, width: w, height: h),
        cropMoves: [(0.0, 0.0, 0.0), (end, right, 0.0)],
        fit: (w ~/ 2, h ~/ 2),
        h264: true,
        bitrate: 4000000,
      ),
    );
    final made = await engine.probe(output);
    expect((made.width, made.height), (w ~/ 2, h ~/ 2));
    // At a time, the window's place along the way: the kept part is the
    // source's there.
    Future<int> agreeAt(double seconds) async {
      final got = (await engine.frameAt(
        output,
        seconds,
        maxWidth: w ~/ 2,
        maxHeight: h ~/ 2,
        exact: true,
      ))!;
      final source = (await engine.frameAt(
        clipFile,
        seconds,
        maxWidth: clip.width ~/ 2,
        maxHeight: clip.height ~/ 2,
        exact: true,
      ))!;
      final x = (right * seconds / end).round() ~/ 2;
      var agree = 0;
      const points = [
        (100, 200),
        (200, 400),
        (250, 100),
        (50, 500),
        (150, 300),
      ];
      for (final (px, py) in points) {
        final a = _pixel(got, px, py);
        final b = _pixel(source, x + px, py);
        if ((a.$1 - b.$1).abs() < 40 &&
            (a.$2 - b.$2).abs() < 40 &&
            (a.$3 - b.$3).abs() < 40) {
          agree++;
        }
      }
      debugPrint('moving crop at $seconds s: $agree of 5 agree');
      return agree;
    }

    expect(await agreeAt(0.5), greaterThanOrEqualTo(4));
    expect(await agreeAt(end / 2), greaterThanOrEqualTo(4));
    expect(await agreeAt(end - 0.5), greaterThanOrEqualTo(4));
  });

  testWidgets('a comparison: the original left, the LUT right, a line', (
    tester,
  ) async {
    // Spec §10.94; only the Apple engine reads the mask.
    if (!Platform.isMacOS && !Platform.isIOS) {
      return;
    }
    final clipFile = await _clipPath(tester);
    final tmp = (await getTemporaryDirectory()).path;
    final clip = await engine.probe(clipFile);
    final pictures = await writeComparePictures(
      CompareEdge.split(CompareKind.vertical, clip.width, clip.height),
      Directory(tmp),
    );
    final output = '$tmp/compared.mp4';
    await engine.encode(
      EncodeJob(
        input: clipFile,
        output: output,
        frameWidth: clip.width,
        frameHeight: clip.height,
        bitrate: 8000000,
        luts: [(seconds: 0.0, lut: _redStepLut(lutSize))],
        compare: (mask: pictures[0], line: pictures[1]),
      ),
    );
    final w = clip.width ~/ 2;
    final h = clip.height ~/ 2;
    Future<RgbImage> frame(String path) async => (await engine.frameAt(
      path,
      1,
      maxWidth: w,
      maxHeight: h,
      exact: true,
    ))!;
    final got = await frame(output);
    final source = await frame(clipFile);
    var same = 0;
    var stepped = 0;
    const rows = 5;
    for (var n = 1; n <= rows; n++) {
      final y = h * n ~/ (rows + 1);
      // Left of the edge the source as it is.
      final a = _pixel(got, w ~/ 4, y);
      final b = _pixel(source, w ~/ 4, y);
      if ((a.$1 - b.$1).abs() < 40 &&
          (a.$2 - b.$2).abs() < 40 &&
          (a.$3 - b.$3).abs() < 40) {
        same++;
      }
      // Right of it the LUT's black or white.
      final (r, g, bl) = _pixel(got, w * 3 ~/ 4, y);
      if ((r - g).abs() < 30 && (g - bl).abs() < 30 && (r < 60 || r > 195)) {
        stepped++;
      }
    }
    debugPrint('compare: $same of $rows as the source, $stepped of $rows LUT');
    expect(same, greaterThanOrEqualTo(rows - 1));
    expect(stepped, greaterThanOrEqualTo(rows - 1));
    // The line on the edge is white whatever the LUT made beside it.
    final line = _pixel(got, w ~/ 2, h ~/ 2);
    debugPrint('compare: the line $line');
    expect([line.$1, line.$2, line.$3], everyElement(greaterThan(150)));
  });

  // A camera's RAW file developed by the system's own decoder (spec
  // §10.172): run with --dart-define=RAW=<a RAW file> (the owner's are
  // private, so it does nothing without one).
  testWidgets("a RAW file developed by the system's decoder", (tester) async {
    const raw = String.fromEnvironment('RAW');
    if (raw.isEmpty || !(Platform.isMacOS || Platform.isIOS)) {
      return;
    }
    // A folder of RAW files with OUT set: each developed into OUT, for a
    // study of them (nothing is checked).
    if (FileSystemEntity.isDirectorySync(raw)) {
      expect(_out, isNotEmpty, reason: 'a folder needs --dart-define=OUT=');
      Directory(_out).createSync(recursive: true);
      for (final file in Directory(raw).listSync().whereType<File>()) {
        if (!isRawPath(file.path)) {
          continue;
        }
        final name = file.uri.pathSegments.last;
        final stem = '$_out/${name.substring(0, name.lastIndexOf('.'))}';
        final kit = await HudKit.load();
        final profiles = mergedColorProfiles(
          await rootBundle.loadString('assets/color.yaml'),
          null,
        );
        final run = PhotoRun(
          renderer: kit.renderer,
          painter: kit.painter,
          engine: ColorEngine(
            ColorProfile.fromMap(profiles['default']!.cast<String, dynamic>()),
          ),
          autoColor: true,
        );
        // The same without the colour engine's own brightening (its
        // exposure factor held at 1, no darkness under 0): the exposure
        // comes from the RAW data alone (owner, 2026-12-16).
        final plainProfile = ColorProfile.fromMap({
          ...profiles['default']!.cast<String, dynamic>(),
          'exposure_min': 1.0,
          'exposure_max': 1.0,
          'darkness': 0.0,
        });
        final plainRun = PhotoRun(
          renderer: kit.renderer,
          painter: kit.painter,
          engine: ColorEngine(plainProfile),
          autoColor: true,
        );
        final only = const String.fromEnvironment('ONLY');
        // With the camera's white balance and with the engine's own, set
        // in the development (spec §10.175); each also through Color
        // (Auto), from 8 bits.
        rawDeveloper = systemRawDeveloper;
        rawDeepDeveloper = null;
        // And with the exposure set on the RAW data too (spec §10.188).
        for (final (tag, balance, exposure, by) in [
          ('shot', false, false, run),
          ('balanced', true, false, run),
          ('exposed', true, true, run),
          ('exposed_only', true, true, plainRun),
        ]) {
          if (only.isNotEmpty && !only.split(',').contains(tag)) {
            continue;
          }
          rawBalance = balance;
          rawExposure = exposure;
          final gains = await rawBalanceGains(file.path);
          final made = await systemRawDeveloper(file.path);
          double? factor;
          if (made != null) {
            File('${stem}_$tag.png').writeAsBytesSync(made);
            // The brightening the colour engine would add by itself.
            final codec = await ui.instantiateImageCodec(
              made,
              targetWidth: 600,
            );
            final small = (await codec.getNextFrame()).image;
            final rgba = (await small.toByteData(
              format: ui.ImageByteFormat.rawStraightRgba,
            ))!.buffer.asUint8List();
            final rgb = Uint8List(small.width * small.height * 3);
            for (var i = 0, o = 0; o < rgb.length; i += 4, o += 3) {
              rgb[o] = rgba[i];
              rgb[o + 1] = rgba[i + 1];
              rgb[o + 2] = rgba[i + 2];
            }
            factor = by.engine!
                .analyze(RgbImage(small.width, small.height, rgb))
                .exposure;
            small.dispose();
          }
          await by.processFile(file.path, '${stem}_${tag}_color.jpg');
          debugPrint(
            'developed $name ($tag): gains $gains, the engine\'s exposure '
            'factor ${factor?.toStringAsFixed(2)}',
          );
        }
        rawBalance = true;
        rawExposure = false;
        rawDeveloper = null;
      }
      return;
    }
    final watch = Stopwatch()..start();
    final developed = await systemRawDeveloper(raw);
    expect(developed, isNotNull);
    final codec = await ui.instantiateImageCodec(developed!);
    final image = (await codec.getNextFrame()).image;
    debugPrint(
      'developed ${raw.split('/').last}: ${image.width}x${image.height}, '
      '${developed.length} bytes, ${watch.elapsedMilliseconds} ms',
    );
    // A PNG: nothing lost on the way to the colour correction.
    expect(developed.sublist(1, 4), 'PNG'.codeUnits);
    expect(image.width, greaterThan(2000));
    // Not black, not white: a picture.
    final small = await ui.instantiateImageCodec(developed, targetWidth: 64);
    final pixels = (await (await small.getNextFrame()).image.toByteData())!;
    var sum = 0;
    for (var i = 0; i < pixels.lengthInBytes; i += 4) {
      sum +=
          pixels.getUint8(i) + pixels.getUint8(i + 1) + pixels.getUint8(i + 2);
    }
    final mean = sum / (pixels.lengthInBytes / 4 * 3);
    debugPrint('  mean level $mean');
    expect(mean, inInclusiveRange(10, 245));
    image.dispose();
    // A file that is no RAW picture: no answer, not an error.
    expect(await systemRawDeveloper('/nonexistent/none.arw'), isNull);
  });

  testWidgets('probe, frames, and every kind of encode', (tester) async {
    final clipFile = await _clipPath(tester);
    final tmp = _out.isNotEmpty ? _out : (await getTemporaryDirectory()).path;
    Directory(tmp).createSync(recursive: true);

    final clip = await engine.probe(clipFile);
    debugPrint(
      'clip ${clip.width}x${clip.height} ${clip.durationSeconds}s '
      '${clip.fps} fps ${clip.bitrate} b/s ${clip.mime} hdr ${clip.hdr}',
    );
    expect((clip.width, clip.height), (1920, 1080));
    expect(clip.durationSeconds, greaterThanOrEqualTo(4));
    expect(clip.hdr, isFalse);

    // A frame keeps its shape inside the box asked for.
    final frame = await engine.frameAt(
      clipFile,
      1,
      maxWidth: 480,
      maxHeight: 480,
      exact: true,
    );
    expect((frame!.width, frame.height), (480, 270));
    final (sr, sg, sb) = _pixel(frame, 60, 200);

    Future<RgbImage> frameOf(String path, double seconds) async => (await engine
        .frameAt(path, seconds, maxWidth: 1920, maxHeight: 1080, exact: true))!;

    // The table's order: white where red is over half. A red pixel turns
    // white, a green or blue one black.
    final stepped = '$tmp/step.mp4';
    await engine.encode(
      EncodeJob(
        input: clipFile,
        output: stepped,
        frameWidth: clip.width,
        frameHeight: clip.height,
        bitrate: 8000000,
        h264: _emulator,
        luts: [(seconds: 0.0, lut: _redStepLut(lutSize))],
      ),
    );
    final big = await frameOf(clipFile, 1);
    final step = await frameOf(stepped, 1);
    final redAt = _findPixel(big, (r, g, b) => r > 200 && g < 60 && b < 60);
    final notRedAt = _findPixel(
      big,
      (r, g, b) => r < 60 && (g > 200 || b > 200),
    );
    expect(redAt, isNotNull, reason: 'the clip needs a red patch');
    expect(notRedAt, isNotNull, reason: 'the clip needs a green or blue patch');
    // Read at the stepped picture's own scale: an encoder that cannot
    // write the clip's size makes a smaller one (Media3's fallback; the
    // Android emulator's software HEVC encoder wrote 480x270, which read
    // at the clip's positions looked like a table gone wrong, 0.2 fixing
    // FIX20). The size is the fit test's to check, not this one's.
    debugPrint('stepped ${step.width}x${step.height}');
    for (final ((x, y), want) in [(redAt!, 255), (notRedAt!, 0)]) {
      final (r, g, b) = _pixel(
        step,
        x * step.width ~/ big.width,
        y * step.height ~/ big.height,
      );
      debugPrint(
        'source at ($x, $y) ${_pixel(big, x, y)} (small $sr $sg $sb) '
        'stepped $r $g $b',
      );
      for (final v in [r, g, b]) {
        expect(v, closeTo(want, 24));
      }
    }

    // LUTs at their times (red, then blue from 2 s), with an overlay
    // picture from 1 s on, its top-left corner at (200, 100).
    final picture = File('$tmp/white.png')
      ..writeAsBytesSync(await _whitePng(300, 120));
    final empty = File('$tmp/clear.png')
      ..writeAsBytesSync(
        await (() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder);
          final image = await recorder.endRecording().toImage(300, 120);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          return png!.buffer.asUint8List();
        })(),
      );
    final timed = '$tmp/timed.mp4';
    final percents = <double>[];
    final result = await engine.encode(
      EncodeJob(
        input: clipFile,
        output: timed,
        frameWidth: clip.width,
        frameHeight: clip.height,
        bitrate: 8000000,
        h264: _emulator,
        luts: [
          (seconds: 0.0, lut: _flatLut(lutSize, 255, 0, 0)),
          (seconds: 2.0, lut: _flatLut(lutSize, 0, 0, 255)),
        ],
        layers: [
          (
            x: 200,
            y: 100,
            pictures: [
              (path: empty.path, seconds: 0.0),
              (path: picture.path, seconds: 1.0),
            ],
          ),
        ],
      ),
      onProgress: percents.add,
    );
    debugPrint('timed $result progress $percents');
    final out = await engine.probe(timed);
    expect((out.width, out.height), (1920, 1080));
    expect(out.mime, _emulator ? 'video/avc' : 'video/hevc');
    expect(out.durationSeconds, closeTo(clip.durationSeconds, 0.2));

    bool red((int, int, int) c) => c.$1 > 180 && c.$2 < 70 && c.$3 < 70;
    bool blue((int, int, int) c) => c.$3 > 180 && c.$1 < 70 && c.$2 < 70;
    bool white((int, int, int) c) => c.$1 > 200 && c.$2 > 200 && c.$3 > 200;
    final early = await frameOf(timed, 0.5);
    final middle = await frameOf(timed, 1.5);
    final late = await frameOf(timed, 3);
    expect(red(_pixel(early, 1000, 600)), isTrue);
    expect(red(_pixel(early, 300, 150)), isTrue, reason: 'no overlay yet');
    expect(red(_pixel(middle, 1000, 600)), isTrue);
    expect(white(_pixel(middle, 300, 150)), isTrue, reason: 'the overlay');
    expect(blue(_pixel(late, 1000, 600)), isTrue);
    // The overlay's edges: inside at (205, 105) and (495, 215), outside
    // just beyond them.
    expect(white(_pixel(late, 205, 105)), isTrue);
    expect(white(_pixel(late, 495, 215)), isTrue);
    expect(blue(_pixel(late, 190, 105)), isTrue);
    expect(blue(_pixel(late, 205, 90)), isTrue);
    expect(blue(_pixel(late, 510, 215)), isTrue);
    expect(blue(_pixel(late, 495, 230)), isTrue);

    // A part of the clip (spec §10.71): from 1 s to 3.5 s, the LUTs' and
    // the picture's times counted from its start.
    final cut = '$tmp/part.mp4';
    await engine.encode(
      EncodeJob(
        input: clipFile,
        output: cut,
        frameWidth: clip.width,
        frameHeight: clip.height,
        bitrate: 8000000,
        h264: _emulator,
        part: (start: 1.0, end: 3.5),
        luts: [
          (seconds: 0.0, lut: _flatLut(lutSize, 255, 0, 0)),
          (seconds: 1.5, lut: _flatLut(lutSize, 0, 0, 255)),
        ],
        layers: [
          (
            x: 200,
            y: 100,
            pictures: [
              (path: empty.path, seconds: 0.0),
              (path: picture.path, seconds: 0.8),
            ],
          ),
        ],
      ),
    );
    final part = await engine.probe(cut);
    debugPrint('part ${part.durationSeconds}s ${part.totalFrames} frames');
    expect(part.durationSeconds, closeTo(2.5, 0.15));
    final partEarly = await frameOf(cut, 0.4);
    final partMiddle = await frameOf(cut, 1.1);
    final partLate = await frameOf(cut, 2.2);
    expect(red(_pixel(partEarly, 1000, 600)), isTrue);
    expect(red(_pixel(partEarly, 300, 150)), isTrue, reason: 'no overlay yet');
    expect(red(_pixel(partMiddle, 1000, 600)), isTrue);
    expect(white(_pixel(partMiddle, 300, 150)), isTrue);
    expect(blue(_pixel(partLate, 1000, 600)), isTrue);

    // A conversion: fitted and padded, with the source's dates.
    final small = '$tmp/small.mp4';
    final lines =
        await MobileVideoRun(
          engine: engine,
          tempDir: (prefix) => Directory(tmp).createTempSync(prefix),
        ).convert(
          input: clipFile,
          output: small,
          size: (854, 480),
          bitrate: 2000000,
        );
    debugPrint('convert $lines ${File(small).lengthSync()} bytes');
    final converted = await engine.probe(small);
    // A conversion is HEVC, which the emulator writes no wider than 512
    // (it made 512x288 of this).
    if (!_emulator) {
      expect((converted.width, converted.height), (854, 480));
    }
    final seconds = converted.durationSeconds;
    expect(File(small).lengthSync() * 8 / seconds, lessThan(4000000));
    expect(
      readFileDates(small)['QuickTime:CreateDate'],
      readFileDates(clipFile)['QuickTime:CreateDate'],
    );

    // Stop: the encode ends and its file is gone.
    final stopped = '$tmp/stopped.mp4';
    final going = engine.encode(
      EncodeJob(
        input: clipFile,
        output: stopped,
        frameWidth: clip.width,
        frameHeight: clip.height,
        h264: _emulator,
        luts: [(seconds: 0.0, lut: _flatLut(lutSize, 0, 255, 0))],
      ),
    );
    final ended = expectLater(going, throwsA(isA<Exception>()));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await engine.cancel();
    await ended;
    expect(File(stopped).existsSync(), isFalse);
  });
}
