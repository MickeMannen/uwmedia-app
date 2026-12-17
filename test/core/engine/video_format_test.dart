// What the Color page writes its videos as on a computer (spec §10.169):
// the setting, the H.264 bit rate, and the encoder's arguments.
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart';
import 'package:uwmedia_app/core/engine/video_format.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

void main() {
  test('the setting: the format set, else HEVC', () {
    expect(videoFormatIn(const {}), VideoFormat.hevc);
    expect(videoFormatIn(const {videoFormatKey: 'h264'}), VideoFormat.h264);
    expect(videoFormatIn(const {videoFormatKey: 'prores'}), VideoFormat.prores);
    expect(videoFormatIn(const {videoFormatKey: 'av1'}), VideoFormat.hevc);
    expect(videoFormatIn(const {videoFormatKey: 3}), VideoFormat.hevc);
  });

  test('H.264 is given more bits than HEVC, to the nearest 100 kb/s', () {
    expect(h264BitrateFactor, greaterThanOrEqualTo(1));
    expect(
      h264BitrateFor(60000000),
      (60000000 * h264BitrateFactor / 100000).round() * 100000,
    );
    expect(h264BitrateFor(2055285) % 100000, 0);
  });

  test('only ProRes asks for a file ending of its own', () {
    expect(videoFormatExtension(VideoFormat.hevc), isNull);
    expect(videoFormatExtension(VideoFormat.h264), isNull);
    expect(videoFormatExtension(VideoFormat.prores), '.mov');
  });

  test('the encoder of each format, beside the HEVC one of the run', () {
    expect(
      encoderForFormat(VideoFormat.hevc, encoderVideoToolbox),
      encoderVideoToolbox,
    );
    expect(
      encoderForFormat(VideoFormat.h264, encoderVideoToolbox),
      'h264_videotoolbox',
    );
    expect(encoderForFormat(VideoFormat.h264, encoderSoftware), 'libx264');
    expect(
      encoderForFormat(VideoFormat.prores, encoderVideoToolbox),
      'prores_videotoolbox',
    );
    expect(encoderForFormat(VideoFormat.prores, encoderSoftware), 'prores_ks');
    expect(encoderForFormat(VideoFormat.prores, encoderNvenc), 'prores_ks');
  });

  group('the output arguments', () {
    final date = naive(2026, 12, 15, 10, 30);
    List<String> args(
      VideoFormat format,
      String encoder, {
      bool tenBit = true,
    }) => colorOutputArgs(
      output: '/out/Dive.MP4',
      creationDate: date,
      encoder: encoder,
      tenBit: tenBit,
      sourceBitrate: 60000000,
      format: format,
    );
    String after(List<String> list, String option) =>
        list[list.indexOf(option) + 1];

    test('HEVC is as it was: the tag, 10 bits kept, the sound copied', () {
      final hevc = args(VideoFormat.hevc, encoderVideoToolbox);
      expect(
        hevc,
        colorOutputArgs(
          output: '/out/Dive.MP4',
          creationDate: date,
          encoder: encoderVideoToolbox,
          tenBit: true,
          sourceBitrate: 60000000,
        ),
      );
      expect(hevc, containsAllInOrder(['-tag:v', 'hvc1']));
      expect(after(hevc, '-pix_fmt'), 'p010le');
    });

    test(
      'H.264: no HEVC tag, 8 bits, the bit rate given, the sound copied',
      () {
        final h264 = args(VideoFormat.h264, 'h264_videotoolbox');
        expect(h264, isNot(contains('hvc1')));
        expect(after(h264, '-b:v'), '60000000');
        expect(after(h264, '-vcodec'), 'h264_videotoolbox');
        expect(after(h264, '-pix_fmt'), 'yuv420p');
        expect(after(h264, '-acodec'), 'copy');
      },
    );

    test(
      "ProRes 422: no bit rate of ours, 10 bits, each encoder's profile",
      () {
        final mac = args(VideoFormat.prores, 'prores_videotoolbox');
        expect(mac, isNot(contains('-b:v')));
        expect(mac, isNot(contains('hvc1')));
        expect(after(mac, '-profile:v'), 'standard');
        expect(after(mac, '-pix_fmt'), 'p210le');
        expect(after(mac, '-acodec'), 'copy');
        final own = args(VideoFormat.prores, 'prores_ks', tenBit: false);
        expect(after(own, '-profile:v'), '2');
        expect(after(own, '-pix_fmt'), 'yuv422p10le');
      },
    );
  });
}
