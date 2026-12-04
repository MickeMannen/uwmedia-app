/// What the log says of a video a run wrote (owner, 2026-12-04, after
/// FIX13 of the 0.2 fixing list: the file's size and bit rate had to be
/// asked for by hand each time). Pure Dart.
library;

/// "`name`: written 1277.0 MB, 90.2 s, 113.0 Mbit/s (the source
/// 150.0 Mbit/s)"; a value not known is left out. [bitrate] and
/// [sourceBitrate] are bits a second.
String writtenNote(
  String name, {
  required int bytes,
  double? seconds,
  int? bitrate,
  int? sourceBitrate,
}) {
  String mbits(int bits) => '${(bits / 1e6).toStringAsFixed(1)} Mbit/s';
  final parts = [
    '${(bytes / 1e6).toStringAsFixed(1)} MB',
    if (seconds != null && seconds > 0) '${seconds.toStringAsFixed(1)} s',
    if (bitrate != null && bitrate > 0)
      sourceBitrate != null && sourceBitrate > 0
          ? '${mbits(bitrate)} (the source ${mbits(sourceBitrate)})'
          : mbits(bitrate),
  ];
  return '$name: written ${parts.join(', ')}';
}
