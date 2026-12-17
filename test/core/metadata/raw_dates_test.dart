// A RAW file's dates and camera by the app's own readers (roadmap v0.3.0
// N5; spec §10.192): each way a RAW file is built, on files made here,
// and each make's own file where the owner's test data has one.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/metadata/raw_dates.dart';

const taken = '2026:12:09 08:56:15';
const changed = '2026:12:10 10:00:00';

// A little-endian TIFF directory of ASCII tags (and one pointer), with
// its values after it; [at] is where the directory lies in the block.
Uint8List _directory(
  int at,
  Map<int, String> ascii, {
  int? pointerTag,
  int pointer = 0,
}) {
  final tags = [...ascii.keys, ?pointerTag]..sort();
  final table = ByteData(2 + tags.length * 12 + 4)
    ..setUint16(0, tags.length, Endian.little);
  final values = BytesBuilder();
  final valuesAt = at + table.lengthInBytes;
  for (final (i, tag) in tags.indexed) {
    final entry = 2 + i * 12;
    table.setUint16(entry, tag, Endian.little);
    if (tag == pointerTag) {
      table
        ..setUint16(entry + 2, 4, Endian.little)
        ..setUint32(entry + 4, 1, Endian.little)
        ..setUint32(entry + 8, pointer, Endian.little);
      continue;
    }
    final text = [...latin1.encode(ascii[tag]!), 0];
    table
      ..setUint16(entry + 2, 2, Endian.little)
      ..setUint32(entry + 4, text.length, Endian.little)
      ..setUint32(entry + 8, valuesAt + values.length, Endian.little);
    values.add(text);
    if (values.length.isOdd) {
      values.addByte(0);
    }
  }
  return Uint8List.fromList([
    ...table.buffer.asUint8List(),
    ...values.toBytes(),
  ]);
}

// A TIFF block: the camera and the date it was changed in its first
// directory, and the EXIF directory with when it was taken. [magic] is
// the two bytes after "II" (42 for TIFF; Olympus and Panasonic have
// their own).
Uint8List tiff({List<int> magic = const [0x2A, 0x00], String? offset}) {
  const exifAt = 512;
  final first = _directory(
    8,
    {0x010F: 'SONY', 0x0110: 'ILCE-6700', 0x0132: changed},
    pointerTag: 0x8769,
    pointer: exifAt,
  );
  final exif = _directory(exifAt, {
    0x9003: taken,
    0x9004: taken,
    0x9011: ?offset,
  });
  final out = Uint8List(exifAt + exif.length)
    ..setAll(0, [0x49, 0x49, ...magic, 8, 0, 0, 0])
    ..setAll(8, first)
    ..setAll(exifAt, exif);
  expect(8 + first.length, lessThan(exifAt));
  return out;
}

// A TIFF block whose first directory is the EXIF one (Canon's CMT2).
Uint8List exifOnly() => Uint8List.fromList([
  0x49, 0x49, 0x2A, 0x00, 8, 0, 0, 0, //
  ..._directory(8, {0x9003: taken, 0x9011: '+08:00'}),
]);

Uint8List box(String name, List<int> content) {
  final size = ByteData(4)..setUint32(0, 8 + content.length);
  return Uint8List.fromList([
    ...size.buffer.asUint8List(),
    ...ascii.encode(name),
    ...content,
  ]);
}

const canonBox = [
  0x85, 0xC0, 0xB6, 0x87, 0x82, 0x0F, 0x11, 0xE0, //
  0x81, 0x11, 0xF4, 0xCE, 0x46, 0x2B, 0x6A, 0x48,
];

