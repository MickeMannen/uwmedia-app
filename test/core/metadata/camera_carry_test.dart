// The camera, the lens and the exposure carried onto a photo's result
// where there is no exiftool (roadmap v0.3.0 N5; spec §10.195).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/metadata/jpeg_exif.dart';
import 'package:uwmedia_app/core/metadata/raw_dates.dart';

import 'raw_dates_test.dart' show box, canonBox, taken, tiff;

// The smallest JPEG there is: its start and its end.
final bare = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);

List<int> text(String s) => [...s.codeUnits, 0];

const values = <CameraValue>[
  (ifd: 0, tag: 0x010F, type: 2, numbers: [0x53, 0x4F, 0x4E, 0x59, 0]),
  (ifd: 1, tag: 0x829A, type: 5, numbers: [1, 250]),
  (ifd: 1, tag: 0x829D, type: 5, numbers: [63, 10]),
  (ifd: 1, tag: 0x8827, type: 3, numbers: [1000]),
  (ifd: 1, tag: 0x9204, type: 10, numbers: [-7, 10]),
  (ifd: 1, tag: 0xA432, type: 5, numbers: [16, 1, 50, 1, 35, 10, 56, 10]),
];

CameraValue? of(List<CameraValue> all, int tag) =>
    all.where((v) => v.tag == tag).firstOrNull;

