/// What the Color page writes its videos as on a computer (owner,
/// 2026-12-04 and 2026-12-15; roadmap v0.3.0 K6; spec §10.169): HEVC as
/// before, H.264 for a video that must play everywhere, or ProRes 422
/// for one that goes on to an editor. A copy for sharing (spec §10.51)
/// is H.264 whatever is chosen here, and the phones write HEVC.
library;

enum VideoFormat {
  /// H.265 at the source's bit rate, 10 bits kept: the default.
  hevc('hevc', 'H.265 (HEVC)'),

  /// H.264 at the bit rate that gives HEVC's picture
  /// ([h264BitrateFor]), 8 bits.
  h264('h264', 'H.264'),

  /// ProRes 422 in a MOV, 10 bits, at the encoder's own rate.
  prores('prores', 'ProRes 422');

  const VideoFormat(this.id, this.label);

  /// What the settings file holds.
  final String id;

  /// What the Settings page calls it.
  final String label;
}

/// The setting that holds the format ([VideoFormat.id]).
const videoFormatKey = 'color_video_format';

/// The format in force with [settings]: the one set, else HEVC.
VideoFormat videoFormatIn(Map<String, Object?> settings) {
  final saved = settings[videoFormatKey];
  for (final format in VideoFormat.values) {
    if (format.id == saved) {
      return format;
    }
  }
  return VideoFormat.hevc;
}

/// How many times HEVC's bit rate H.264 is given for the same picture.
/// Measured on the owner's clips with the encoders the app uses (spec
/// §10.169), not taken as the rule of thumb of 1.5 to 2.
const h264BitrateFactor = 1.5;

/// The bit rate of an H.264 video whose picture is to match that of an
/// HEVC video at [hevcBitrate], to the nearest 100 kb/s.
int h264BitrateFor(int hevcBitrate) =>
    (hevcBitrate * h264BitrateFactor / 100000).round() * 100000;

/// The file name's ending a video of [format] must have, `null` when the
/// source's own will do: ProRes is written into a MOV.
String? videoFormatExtension(VideoFormat format) =>
    format == VideoFormat.prores ? '.mov' : null;

/// What the Settings page says of each format.
const videoFormatHint = 'What the Color page writes its videos as.';
const videoFormatMore =
    'H.265 (HEVC) is the smallest and keeps a 10-bit video at 10 bits: '
    'right for most uses. H.264 plays on every device and in every '
    'program; it is written with a higher bit rate so that the picture is '
    'as good, and with 8 bits. ProRes 422 is for a video you go on to '
    'edit in Final Cut Pro or another editor: almost nothing is lost when '
    'the editor exports it again, at about ten times the size, in a MOV '
    'file. A copy for sharing (WhatsApp, WeChat, Instagram) is H.264 '
    'whatever is chosen here.';
