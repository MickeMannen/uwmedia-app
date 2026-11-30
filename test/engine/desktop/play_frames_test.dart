// The frames a video is played from (FfmpegTools.playFrames, spec
// §10.120): the command, and with a real ffmpeg on a clip made at run
// time the frames in order with their times, from a point in the clip, and
// a listener that stops early. Needs ffmpeg on the PATH; without it the
// tests of the run skip themselves.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';

import '../../helpers/tools.dart';

void main() {
  test('the command: from a time, so many a second, at a size', () {
    expect(
      framePlayArgs(
        '/m/a.mp4',
        2.5,
        fps: 25,
        width: 960,
        height: 540,
      ).join(' '),
      '-nostdin -loglevel error -ss 2.500000 -i /m/a.mp4 -an -vf '
      'fps=25.000,scale=960:540:flags=fast_bilinear:in_color_matrix=bt601,'
      'format=rgb24 -f rawvideo -pix_fmt rgb24 -',
    );
    final hw = framePlayArgs(
      '/m/a.mp4',
      0,
      fps: 30,
      width: 2,
      height: 2,
      hwAccel: EngineOs.macos,
    );
    expect(hw.sublist(3, 5), ['-hwaccel', 'videotoolbox']);
  });

  final skip = hasTool('ffmpeg') ? null : 'needs ffmpeg on the PATH';

  group('with ffmpeg', () {
    late Directory tmp;
    late FfmpegTools ffmpeg;
    late String clip;

    setUpAll(() async {
      tmp = Directory.systemTemp.createTempSync('uwmedia_play_');
      final found = await ToolFinder.forThisMachine().findAll(const {});
      ffmpeg = FfmpegTools(
        ffmpeg: found[toolFfmpeg]!,
        ffprobe: found[toolFfprobe],
        os: currentEngineOs(),
      );
      // Two seconds: red for the first, blue for the second.
      clip = p.join(tmp.path, 'Two colours.MP4');
      final made = await Process.run(found[toolFfmpeg]!, [
        '-v', 'error', //
        '-f', 'lavfi', '-i', 'color=c=red:size=320x240:rate=25:duration=1',
        '-f', 'lavfi', '-i', 'color=c=blue:size=320x240:rate=25:duration=1',
        '-filter_complex', '[0][1]concat=n=2:v=1:a=0',
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p', clip,
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
    });

    tearDownAll(() {
      if (tmp.existsSync()) {
        tmp.deleteSync(recursive: true);
      }
    });

    test('the frames in order, each with its time', () async {
      final frames = await ffmpeg
          .playFrames(clip, 0, fps: 5, width: 160, height: 120)
          .toList();
      expect(frames, hasLength(10));
      expect(
        [for (final (at, _) in frames) at],
        [for (var i = 0; i < 10; i++) closeTo(i / 5, 1e-9)],
      );
      for (final (_, frame) in frames) {
        expect((frame.width, frame.height), (160, 120));
        expect(frame.rgb, hasLength(160 * 120 * 3));
      }
      // Red first, blue after a second.
      bool red(int i) => frames[i].$2.rgb[0] > 150 && frames[i].$2.rgb[2] < 80;
      bool blue(int i) => frames[i].$2.rgb[2] > 150 && frames[i].$2.rgb[0] < 80;
      expect(red(0), isTrue);
      expect(red(4), isTrue);
      expect(blue(5), isTrue);
      expect(blue(9), isTrue);
    }, skip: skip);

    test('from a point in the clip', () async {
      final frames = await ffmpeg
          .playFrames(clip, 1.2, fps: 5, width: 160, height: 120)
          .toList();
      expect(frames, hasLength(4));
      expect(frames.first.$1, 1.2);
      expect(frames.first.$2.rgb[2], greaterThan(150));
    }, skip: skip);

    test(
      'the hardware asked for: the same frames, or the software\'s',
      () async {
        final frames = await ffmpeg
            .playFrames(clip, 0, fps: 5, width: 160, height: 120, hwAccel: true)
            .toList();
        expect(frames, hasLength(10));
      },
      skip: skip,
    );

    test('a listener that stops early ends the reading', () async {
      final frames = await ffmpeg
          .playFrames(clip, 0, fps: 25, width: 160, height: 120)
          .take(3)
          .toList();
      expect(frames, hasLength(3));
    }, skip: skip);

    test('no such file: no frames', () async {
      final frames = await ffmpeg
          .playFrames(
            p.join(tmp.path, 'none.mp4'),
            0,
            fps: 5,
            width: 160,
            height: 120,
          )
          .toList();
      expect(frames, isEmpty);
    }, skip: skip);
    // On the group too: its setUpAll needs ffmpeg, and runs for skipped
    // tests (GitHub's runners have none).
  }, skip: skip);
}
