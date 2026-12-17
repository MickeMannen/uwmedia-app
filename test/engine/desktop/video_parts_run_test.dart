// Several parts of one video written as one video (spec §10.167): real
// runs of the Color batch on a clip made at run time, two seconds each
// of red, green and blue beside a half that stays grey, with a tone for
// sound. A plain cut and a fade, and a window with a place of its own in
// each part. Needs ffmpeg, ffprobe and exiftool on the PATH; without
// them the test skips itself.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/crop/crop_track.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/engine/video_format.dart';
import 'package:uwmedia_app/core/engine/video_parts.dart';
import 'package:uwmedia_app/core/hud/hud_fonts.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/desktop/exiftool.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';
import 'package:uwmedia_app/hud/hud_painter.dart';

import '../../helpers/tools.dart';
import 'color_batch_test.dart' show Heard;

void main() {
  final skip = hasTool('ffmpeg') && hasTool('ffprobe') && hasTool('exiftool')
      ? null
      : 'needs ffmpeg, ffprobe and exiftool on the PATH';

  testWidgets(
    'two parts of a video, joined with a cut and with a fade',
    (tester) async {
      await tester.runAsync(() async {
        for (final family in fontRegistry.values) {
          for (final file in family.values) {
            final loader = FontLoader(fontFamilyOf(file))
              ..addFont(
                Future.value(
                  ByteData.sublistView(
                    File('assets/fonts/$file').readAsBytesSync(),
                  ),
                ),
              );
            await loader.load();
          }
        }
        final fonts = TtfFonts(
          (file) => File('assets/fonts/$file').readAsBytesSync(),
          inkTables: InkTables.parse(
            File('assets/fonts/ink_tables.bin').readAsBytesSync(),
          ),
        );
        final found = await ToolFinder.forThisMachine().findAll(const {});
        final ffmpegPath = found[toolFfmpeg]!;
        final tools = (
          ffmpeg: FfmpegTools(
            ffmpeg: ffmpegPath,
            ffprobe: found[toolFfprobe],
            os: currentEngineOs(),
          ),
          exiftool: Exiftool(found[toolExiftool]!),
        );
        final tmp = Directory.systemTemp.createTempSync('uwmedia_parts_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        Directory dir(String name) =>
            Directory(p.join(tmp.path, name))..createSync(recursive: true);
        final media = dir('media');
        final work = dir('work');

        // Six seconds, 640 by 360 at 25 a second: the left half red, then
        // green, then blue, two seconds each; the right half grey; a tone.
        Future<String> makeClip(String name, {required bool sound}) async {
          final clip = p.join(media.path, name);
          final made = await Process.run(ffmpegPath, [
            '-v', 'error', //
            '-f', 'lavfi', '-i', 'color=c=red:size=320x360:rate=25:duration=2',
            '-f', 'lavfi',
            '-i', 'color=c=0x00FF00:size=320x360:rate=25:duration=2',
            '-f', 'lavfi', '-i', 'color=c=blue:size=320x360:rate=25:duration=2',
            '-f', 'lavfi', '-i', 'color=c=gray:size=320x360:rate=25:duration=6',
            if (sound) ...[
              '-f',
              'lavfi',
              '-i',
              'sine=frequency=440:duration=6',
            ],
            '-filter_complex', '[0][1][2]concat=n=3[l];[l][3]hstack[v]',
            '-map', '[v]',
            if (sound) ...['-map', '4:a', '-c:a', 'aac'],
            '-c:v', 'libx264', '-pix_fmt', 'yuv420p', clip,
          ]);
          expect(made.exitCode, 0, reason: '${made.stderr}');
          return clip;
        }

        final clip = await makeClip('Three colours.MP4', sound: true);
        final silent = await makeClip('Silent.MP4', sound: false);

        final batch = ColorBatch(
          tools: tools,
          renderer: HudRenderer(
            fonts,
            HudRules(
              jsonDecode(File('assets/hud_rules.json').readAsStringSync())
                  as Map<String, dynamic>,
            ),
          ),
          painter: HudPainter(fonts),
          tempDir: (prefix) => work.createTempSync(prefix),
        );

        Future<(String, Heard)> run(
          String name,
          VideoParts parts, {
          String? source,
          OutputSize? size,
          VideoFormat format = VideoFormat.hevc,
        }) async {
          final from = source ?? clip;
          final out = dir(name);
          final heard = Heard();
          final results = await batch.run(
            ColorBatchSettings(
              source: from,
              output: out.path,
              sourceFiles: [from],
              outputSize: size,
              parts: {from: parts},
              videoFormat: format,
              hwAccel: false,
            ),
            heard,
          );
          expect(
            results.map((r) => r.status),
            everyElement(FileStatus.done),
            reason: '$results ${heard.messages}',
          );
          final written = out
              .listSync()
              .whereType<File>()
              .firstWhere(
                (f) =>
                    f.path.toLowerCase().endsWith('.mp4') ||
                    f.path.toLowerCase().endsWith('.mov'),
              )
              .path;
          return (written, heard);
        }

        // The mean colour of a frame's left quarter and of its right one.
        Future<((int, int, int), (int, int, int))> sides(
          String file,
          double seconds,
        ) async {
          final frame = (await tools.ffmpeg.frameAt(
            file,
            seconds,
            width: 64,
            height: 36,
          ))!;
          (int, int, int) mean(int from, int to) {
            final sum = [0, 0, 0];
            var n = 0;
            for (var y = 0; y < 36; y++) {
              for (var x = from; x < to; x++) {
                for (var c = 0; c < 3; c++) {
                  sum[c] += frame.rgb[(y * 64 + x) * 3 + c];
                }
                n++;
              }
            }
            return (sum[0] ~/ n, sum[1] ~/ n, sum[2] ~/ n);
          }

          return (mean(2, 14), mean(50, 62));
        }

        bool red((int, int, int) c) => c.$1 > 150 && c.$2 < 90 && c.$3 < 90;
        bool blue((int, int, int) c) => c.$3 > 150 && c.$1 < 90 && c.$2 < 90;
        bool grey((int, int, int) c) =>
            (c.$1 - c.$2).abs() < 30 && (c.$2 - c.$3).abs() < 30 && c.$1 > 80;

        // The second half of the red and the first of the blue.
        const parts = [VideoPart(0.6, 1.8), VideoPart(4.2, 5.8)];

        // --- A plain cut -------------------------------------------------
        final (cut, cutHeard) = await run('cut', const VideoParts(parts));
        expect(await tools.ffmpeg.dimensions(cut), (640, 360));
        // 1.2 s and 1.6 s at 25 a second: 30 and 40 frames, none lost.
        expect(await tools.ffmpeg.countedFrames(cut), 70);
        expect(await tools.ffmpeg.duration(cut), closeTo(2.8, 0.05));
        expect(await tools.ffmpeg.audioCodec(cut), 'aac');
        expect(red((await sides(cut, 0.1)).$1), isTrue);
        // The last frame of the first part, and the first of the second.
        expect(red((await sides(cut, 1.16)).$1), isTrue);
        expect(blue((await sides(cut, 1.2)).$1), isTrue);
        expect(blue((await sides(cut, 2.7)).$1), isTrue);
        expect(grey((await sides(cut, 1.2)).$2), isTrue);
        expect(work.listSync(), isEmpty, reason: 'the part files are removed');
        expect(cutHeard.messages.where((m) => m.contains('Error')), isEmpty);

        // The sound is as long as the picture, and there from the start to
        // the end (the tone has no silence in it).
        final volume = await Process.run(ffmpegPath, [
          '-v', 'info', '-i', cut, '-af', 'silencedetect=n=-40dB:d=0.1', //
          '-vn', '-f', 'null', '-',
        ]);
        expect('${volume.stderr}', isNot(contains('silence_start')));

        // --- A fade ------------------------------------------------------
        final (faded, _) = await run(
          'fade',
          const VideoParts(parts, join: PartJoin.fade),
        );
        // Half a second less: 2.3 s, the fade from 0.7 s to 1.2 s.
        expect(await tools.ffmpeg.duration(faded), closeTo(2.3, 0.06));
        expect(await tools.ffmpeg.audioCodec(faded), 'aac');
        expect(red((await sides(faded, 0.3)).$1), isTrue);
        expect(blue((await sides(faded, 1.6)).$1), isTrue);
        // In the middle of the fade: as much of the red as of the blue.
        final (mixed, still) = await sides(faded, 0.95);
        expect(mixed.$1, inInclusiveRange(70, 190));
        expect(mixed.$3, inInclusiveRange(70, 190));
        expect((mixed.$1 - mixed.$3).abs(), lessThan(70));
        expect(grey(still), isTrue);

        // --- A video without sound ---------------------------------------
        final (quiet, _) = await run(
          'quiet',
          const VideoParts(parts),
          source: silent,
        );
        expect(await tools.ffmpeg.countedFrames(quiet), 70);
        expect(await tools.ffmpeg.audioCodec(quiet), '');
        final (quietFade, _) = await run(
          'quiet fade',
          const VideoParts(parts, join: PartJoin.fade),
          source: silent,
        );
        expect(await tools.ffmpeg.duration(quietFade), closeTo(2.3, 0.06));

        // --- Each part its own window ------------------------------------
        // A square window as high as the picture: at the left end in the
        // first part (all colour), at the right end in the second (all
        // grey).
        final (windows, _) = await run(
          'windows',
          VideoParts([
            VideoPart(
              0.6,
              1.8,
              track: CropTrack(const [CropKeyframe(1, 0, 0.5)]),
            ),
            VideoPart(
              4.2,
              5.8,
              track: CropTrack(const [CropKeyframe(5, 1, 0.5)]),
            ),
          ]),
          size: const OutputSize.original(
            PictureCut(shape: ShareShape.squareCropped),
          ),
        );
        expect(await tools.ffmpeg.dimensions(windows), (360, 360));
        expect(await tools.ffmpeg.countedFrames(windows), 70);
        final (first, firstRight) = await sides(windows, 0.5);
        // The colour reaches to 320 of the window's 360: its right
        // quarter is not the grey it would be with the window in the
        // middle.
        expect(red(first), isTrue);
        expect(grey(firstRight), isFalse);
        // The colour is the window's first 40 only: its left quarter is
        // not the blue it would be with the window in the middle.
        // (More grey than blue in it: 39 columns of the 68.)
        final (second, secondRight) = await sides(windows, 2);
        expect(second.$1, inInclusiveRange(50, 110));
        expect(second.$3, inInclusiveRange(150, 215));
        expect(grey(secondRight), isTrue);

        // --- The format chosen in Settings (spec §10.169) ----------------
        Future<String> codec(String file) async {
          final asked = await Process.run(found[toolFfprobe]!, [
            '-v', 'error', '-select_streams', 'v:0', //
            '-show_entries', 'stream=codec_name', '-of', 'csv=p=0', file,
          ]);
          return '${asked.stdout}'.trim();
        }

        expect(await codec(cut), 'hevc');
        // One part as H.264: the source's own file ending, the sound as
        // it was.
        final (avc, _) = await run(
          'h264',
          const VideoParts([VideoPart(0.6, 1.8)]),
          format: VideoFormat.h264,
        );
        expect(p.extension(avc).toLowerCase(), '.mp4');
        expect(await codec(avc), 'h264');
        expect(await tools.ffmpeg.countedFrames(avc), 30);
        expect(await tools.ffmpeg.audioCodec(avc), 'aac');
        // Two parts as ProRes, with a cut and with a fade: a MOV.
        for (final join in PartJoin.values) {
          final (pro, _) = await run(
            'prores ${join.name}',
            VideoParts(parts, join: join),
            format: VideoFormat.prores,
          );
          expect(p.extension(pro), '.mov', reason: join.name);
          expect(await codec(pro), 'prores', reason: join.name);
          expect(
            await tools.ffmpeg.duration(pro),
            closeTo(join == PartJoin.cut ? 2.8 : 2.3, 0.06),
          );
          expect(await tools.ffmpeg.audioCodec(pro), 'aac', reason: join.name);
        }
        // H.264 joined with a cut.
        final (avcCut, _) = await run(
          'h264 cut',
          const VideoParts(parts),
          format: VideoFormat.h264,
        );
        expect(await codec(avcCut), 'h264');
        expect(await tools.ffmpeg.countedFrames(avcCut), 70);

        // --- Parts given out of order, one too short ---------------------
        final (ordered, _) = await run(
          'ordered',
          const VideoParts([
            VideoPart(4.2, 5.8),
            VideoPart(3, 3.4),
            VideoPart(0.6, 1.8),
          ]),
        );
        expect(await tools.ffmpeg.countedFrames(ordered), 70);
        expect(red((await sides(ordered, 0.1)).$1), isTrue);
        expect(blue((await sides(ordered, 2.7)).$1), isTrue);
      });
    },
    skip: skip != null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