void main() {
  test('written into a photo with no EXIF block, and read back the same', () {
    final lens = (
      ifd: 1,
      tag: 0xA434,
      type: 2,
      numbers: text('E PZ 16-50mm F3.5-5.6 OSS'),
    );
    final written = withJpegCamera(bare, [...values, lens]);
    final back = readJpegCamera(written);
    expect(back.length, values.length + 1);
    for (final v in [...values, lens]) {
      final got = of(back, v.tag)!;
      expect((got.ifd, got.type), (v.ifd, v.type));
      expect(got.numbers, v.numbers, reason: v.tag.toRadixString(16));
    }
    // The picture after the block is as it was.
    expect(written.sublist(written.length - 2), [0xFF, 0xD9]);
    // Nothing to carry: the same bytes.
    expect(identical(withJpegCamera(bare, const []), bare), isTrue);
  });

  test('what a photo has is left; the dates beside it are kept', () {
    final dated = writeJpegDates(bare, {'EXIF:DateTimeOriginal': taken});
    final first = withJpegCamera(dated, values);
    final again = withJpegCamera(first, [
      (ifd: 0, tag: 0x010F, type: 2, numbers: text('OTHER')),
      (ifd: 1, tag: 0x829D, type: 5, numbers: [28, 10]),
      (ifd: 1, tag: 0xA433, type: 2, numbers: text('SONY')),
    ]);
    final back = readJpegCamera(again);
    expect(of(back, 0x010F)!.numbers, text('SONY'));
    expect(of(back, 0x829D)!.numbers, [63, 10]);
    expect(of(back, 0xA433)!.numbers, text('SONY'), reason: 'the new one');
    expect(readJpegDates(again)['EXIF:DateTimeOriginal'], taken);
  });

  test('a block in the other byte order; a value of a type not known', () {
    // "MM", one directory: Make "AB" (in the entry) and a model given
    // as a number, which is no model.
    final big = Uint8List.fromList([
      0x4D, 0x4D, 0x00, 0x2A, 0, 0, 0, 8, //
      0, 2,
      0x01, 0x0F, 0, 2, 0, 0, 0, 3, 0x41, 0x42, 0, 0,
      0x01, 0x10, 0, 3, 0, 0, 0, 1, 0, 7, 0, 0,
      0, 0, 0, 0,
    ]);
    final read = readTiffCamera(big);
    expect(read, hasLength(1));
    expect(read.single.numbers, text('AB'));
    // Written into a block of the same order, and read back.
    final more = writeTiffCamera(big, [
      (ifd: 1, tag: 0x920A, type: 5, numbers: [500, 10]),
    ]);
    expect(of(readTiffCamera(more), 0x920A)!.numbers, [500, 10]);
    expect(of(readTiffCamera(more), 0x010F)!.numbers, text('AB'));
  });

  test("a RAW file's: built as TIFF is, Canon's CR3 and Fujifilm's RAF", () {
    final block = writeTiffCamera(tiff(), values);
    expect(of(readRawCamera(block), 0x829D)!.numbers, [63, 10]);
    expect(of(readRawCamera(block), 0x0110)!.numbers, text('ILCE-6700'));

    // CR3: the camera in CMT1, the exposure in CMT2, whose first
    // directory is the EXIF one.
    final exifBlock = writeTiffCamera(null, [
      for (final v in values)
        if (v.ifd == 1) v,
    ]);
    final exifAt = ByteData.sublistView(exifBlock);
    final first = exifAt.getUint32(4, Endian.little);
    final count = exifAt.getUint16(first, Endian.little);
    var pointer = 0;
    for (var i = 0; i < count; i++) {
      if (exifAt.getUint16(first + 2 + i * 12, Endian.little) == 0x8769) {
        pointer = exifAt.getUint32(first + 2 + i * 12 + 8, Endian.little);
      }
    }
    final cmt2 = Uint8List.fromList(exifBlock)
      ..buffer.asByteData().setUint32(4, pointer, Endian.little);
    final cr3 = Uint8List.fromList([
      ...box('ftyp', 'crx \x00\x00\x00\x01crx isom'.codeUnits),
      ...box('moov', [
        ...box('uuid', [
          ...canonBox,
          ...box('CMT1', tiff()),
          ...box('CMT2', cmt2),
        ]),
      ]),
    ]);
    final read = readRawCamera(cr3);
    expect(of(read, 0x0110)!.numbers, text('ILCE-6700'));
    expect(of(read, 0x829A)!.numbers, [1, 250]);
    expect(of(read, 0x9204)!.numbers, [-7, 10]);

    // RAF: from the JPEG inside it.
    final jpeg = withJpegCamera(bare, values);
    const at = 160;
    final raf = Uint8List(at + jpeg.length + 16)
      ..setAll(0, 'FUJIFILMCCD-RAW 0201FF159501X-T3'.codeUnits)
      ..setAll(at, jpeg);
    ByteData.sublistView(raf)
      ..setUint32(84, at)
      ..setUint32(88, jpeg.length);
    expect(of(readRawCamera(raf), 0x8827)!.numbers, [1000]);

    expect(readRawCamera(Uint8List.fromList([1, 2, 3])), isEmpty);
  });

  // Real files, where the git-ignored test data is: what exiftool reads.
  double ratio(CameraValue? v) => v!.numbers[0] / v.numbers[1];
  final real = <String, void Function(List<CameraValue>)>{
    'raw_study/DSC09702.ARW': (v) {
      expect(
        String.fromCharCodes(of(v, 0xA434)!.numbers).trim(),
        startsWith('E PZ 16-50mm F3.5-5.6 OSS'),
      );
      expect(ratio(of(v, 0x829D)), 6.3);
      expect(of(v, 0x8827)!.numbers, [1000]);
    },
    // The fuller set is in the JPEG inside it.
    'raw_formats/_T012010.RW2': (v) {
      expect(of(v, 0x8827)!.numbers, [400]);
      expect(of(v, 0xA405)!.numbers, [59]);
    },
    'raw_formats/Canon_EOS_R6_CRAW_ISO_100_crop_nodual.CR3': (v) {
      expect(of(v, 0x0110)!.numbers, text('Canon EOS R6'));
      expect(of(v, 0x829D), isNotNull);
    },
    'raw_formats/AFXT2720.RAF': (v) {
      expect(of(v, 0x0110)!.numbers, text('X-T3'));
      expect(of(v, 0xA434), isNotNull);
    },
  };
  for (final MapEntry(key: name, value: check) in real.entries) {
    final file = File('test_data/$name');
    test(
      'a real ${name.split('.').last} file',
      () => check(readRawCamera(file.readAsBytesSync())),
      skip: file.existsSync() ? false : 'no test data here',
    );
  }
}
