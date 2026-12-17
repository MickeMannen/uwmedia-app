// A crop window that moves through a video, written by ffmpeg (spec
// §10.122): a real run of the Color batch on a clip made at run time,
// half red and half blue, with a window that goes from the left end to
// the right. With the colour correction in the same graph, and with a
// part of the clip. Needs ffmpeg, ffprobe and exiftool on the PATH;
// without them the tests skip themselves.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';
import 'package:uwmedia_app/core/crop/crop_track.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/engine/video_parts.dart';
import 'package:uwmedia_app/core/hud/hud_fonts.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/desktop/exiftool.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart';
import 'package:uwmedia_app/hud/hud_painter.dart';

import '../../helpers/tools.dart';
import 'color_batch_test.dart' show Heard;

void main() {
  final skip = hasTool('ffmpeg') && hasTool('ffprobe') && hasTool('exiftool')
      ? null
      : 'needs ffmpeg, ffprobe and exiftool on the PATH';

  testWidgets(
    'a window that goes from the left to the right',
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
        final tmp = Directory.systemTemp.createTempSync('uwmedia_moving_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        Directory dir(String name) =>
            Directory(p.join(tmp.path, name))..createSync(recursive: true);
        final media = dir('media');
        final work = dir('work');

        // Four seconds, 640 by 360: red on the left half, blue on the right.
        final clip = p.join(media.path, 'Two halves.MP4');
        final made = await Process.run(ffmpegPath, [
          '-v', 'error', //
          '-f', 'lavfi', '-i', 'color=c=red:size=320x360:rate=25:duration=4',
          '-f', 'lavfi', '-i', 'color=c=blue:size=320x360:rate=25:duration=4',
          '-filter_complex', '[0][1]hstack',
          '-c:v', 'libx264', '-pix_fmt', 'yuv420p', clip,
        ]);
        expect(made.exitCode, 0, reason: '${made.stderr}');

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
        // A square window as high as the picture: 360 wide, 280 to move in.
        // At the left end until a second in, at the right end from three.
        final track = CropTrack(const [
          CropKeyframe(1, 0, 0.5),
          CropKeyframe(3, 1, 0.5),
        ]);
        const cut = PictureCut(shape: ShareShape.squareCropped);

        // The same shape in the colours of water and sand, for the colour
        // correction (it turns pure red and blue to black): dark teal on
        // the left half, pale sand on the right.
        final reef = p.join(dir('reef').path, 'Reef halves.MP4');
        final madeReef = await Process.run(ffmpegPath, [
          '-v', 'error', //
          '-f', 'lavfi',
          '-i', 'color=c=0x1E5A64:size=320x360:rate=25:duration=4',
          '-f', 'lavfi',
          '-i', 'color=c=0xA8B89C:size=320x360:rate=25:duration=4',
          '-filter_complex', '[0][1]hstack',
          '-c:v', 'libx264', '-pix_fmt', 'yuv420p', reef,
        ]);
        expect(madeReef.exitCode, 0, reason: '${madeReef.stderr}');

        Future<String> run(
          String name, {
          bool color = false,
          ClipPart? part,
          CropTrack? way,
          String? source,
        }) async {
          final clip = source ?? p.join(media.path, 'Two halves.MP4');
          final out = dir(name);
          final heard = Heard();
          final results = await batch.run(
            ColorBatchSettings(
              source: clip,
              output: out.path,
              sourceFiles: [clip],
              colorProfileName: color ? 'default' : null,
              colorProfile: color
                  ? ColorProfile.fromMap(
                      mergedColorProfiles(
                        File('assets/color.yaml').readAsStringSync(),
                        null,
                      )['default']!.cast<String, dynamic>(),
                    )
                  : null,
              outputSize: OutputSize.original(cut, track: way),
              parts: {if (part != null) clip: VideoParts.one(part)},
              hwAccel: false,
            ),
            heard,
          );
          expect(
            results.map((r) => r.status),
            everyElement(FileStatus.done),
            reason: '$results ${heard.messages}',
          );
          return out
              .listSync()
              .whereType<File>()
              .firstWhere((f) => f.path.toLowerCase().endsWith('.mp4'))
              .path;
        }

        // How much of a frame is red and how much blue, 0 to 1.
        Future<(double, double)> halves(String file, double seconds) async {
          final frame = (await tools.ffmpeg.frameAt(
            file,
            seconds,
            width: 90,
            height: 90,
          ))!;
          var red = 0;
          var blue = 0;
          for (var i = 0; i < frame.rgb.length; i += 3) {
            if (frame.rgb[i] > 150 && frame.rgb[i + 2] < 100) {
              red++;
            } else if (frame.rgb[i + 2] > 150 && frame.rgb[i] < 100) {
              blue++;
            }
          }
          return (red / (90 * 90), blue / (90 * 90));
        }

        // Standing still in the middle: 180 of red and 180 of blue, all
        // the way through.
        final still = await run('still');
        expect(await tools.ffmpeg.dimensions(still), (360, 360));
        for (final t in [0.2, 2.0, 3.8]) {
          final (red, blue) = await halves(still, t);
          expect(red, closeTo(0.5, 0.05), reason: 'still, red at $t');
          expect(blue, closeTo(0.5, 0.05), reason: 'still, blue at $t');
        }

        // Moving: the window's corner goes from 0 to 280. Red reaches to
        // 320, so the window holds 320 of red at the start (8/9), half and
        // half in the middle of the way (corner 140: 180 red), and 40 of
        // red at the end (1/9).
        final moving = await run('moving', way: track);
        expect(await tools.ffmpeg.dimensions(moving), (360, 360));
        final (red0, blue0) = await halves(moving, 0.4);
        expect(red0, closeTo(8 / 9, 0.05));
        expect(blue0, closeTo(1 / 9, 0.05));
        final (red2, blue2) = await halves(moving, 2);
        expect(red2, closeTo(0.5, 0.06));
        expect(blue2, closeTo(0.5, 0.06));
        final (red4, blue4) = await halves(moving, 3.6);
        expect(red4, closeTo(1 / 9, 0.05));
        expect(blue4, closeTo(8 / 9, 0.05));
        // A quarter of the way (1.5 s): corner 70, 250 of red.
        final (red15, _) = await halves(moving, 1.5);
        expect(red15, closeTo(250 / 360, 0.06));

        // With the colour correction in the same graph the window is in
        // the same places (the colours change, the border does not): where
        // the picture turns from its left colour to its right one.
        Future<double> border(String file, double seconds) async {
          final frame = (await tools.ffmpeg.frameAt(
            file,
            seconds,
            width: 360,
            height: 2,
          ))!;
          int at(int x, int c) => frame.rgb[x * 3 + c];
          // The column where the picture changes most from the one
          // before it.
          var most = 0;
          var where = 360.0;
          for (var x = 1; x < 360; x++) {
            final change = [
              for (var c = 0; c < 3; c++) (at(x, c) - at(x - 1, c)).abs(),
            ].reduce((a, b) => a + b);
            if (change > most) {
              most = change;
              where = x.toDouble();
            }
          }
          return where;
        }

        final corrected = await run(
          'corrected',
          color: true,
          way: track,
          source: reef,
        );
        for (final t in [0.4, 1.5, 2.0, 3.6]) {
          expect(
            await border(corrected, t),
            closeTo(await border(moving, t), 6),
            reason: 'corrected at $t',
          );
        }
        expect(await border(moving, 0.4), closeTo(320, 6));
        expect(await border(moving, 2), closeTo(180, 8));
        expect(await border(moving, 3.6), closeTo(40, 6));

        // A part of the clip, from 1.5 to 3.5 seconds: the keyframes keep
        // their times in the video, so the part starts a quarter of the way
        // (250 of red) and is half way half a second in.
        final part = await run(
          'part',
          way: track,
          part: (start: 1.5, end: 3.5),
        );
        expect(await border(part, 0.04), closeTo(250, 10));
        expect(await border(part, 0.5), closeTo(180, 10));
        expect(await border(part, 1.8), closeTo(40, 6));
      });
    },
    skip: skip != null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
