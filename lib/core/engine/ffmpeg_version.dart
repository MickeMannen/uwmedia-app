/// Which ffmpeg the app runs, by its version line (roadmap v0.2.0 E6;
/// owner, 2026-11-30: a warning below 9). Pure Dart.
///
/// An ffmpeg older than 9 writes a Color run's videos with shifted
/// colours (some 33 levels on strong colours): the picture goes back to
/// video with the BT.601 matrix under the BT.709 tag the app sets.
/// Measured with 6.1.1 and 7.0; 9.0.2, which every download ships, is
/// right. It concerns whoever runs the app with a system's own ffmpeg.
library;

/// The oldest ffmpeg whose videos are known to be right.
const ffmpegLeastMajor = 9;

/// The major version in `ffmpeg -version`'s first line ("ffmpeg version
/// 9.0.2-uwmedia", "ffmpeg version n7.0", "ffmpeg version
/// 6.1.1-3ubuntu5", "ffmpeg version 7.1-full_build-www.gyan.dev");
/// `null` for a build from the source's tip ("ffmpeg version
/// N-112345-g…") or a line it cannot read.
int? ffmpegMajor(String versionLine) {
  final match = RegExp(r'ffmpeg version n?(\d+)\.')
      .firstMatch(versionLine.trim());
  return match == null ? null : int.parse(match.group(1)!);
}

/// What a run says before it starts when the ffmpeg is older than
/// [ffmpegLeastMajor]; `null` when it is not, or cannot be told.
String? ffmpegAgeWarning(String versionLine) {
  final major = ffmpegMajor(versionLine);
  if (major == null || major >= ffmpegLeastMajor) {
    return null;
  }
  return 'Warning: this FFmpeg is version $major, older than '
      '$ffmpegLeastMajor: the videos it writes may have shifted colours. '
      'Use FFmpeg $ffmpegLeastMajor or later (the one packaged with the '
      'app; Settings, FFmpeg path).';
}
