// Cameras' RAW files (spec §10.172): which files they are, and the JPEG
// the camera put inside one, found in files built here as the makes
// build theirs.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';

// A JPEG's first bytes and [length] in all.
Uint8List _jpeg(int length, int mark) => Uint8List(length)
  ..[0] = 0xFF
  ..[1] = 0xD8
  ..[2] = mark;

// A TIFF with two folders in a chain and one below the first: a small
// JPEG in the first, a thumbnail in the second, the large one below.
Uint8List _tiff(Endian endian) {
  final small = _jpeg(40, 1);
  final thumb = _jpeg(20, 2);
  final large = _jpeg(300, 3);
  final bytes = BytesBuilder();
  final data = ByteData(1024);
  var at = 0;
  void u16(int v) {
    data.setUint16(at, v, endian);
    at += 2;
  }

  void u32(int v) {
    data.setUint32(at, v, endian);
    at += 4;
  }

  void entry(int tag, int value, {int type = 4, int count = 1}) {
    u16(tag);
    u16(type);
    u32(count);
    if (type == 3) {
      u16(value);
      u16(0);
    } else {
      u32(value);
    }
  }

  const ifd0 = 8, ifd1 = 100, sub = 200;
  const smallAt = 400, thumbAt = 450, largeAt = 500;
  data
    ..setUint8(0, endian == Endian.little ? 0x49 : 0x4D)
    ..setUint8(1, endian == Endian.little ? 0x49 : 0x4D);
  at = 2;
  u16(42);
  u32(ifd0);
  at = ifd0;
  u16(4);
  entry(0x0103, 6, type: 3);
  entry(0x014a, sub);
  entry(0x0201, smallAt);
  entry(0x0202, small.length);
  u32(ifd1);
  at = ifd1;
  u16(2);
  entry(0x0201, thumbAt);
  entry(0x0202, thumb.length);
  u32(0);
  at = sub;
  u16(2);
  entry(0x0201, largeAt);
  entry(0x0202, large.length);
  u32(0);
  bytes.add(data.buffer.asUint8List());
  final all = bytes.takeBytes()
    ..setRange(smallAt, smallAt + small.length, small)
    ..setRange(thumbAt, thumbAt + thumb.length, thumb)
    ..setRange(largeAt, largeAt + large.length, large);
  return all;
}

void main() {
  test('of a RAW + JPEG pair one file is taken (spec §10.182)', () {
    const files = [
      '/in/DSC1.ARW',
      '/in/DSC1.JPG',
      '/in/DSC2.JPG',
      '/in/DSC3.ARW',
      '/in/clip.MP4',
      '/other/DSC3.JPG',
      '/in/img_4.dng',
      '/in/IMG_4.heic',
    ];
    // Where the RAW data is developed: the RAW file.
    final developed = rawPairsSettled(files, developed: true);
    expect(developed.files, [
      '/in/DSC1.ARW',
      '/in/DSC2.JPG',
      '/in/DSC3.ARW',
      '/in/clip.MP4',
      '/other/DSC3.JPG',
      '/in/img_4.dng',
    ]);
    expect(developed.left, [
      ('/in/DSC1.JPG', '/in/DSC1.ARW'),
      ('/in/IMG_4.heic', '/in/img_4.dng'),
    ]);
    // Elsewhere: the camera's finished picture.
    final read = rawPairsSettled(files, developed: false);
    expect(read.files, [
      '/in/DSC1.JPG',
      '/in/DSC2.JPG',
      '/in/DSC3.ARW',
      '/in/clip.MP4',
      '/other/DSC3.JPG',
      '/in/IMG_4.heic',
    ]);
    expect(read.left, [
      ('/in/DSC1.ARW', '/in/DSC1.JPG'),
      ('/in/img_4.dng', '/in/IMG_4.heic'),
    ]);
    // Nothing paired: the list as it was.
    expect(rawPairsSettled(const ['a.jpg', 'b.arw'], developed: true).files, [
      'a.jpg',
      'b.arw',
    ]);
    // A Windows path.
    expect(
      rawPairsSettled(const [
        r'C:\in\a.ARW',
        r'C:\in\a.jpg',
      ], developed: true).files,
      [r'C:\in\a.ARW'],
    );
  });

  test('a RAW file is told by its ending, whatever its case', () {
    expect(isRawPath('/photos/DSC09702.ARW'), isTrue);
    expect(isRawPath('a.dng'), isTrue);
    expect(isRawPath('a.Cr3'), isTrue);
    expect(isRawPath('a.jpg'), isFalse);
    expect(isRawPath('a.heic'), isFalse);
    expect(isRawPath('raw'), isFalse);
    // GoPro's GPR is not read (roadmap v0.4.0).
    expect(isRawPath('a.gpr'), isFalse);
  });

  test("the camera's JPEG: the largest in the file's folders", () {
    for (final endian in [Endian.little, Endian.big]) {
      final jpeg = embeddedJpeg(_tiff(endian))!;
      expect(jpeg.length, 300, reason: '$endian');
      expect(jpeg[2], 3);
    }
  });

  test("a DNG's preview: a picture stored as one JPEG strip", () {
    final data = ByteData(600);
    data
      ..setUint8(0, 0x49)
      ..setUint8(1, 0x49)
      ..setUint16(2, 42, Endian.little)
      ..setUint32(4, 8, Endian.little)
      ..setUint16(8, 3, Endian.little);
    void entry(int n, int tag, int type, int value) {
      final at = 10 + n * 12;
      data
        ..setUint16(at, tag, Endian.little)
        ..setUint16(at + 2, type, Endian.little)
        ..setUint32(at + 4, 1, Endian.little);
      if (type == 3) {
        data.setUint16(at + 8, value, Endian.little);
      } else {
        data.setUint32(at + 8, value, Endian.little);
      }
    }

    entry(0, 0x0103, 3, 7);
    entry(1, 0x0111, 4, 200);
    entry(2, 0x0117, 4, 120);
    final file = data.buffer.asUint8List()..setRange(200, 320, _jpeg(120, 9));
    expect(embeddedJpeg(file)!.length, 120);
  });

  test("Fujifilm's RAF says where its JPEG is in its header", () {
    final file = Uint8List(400)..setRange(0, 8, 'FUJIFILM'.codeUnits);
    ByteData.sublistView(file)
      ..setUint32(84, 200)
      ..setUint32(88, 150);
    file.setRange(200, 350, _jpeg(150, 5));
    final jpeg = embeddedJpeg(file)!;
    expect((jpeg.length, jpeg[2]), (150, 5));
  });

  test('none: a file not built so, one cut short, one that points nowhere', () {
    expect(embeddedJpeg(Uint8List(4)), isNull);
    expect(
      embeddedJpeg(Uint8List.fromList('not a raw file at all'.codeUnits)),
      isNull,
    );
    final cut = _tiff(Endian.little).sublist(0, 450);
    // The large one is past the end: the small one is what is left.
    expect(embeddedJpeg(cut)!.length, 40);
    final nowhere = _tiff(Endian.little);
    ByteData.sublistView(nowhere).setUint32(4, 5000, Endian.little);
    expect(embeddedJpeg(nowhere), isNull);
    // What is pointed at is no JPEG.
    final other = _tiff(Endian.little)..[500] = 0;
    expect(embeddedJpeg(other)!.length, 40);
  });
}