void main() {
  const whole = {
    'EXIF:Make': 'SONY',
    'EXIF:Model': 'ILCE-6700',
    'EXIF:ModifyDate': changed,
    'EXIF:DateTimeOriginal': taken,
    'EXIF:CreateDate': taken,
  };

  test('a RAW file built as TIFF is (ARW, CR2, NEF, PEF, DNG)', () {
    expect(readRawDates(tiff()), whole);
    expect(readRawDates(tiff(offset: '+08:00')), {
      ...whole,
      'EXIF:OffsetTimeOriginal': '+08:00',
    });
  });

  test("with a header of its own: Olympus' ORF and Panasonic's RW2", () {
    expect(readRawDates(tiff(magic: [0x52, 0x4F])), whole, reason: 'IIRO');
    expect(readRawDates(tiff(magic: [0x55, 0x00])), whole, reason: 'IIU');
  });

  test("Fujifilm's RAF: from the JPEG inside it", () {
    final block = tiff();
    final app1 = [...ascii.encode('Exif'), 0, 0, ...block];
    final jpeg = [
      0xFF, 0xD8, 0xFF, 0xE1, //
      (app1.length + 2) >> 8, (app1.length + 2) & 0xFF,
      ...app1,
      0xFF, 0xD9,
    ];
    const at = 160;
    final raf = Uint8List(at + jpeg.length + 64)
      ..setAll(0, ascii.encode('FUJIFILMCCD-RAW 0201FF159501X-T3'))
      ..setAll(at, jpeg);
    ByteData.sublistView(raf)
      ..setUint32(84, at)
      ..setUint32(88, jpeg.length);
    expect(readRawDates(raf), whole);
    // A header that points nowhere: nothing, no error.
    ByteData.sublistView(raf).setUint32(84, 0x7FFFFFFF);
    expect(readRawDates(raf), isEmpty);
  });

  test("Canon's CR3: from the two blocks in Canon's box", () {
    final cr3 = Uint8List.fromList([
      ...box('ftyp', ascii.encode('crx \x00\x00\x00\x01crx isom')),
      ...box('moov', [
        ...box('uuid', [
          ...canonBox,
          ...box('CNCV', ascii.encode('CanonCR3_001/00.10.00/00.00.00')),
          ...box('CMT1', tiff()),
          ...box('CMT2', exifOnly()),
        ]),
        ...box('mvhd', List.filled(20, 0)),
      ]),
      ...box('mdat', List.filled(32, 7)),
    ]);
    expect(readRawDates(cr3), {...whole, 'EXIF:OffsetTimeOriginal': '+08:00'});
    // Another maker's box of the same kind is not read.
    final other = Uint8List.fromList(cr3);
    other[other.indexOf(0x85)] = 0x86;
    expect(readRawDates(other), isEmpty);
  });

  test('not a RAW file any reader knows: nothing, no error', () {
    expect(readRawDates(Uint8List.fromList([1, 2, 3, 4])), isEmpty);
    expect(readRawDates(Uint8List(0)), isEmpty);
    expect(readRawDates(Uint8List(200)), isEmpty);
  });

  // One real file of each make (public samples of raw.pixls.us and the
  // owner's Sony files, in the git-ignored test data): what exiftool
  // reads of each, written down here.
  const real = {
    'raw_formats/10.canon.sraw2.cr2': (
      'Canon EOS 5D Mark II',
      '2017:07:20 14:31:40',
    ),
    'raw_formats/Canon_EOS_R6_CRAW_ISO_100_crop_nodual.CR3': (
      'Canon EOS R6',
      '2021:05:12 12:21:21',
    ),
    'raw_formats/compressed_12_bit.NEF': ('NIKON D750', '2017:01:15 21:38:43'),
    'raw_formats/AFXT2720.RAF': ('X-T3', '2018:09:25 16:54:03'),
    'raw_formats/sc000877.orf': ('E-M1', '2016:06:19 14:44:42'),
    'raw_formats/_T012010.RW2': ('DC-GH5', '2017:06:13 16:05:44'),
    'raw_formats/IMGP8550.PEF': ('PENTAX K-1', '2018:03:23 13:21:34'),
    'raw_formats/IMGP8551.DNG': ('PENTAX K-1', '2018:03:23 13:21:45'),
    'raw_study/DSC09702.ARW': ('ILCE-6700', '2026:12:09 08:56:15'),
  };
  for (final MapEntry(key: name, value: (model, date)) in real.entries) {
    final file = File('test_data/$name');
    test('a real ${name.split('.').last.toUpperCase()} file: its camera and '
        'when it was taken', () {
      final tags = readRawDates(file.readAsBytesSync());
      expect(tags['EXIF:Model'], model);
      expect(tags['EXIF:DateTimeOriginal'], date);
    }, skip: file.existsSync() ? false : 'no test data here');
  }
}
