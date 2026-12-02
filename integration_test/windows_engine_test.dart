// The desktop's Color batch and Resize run on Windows with the runner's
// own media engine writing the videos (Media Foundation and Direct3D 11;
// docs/design/windows-remove-ffmpeg.md), beside the same runs by ffmpeg:
// both give a video of the clip's size and frame count with the same
// dates, a frame of the two is the same picture, and how long each took
// is printed. A video Windows cannot decode goes to ffmpeg. Needs ffmpeg,
// ffprobe and exiftool on the PC. Run:
//   flutter test integration_test/windows_engine_test.dart -d windows \
//     --dart-define=CLIP=C:\path\clip.mp4 [--dart-define=OUT=C:\folder]
// Without CLIP the platform check's clip is used (written out of the
// app's assets is not possible, so it is read from the repo: run from
// the repo's folder). Without OUT the results are removed.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/hud_kit.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';
import 'package:uwmedia_app/core/watermark/watermark.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/desktop/convert_run.dart';
import 'package:uwmedia_app/engine/desktop/exiftool.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart';
import 'package:uwmedia_app/engine/mobile_video_run.dart';
import 'package:uwmedia_app/engine/watermark_store.dart';

const _clip = String.fromEnvironment('CLIP');
const _out = String.fromEnvironment('OUT');

// A clip Windows has no decoder for: H.264 4:2:2 10-bit.
const _undecodable = 'test/fixtures/media/video/h264_10bit_422_720p_2s.mp4';

class _Quiet implements ColorBatchListener {
  final messages = <String>[];

  @override
  void started(int total) {}

  @override
  void active(String file) {}

  @override
  void finished(int done, int total, FileResult result) {}

  @override
  void progress(String file, double percent) {}

  @override
  void message(String line) => messages.add(line);
}

const _dateTags = [
  'QuickTime:CreationDate',
  'QuickTime:CreateDate',
  'QuickTime:ModifyDate',
];

