/// A camera's RAW file's dates and camera, read by the app's own readers
/// (roadmap v0.3.0 N5; spec §10.192): read only, a RAW file is never
/// written. Most RAW files are built as TIFF is (Sony's ARW, Canon's CR2,
/// Nikon's NEF, Pentax's PEF, DNG, and with a header of their own
/// Olympus' ORF and Panasonic's RW2); Canon's CR3 keeps its TIFF blocks
/// in boxes as an MP4 does, and Fujifilm's RAF has them in the JPEG
/// inside it. The tags come under exiftool's names. No I/O here.
library;

import 'dart:typed_data';

import 'package:uwmedia_app/core/metadata/jpeg_exif.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';

/// The date tags and the camera of the RAW file [bytes] (its start is
/// enough where the file's directories lie there). Empty for a file none
/// of the readers knows.
Map<String, String> readRawDates(Uint8List bytes) {
  try {
    if (_isRaf(bytes)) {
      return _rafDates(bytes);
    }
    if (_isBoxed(bytes)) {
      return _cr3Dates(bytes);
    }
    return readTiffDates(bytes);
  } on Object {
    return const {};
  }
}

/// The camera, the lens and the exposure of the RAW file [bytes]
/// ([cameraTags]; spec §10.195). Empty for a file none of the readers
/// knows.
List<CameraValue> readRawCamera(Uint8List bytes) {
  try {
    if (_isRaf(bytes)) {
      final jpeg = _rafJpeg(bytes);
      return jpeg == null ? const [] : readJpegCamera(jpeg);
    }
    if (_isBoxed(bytes)) {
      return [
        for (final (block, tiff) in _cr3Blocks(bytes))
          ...readTiffCamera(tiff, exifOnly: block == 'CMT2'),
      ];
    }
    final own = readTiffCamera(bytes);
    // What the file's own directories lack, from the camera's JPEG
    // inside it (Panasonic's RW2 keeps the fuller set there).
    try {
      final inside = embeddedJpeg(bytes);
      if (inside != null) {
        final has = {for (final v in own) (v.ifd, v.tag)};
        return [
          ...own,
          for (final v in readJpegCamera(inside))
            if (!has.contains((v.ifd, v.tag))) v,
        ];
      }
    } on Object {
      // The file's own are what there is.
    }
    return own;
  } on Object {
    return const [];
  }
}

const _rafMagic = 'FUJIFILMCCD-RAW';

bool _isRaf(Uint8List bytes) =>
    bytes.length > 92 &&
    String.fromCharCodes(bytes.sublist(0, _rafMagic.length)) == _rafMagic;

// Fujifilm's RAF: the place and the length of the JPEG inside it stand
// at 84 and 88 of its header, and that JPEG carries the EXIF block.
Map<String, String> _rafDates(Uint8List bytes) {
  final jpeg = _rafJpeg(bytes);
  return jpeg == null ? const {} : readJpegDates(jpeg);
}

Uint8List? _rafJpeg(Uint8List bytes) {
  final header = ByteData.sublistView(bytes);
  final at = header.getUint32(84);
  final length = header.getUint32(88);
  if (at <= 0 || at >= bytes.length) {
    return null;
  }
  final end = (at + length).clamp(at, bytes.length);
  return Uint8List.sublistView(bytes, at, end);
}

bool _isBoxed(Uint8List bytes) =>
    bytes.length > 12 && String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp';

// Canon's own box inside `moov`, by its number.
const _canonBox = [
  0x85, 0xC0, 0xB6, 0x87, 0x82, 0x0F, 0x11, 0xE0, //
  0x81, 0x11, 0xF4, 0xCE, 0x46, 0x2B, 0x6A, 0x48,
];

// The boxes of [bytes] between [from] and [until]: each its name and
// where its content lies.
Iterable<(String, int, int)> _boxes(
  Uint8List bytes,
  int from,
  int until,
) sync* {
  final data = ByteData.sublistView(bytes);
  var at = from;
  while (at + 8 <= until) {
    var size = data.getUint32(at);
    final name = String.fromCharCodes(bytes.sublist(at + 4, at + 8));
    var content = at + 8;
    if (size == 1) {
      if (at + 16 > until) {
        return;
      }
      size = data.getUint64(at + 8);
      content = at + 16;
    } else if (size == 0) {
      size = until - at;
    }
    if (size < content - at) {
      return;
    }
    final end = at + size > until ? until : at + size;
    yield (name, content, end);
    at += size;
  }
}

// Canon's CR3: `moov` holds a box of Canon's own with `CMT1` (a TIFF
// block: the camera and the date the file was changed) and `CMT2` (a
// TIFF block whose first directory is the EXIF one: when it was taken).
Map<String, String> _cr3Dates(Uint8List bytes) {
  final out = <String, String>{};
  for (final (block, tiff) in _cr3Blocks(bytes)) {
    try {
      out.addAll(
        block == 'CMT1' ? readTiffDates(tiff) : readExifDirectoryDates(tiff),
      );
    } on Object {
      // A block that cannot be read gives nothing.
    }
  }
  return out;
}

// The two TIFF blocks of Canon's box, each with its name.
Iterable<(String, Uint8List)> _cr3Blocks(Uint8List bytes) sync* {
  for (final (name, from, until) in _boxes(bytes, 0, bytes.length)) {
    if (name != 'moov') {
      continue;
    }
    for (final (inner, start, end) in _boxes(bytes, from, until)) {
      if (inner != 'uuid' || end - start < 16) {
        continue;
      }
      var canon = true;
      for (var i = 0; i < 16; i++) {
        canon = canon && bytes[start + i] == _canonBox[i];
      }
      if (!canon) {
        continue;
      }
      for (final (block, a, b) in _boxes(bytes, start + 16, end)) {
        if (block == 'CMT1' || block == 'CMT2') {
          yield (block, Uint8List.sublistView(bytes, a, b));
        }
      }
    }
  }
}
