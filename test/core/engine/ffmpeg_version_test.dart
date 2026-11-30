import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/engine/ffmpeg_version.dart';

void main() {
  test('the major version of the lines ffmpeg builds print', () {
    expect(ffmpegMajor('ffmpeg version 9.0.2-uwmedia Copyright (c)'), 9);
    expect(ffmpegMajor('ffmpeg version n7.0 Copyright (c) 2000-2024'), 7);
    expect(ffmpegMajor('ffmpeg version 6.1.1-3ubuntu5 Copyright'), 6);
    expect(ffmpegMajor('ffmpeg version 7.1-full_build-www.gyan.dev'), 7);
    expect(ffmpegMajor('ffmpeg version 10.0 Copyright'), 10);
    // A build from the tip says no number.
    expect(ffmpegMajor('ffmpeg version N-112345-gabcdef Copyright'), isNull);
    expect(ffmpegMajor('not ffmpeg'), isNull);
  });

  test('a warning below 9 only', () {
    expect(ffmpegAgeWarning('ffmpeg version 9.0.2-uwmedia'), isNull);
    expect(ffmpegAgeWarning('ffmpeg version N-112345-gabcdef'), isNull);
    expect(
      ffmpegAgeWarning('ffmpeg version 6.1.1-3ubuntu5'),
      startsWith('Warning: this FFmpeg is version 6, older than 9'),
    );
    expect(
      ffmpegAgeWarning('ffmpeg version n7.0'),
      contains('shifted colours'),
    );
  });
}