/// The mean of each colour of one frame of [video], read small by ffmpeg.
Future<List<double>> _frameMeans(String ffmpeg, String video, int frame) async {
  final result = await Process.run(ffmpeg, [
    '-v', 'error', '-i', video, //
    '-vf', 'select=eq(n\\,$frame),scale=320:180:flags=area',
    '-frames:v', '1', '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-',
  ], stdoutEncoding: null);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  final bytes = result.stdout as List<int>;
  final sums = [0.0, 0.0, 0.0];
  for (var i = 0; i + 2 < bytes.length; i += 3) {
    sums[0] += bytes[i];
    sums[1] += bytes[i + 1];
    sums[2] += bytes[i + 2];
  }
  return [for (final sum in sums) sum / (bytes.length / 3)];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Color and Resize: ffmpeg and the engine, side by side',
    (tester) async {
      await tester.runAsync(() async {
        final clip = _clip.isEmpty
            ? File('integration_test/platform_check/perf_clip.mp4')
                  .absolute
                  .path
            : _clip;
        expect(File(clip).existsSync(), isTrue, reason: clip);
        final found = await ToolFinder.forThisMachine().findAll(const {});
        final tools = (
          ffmpeg: FfmpegTools(
            ffmpeg: found[toolFfmpeg]!,
            ffprobe: found[toolFfprobe],
            os: currentEngineOs(),
          ),
          exiftool: Exiftool(found[toolExiftool]!),
        );
        final work = _out.isEmpty
            ? Directory.systemTemp.createTempSync('uwmedia_windows_engine_')
            : (Directory(_out)..createSync(recursive: true));
        final kit = await HudKit.load();
        final profiles = mergedColorProfiles(
          await rootBundle.loadString('assets/color.yaml'),
          null,
        );
        final profile = ColorProfile.fromMap(
          profiles['default']!.cast<String, dynamic>(),
        );
        final (width, height) = await tools.ffmpeg.displayDimensions(clip);
        final frames = await tools.ffmpeg.frameCount(clip);
        debugPrint('clip ${width}x$height, $frames frames');
        const engine = PlatformMediaEngine();

        // The engine's own reading of the clip.
        final info = await engine.probe(clip);
        expect((info.width, info.height), (width, height));
        expect(info.totalFrames, closeTo(frames, 2));
        final grabbed = await engine.frameAt(
          clip,
          info.durationSeconds / 2,
          maxWidth: 320,
          maxHeight: 320,
        );
        expect(grabbed, isNotNull);
        expect(grabbed!.width, lessThanOrEqualTo(320));

        final mark = watermarkLayer(
          const Watermark(name: 'Name', text: '© Diver'),
        )!;
        // The engine's video run by itself first: what goes wrong in it
        // is thrown here with where it happened, which a batch's file
        // result does not say.
        final direct =
            await MobileVideoRun(
              engine: engine,
              tempDir: (prefix) => work.createTempSync(prefix),
              renderer: kit.renderer,
              painter: kit.painter,
            ).process(
              input: clip,
              output: p.join(work.path, 'direct.mp4'),
              color: ColorEngine(profile),
              layers: [mark],
            );
        debugPrint('The engine run by itself: $direct');

        Map<String, String>? colorTags;
        List<double>? colorMeans;
        Map<String, String>? resizeTags;
        for (final (name, native) in [
          ('ffmpeg', null),
          ('engine', engine as MobileMediaEngine?),
        ]) {
          // Color: corrected, with a watermark.
          final out = p.join(work.path, 'color_$name');
          final heard = _Quiet();
          var watch = Stopwatch()..start();
          final results =
              await ColorBatch(
                tools: tools,
                renderer: kit.renderer,
                painter: kit.painter,
                tempDir: (prefix) => work.createTempSync(prefix),
                native: native,
                nativeFrames: false,
                nativeFallback: true,
              ).run(
                ColorBatchSettings(
                  source: clip,
                  output: out,
                  colorProfileName: 'default',
                  colorProfile: profile,
                  watermarks: [mark],
                ),
                heard,
              );
          expect(
            results.single.status,
            FileStatus.done,
            reason: '$name: $results ${heard.messages}',
          );
          // Written by the engine itself, not handed on to ffmpeg.
          expect(
            heard.messages.where((m) => m.contains('written by FFmpeg')),
            isEmpty,
            reason: '${heard.messages}',
          );
          final made = Directory(out).listSync().whereType<File>().single.path;
          debugPrint(
            'Color by $name: ${watch.elapsedMilliseconds} ms, '
            '${File(made).lengthSync()} bytes, ${heard.messages}',
          );
          expect(await tools.ffmpeg.displayDimensions(made), (width, height));
          expect(
            (await tools.ffmpeg.frameCount(made) - frames).abs(),
            lessThanOrEqualTo(1),
            reason: name,
          );
          final tags = await tools.exiftool.tags(made, _dateTags);
          debugPrint('  tags $tags');
          expect(tags, colorTags ??= tags, reason: name);
          // The same picture: each colour's mean within three levels.
          final means = await _frameMeans(
            found[toolFfmpeg]!,
            made,
            frames ~/ 2,
          );
          debugPrint('  means $means');
          colorMeans ??= means;
          for (var c = 0; c < 3; c++) {
            expect(means[c], closeTo(colorMeans[c], 3), reason: '$name $c');
          }

          // Resize: one resolution.
          final sized = p.join(work.path, 'resize_$name');
          watch = Stopwatch()..start();
          final result =
              await ConvertRun(
                ffmpeg: tools.ffmpeg,
                exiftool: tools.exiftool,
                native: native == null
                    ? null
                    : MobileVideoRun(
                        engine: native,
                        tempDir: (prefix) => work.createTempSync(prefix),
                      ),
              ).convert(
                source: clip,
                outputDir: sized,
                resolutions: ['720p'],
                hwAccel: true,
              );
          expect(result.failed, isEmpty, reason: '$name: ${result.messages}');
          final small = Directory(sized)
              .listSync()
              .whereType<File>()
              .single
              .path;
          debugPrint(
            'Resize by $name: ${watch.elapsedMilliseconds} ms, '
            '${File(small).lengthSync()} bytes, ${result.messages}',
          );
          expect(await tools.ffmpeg.displayDimensions(small), (1280, 720));
          final smallTags = await tools.exiftool.tags(small, _dateTags);
          expect(smallTags, resizeTags ??= smallTags, reason: name);
        }

        // A video Windows cannot decode: ffmpeg writes it, and the run
        // says so.
        final hard = File(_undecodable).absolute.path;
        if (File(hard).existsSync()) {
          final heard = _Quiet();
          final results =
              await ColorBatch(
                tools: tools,
                renderer: kit.renderer,
                painter: kit.painter,
                tempDir: (prefix) => work.createTempSync(prefix),
                native: engine,
                nativeFrames: false,
                nativeFallback: true,
              ).run(
                ColorBatchSettings(
                  source: hard,
                  output: p.join(work.path, 'fallback'),
                  colorProfileName: 'default',
                  colorProfile: profile,
                ),
                heard,
              );
          expect(
            results.single.status,
            FileStatus.done,
            reason: '$results ${heard.messages}',
          );
          expect(
            heard.messages.where((m) => m.contains('written by FFmpeg')),
            hasLength(1),
            reason: '${heard.messages}',
          );
          debugPrint('Fallback: ${heard.messages}');
        } else {
          debugPrint('No $_undecodable here: the fallback was not tried.');
        }
        if (_out.isEmpty) {
          work.deleteSync(recursive: true);
        }
      });
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 30)),
  );

  testWidgets(
    'the asked bitrate is held (0.2 fixing FIX13)',
    (tester) async {
      await tester.runAsync(() async {
        final clip = _clip.isEmpty
            ? File('integration_test/platform_check/perf_clip.mp4')
                  .absolute
                  .path
            : _clip;
        final found = await ToolFinder.forThisMachine().findAll(const {});
        final tools = FfmpegTools(
          ffmpeg: found[toolFfmpeg]!,
          ffprobe: found[toolFfprobe],
          os: currentEngineOs(),
        );
        final (width, height) = await tools.displayDimensions(clip);
        const engine = PlatformMediaEngine();
        final work = Directory.systemTemp.createTempSync('uwmedia_rate_');
        // The clip's own bitrate, and twice it: more than the picture
        // needs, which is where an encoder left to itself writes less.
        final own = await tools.bitrate(clip);
        for (final asked in [own, own * 2]) {
          final output = p.join(work.path, 'rate_$asked.mp4');
          await engine.encode(
            EncodeJob(
              input: clip,
              output: output,
              frameWidth: width,
              frameHeight: height,
              bitrate: asked,
            ),
          );
          final written = await tools.bitrate(output);
          debugPrint(
            'bitrate asked $asked, written $written '
            '(${(100 * written / asked).round()} %)',
          );
          expect(written / asked, inInclusiveRange(0.9, 1.1));
        }
        work.deleteSync(recursive: true);
      });
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 30)),
  );

  testWidgets(
    'a crop window that moves, written by the engine (roadmap D4)',
    (tester) async {
      await tester.runAsync(() async {
        final clip = _clip.isEmpty
            ? File('integration_test/platform_check/perf_clip.mp4')
                  .absolute
                  .path
            : _clip;
        final found = await ToolFinder.forThisMachine().findAll(const {});
        final ffmpeg = found[toolFfmpeg]!;
        final tools = FfmpegTools(
          ffmpeg: ffmpeg,
          ffprobe: found[toolFfprobe],
          os: currentEngineOs(),
        );
        final (width, height) = await tools.displayDimensions(clip);
        final frames = await tools.frameCount(clip);
        const engine = PlatformMediaEngine();
        final info = await engine.probe(clip);
        final work = Directory.systemTemp.createTempSync('uwmedia_moving_');
        // A 9:16 window from the left end to the right through the clip.
        final w = (height * 9 / 16).round() ~/ 2 * 2;
        final right = (width - w).toDouble();
        final end = info.durationSeconds;
        final output = p.join(work.path, 'moving.mp4');
        await engine.encode(
          EncodeJob(
            input: clip,
            output: output,
            frameWidth: width,
            frameHeight: height,
            crop: (x: 0, y: 0, width: w, height: height),
            cropMoves: [(0.0, 0.0, 0.0), (end, right, 0.0)],
            h264: true,
            bitrate: 8000000,
          ),
        );
        final (madeW, madeH) = await tools.displayDimensions(output);
        expect((madeW, madeH), (w, height));
        // Each frame against ffmpeg's crop of the source at the window's
        // place then.
        Future<List<double>> cropMeans(int frame, int x) async {
          final result = await Process.run(ffmpeg, [
            '-v', 'error', '-i', clip, //
            '-vf',
            'select=eq(n\\,$frame),crop=$w:$height:$x:0,'
                'scale=180:320:flags=area',
            '-frames:v', '1', '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-',
          ], stdoutEncoding: null);
          expect(result.exitCode, 0, reason: '${result.stderr}');
          final bytes = result.stdout as List<int>;
          final sums = [0.0, 0.0, 0.0];
          for (var i = 0; i + 2 < bytes.length; i += 3) {
            for (var c = 0; c < 3; c++) {
              sums[c] += bytes[i + c];
            }
          }
          return [for (final sum in sums) sum / (bytes.length / 3)];
        }

        for (final share in [0.1, 0.5, 0.9]) {
          final frame = (frames * share).round();
          final x = (right * frame / frames).round();
          final want = await cropMeans(frame, x);
          final got = await _frameMeans(ffmpeg, output, frame);
          debugPrint('moving crop, frame $frame at x $x: $got against $want');
          for (var c = 0; c < 3; c++) {
            expect(
              (got[c] - want[c]).abs(),
              lessThan(6),
              reason: 'frame $frame',
            );
          }
        }
        work.deleteSync(recursive: true);
      });
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
