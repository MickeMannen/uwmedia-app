// The log's line on a video a run wrote (owner, 2026-12-04).
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/engine/written_note.dart';

void main() {
  test('size, length and bit rate beside the source', () {
    expect(
      writtenNote(
        'Clip_1.MP4',
        bytes: 1277000000,
        seconds: 90.2,
        bitrate: 113000000,
        sourceBitrate: 150000000,
      ),
      'Clip_1.MP4: written 1277.0 MB, 90.2 s, 113.0 Mbit/s (the source '
      '150.0 Mbit/s)',
    );
  });

  test('what is not known is left out', () {
    expect(writtenNote('a.mp4', bytes: 2500000), 'a.mp4: written 2.5 MB');
    expect(
      writtenNote('a.mp4', bytes: 2500000, seconds: 0, bitrate: 8000000),
      'a.mp4: written 2.5 MB, 8.0 Mbit/s',
    );
  });
}
