/// Cameras' RAW files (roadmap v0.3.0 N; spec §10.172): which files are
/// RAW, and the JPEG the camera put inside one, for a system that has
/// nothing to develop the RAW data with. No I/O here.
library;

import 'dart:typed_data';

/// The endings of the RAW files the app takes as photos: Sony, Canon,
/// Nikon, Fujifilm, Olympus/OM System, Panasonic, Pentax, and DNG (Apple
/// ProRAW, Adobe, DJI, Leica).
const rawExtensions = {
  '.arw',
  '.cr2',
  '.cr3',
  '.nef',
  '.nrw',
  '.raf',
  '.orf',
  '.rw2',
  '.pef',
  '.dng',
};

/// Whether [path] is a camera's RAW file, by its ending.
bool isRawPath(String path) {
  final dot = path.lastIndexOf('.');
  return dot >= 0 && rawExtensions.contains(path.substring(dot).toLowerCase());
}

const _pairedPictures = {'.jpg', '.jpeg', '.heic', '.heif'};

/// [files] with one picture of each RAW + JPEG pair (spec §10.182): a
/// camera set to save both writes two files of one name into one folder,
/// and a run takes one of them. Where the RAW data is [developed] the
/// RAW file is kept (owner, 2026-12-15: "RAW will give a better final
/// photo"); elsewhere the camera's finished picture is, as it is better
/// than the smaller JPEG inside the RAW file. `left` holds what was
/// left out, each with the file taken in its place. The order is kept.
({List<String> files, List<(String, String)> left}) rawPairsSettled(
  List<String> files, {
  required bool developed,
}) {
  String stem(String path) {
    final dot = path.lastIndexOf('.');
    final slash = path.lastIndexOf(RegExp(r'[/\\]'));
    return (dot > slash ? path.substring(0, dot) : path).toLowerCase();
  }

  String ending(String path) {
    final dot = path.lastIndexOf('.');
    return dot < 0 ? '' : path.substring(dot).toLowerCase();
  }

  final raws = <String, String>{};
  final pictures = <String, String>{};
  for (final file in files) {
    if (isRawPath(file)) {
      raws.putIfAbsent(stem(file), () => file);
    } else if (_pairedPictures.contains(ending(file))) {
      pictures.putIfAbsent(stem(file), () => file);
    }
  }
  final kept = <String>[];
  final left = <(String, String)>[];
  for (final file in files) {
    final key = stem(file);
    final raw = raws[key];
    final picture = pictures[key];
    if (raw != null && picture != null) {
      if (developed && file == picture) {
        left.add((file, raw));
        continue;
      }
      if (!developed && file == raw) {
        left.add((file, picture));
        continue;
      }
    }
    kept.add(file);
  }
  return (files: kept, left: left);
}

/// The setting that says whose white balance a RAW file is developed
/// with (spec §10.180): [rawBalanceCamera] for the camera's, anything
/// else (and nothing) for the app's own.
const rawBalanceKey = 'raw_white_balance';
const rawBalanceCamera = 'camera';

/// Whether a RAW file is developed with the app's own white balance
/// with [settings]: yes unless the camera's is chosen.
bool rawBalanceIn(Map<String, Object?> settings) =>
    settings[rawBalanceKey] != rawBalanceCamera;

/// What the Settings page says of the choice.
const rawBalanceHint =
    'The white balance a RAW photo is developed with, before the colour '
    'correction.';
const rawBalanceMore =
    "The app's own balance is worked out from the picture, as the colour "
    'correction does it, and is set on the RAW data: under water it '
    "asks for more blue and less red than a camera's balance does, and "
    'the colour correction then has less to put right. "The camera\'s" '
    'develops the photo with the balance the camera chose when the '
    'photo was taken, as the JPEG beside it has.';

const _subIfds = 0x014a;
const _compression = 0x0103;
const _stripOffsets = 0x0111;
const _stripByteCounts = 0x0117;
const _jpegStart = 0x0201;
const _jpegLength = 0x0202;
// Panasonic's own tag for the camera's JPEG in a RW2.
const _panasonicJpeg = 0x002e;

bool _isJpeg(Uint8List bytes, int at, int length) =>
    at >= 0 &&
    length > 4 &&
    at + length <= bytes.length &&
    bytes[at] == 0xFF &&
    bytes[at + 1] == 0xD8;

/// The largest JPEG the camera put inside the RAW file [raw]: what the
/// camera would have saved as its own JPEG, full size in some makes and
/// smaller in others. `null` when none is found (a file that is not
/// built as TIFF is, such as Canon's CR3, or one without a JPEG).
Uint8List? embeddedJpeg(Uint8List raw) {
  if (raw.length < 16) {
    return null;
  }
  // Fujifilm's RAF says where its JPEG is in its header.
  if (String.fromCharCodes(raw.sublist(0, 8)) == 'FUJIFILM' &&
      raw.length > 92) {
    final head = ByteData.sublistView(raw);
    final at = head.getUint32(84);
    final length = head.getUint32(88);
    return _isJpeg(raw, at, length)
        ? Uint8List.sublistView(raw, at, at + length)
        : null;
  }
  final Endian endian;
  if (raw[0] == 0x49 && raw[1] == 0x49) {
    endian = Endian.little;
  } else if (raw[0] == 0x4D && raw[1] == 0x4D) {
    endian = Endian.big;
  } else {
    return null;
  }
  final data = ByteData.sublistView(raw);
  (int, int)? best;
  void offer(int at, int length) {
    if (_isJpeg(raw, at, length) && (best == null || length > best!.$2)) {
      best = (at, length);
    }
  }

  final seen = <int>{};
  void walk(int ifd) {
    var at = ifd;
    // The folders of one chain, each with what it points to.
    while (at > 0 && at + 2 <= raw.length && seen.add(at)) {
      final count = data.getUint16(at, endian);
      if (at + 2 + count * 12 + 4 > raw.length) {
        return;
      }
      int? jpegAt;
      int? jpegLength;
      int? compression;
      int? stripAt;
      int? stripLength;
      for (var i = 0; i < count; i++) {
        final entry = at + 2 + i * 12;
        final tag = data.getUint16(entry, endian);
        final type = data.getUint16(entry + 2, endian);
        final values = data.getUint32(entry + 4, endian);
        int value() => type == 3
            ? data.getUint16(entry + 8, endian)
            : data.getUint32(entry + 8, endian);
        switch (tag) {
          case _jpegStart:
            jpegAt = value();
          case _jpegLength:
            jpegLength = value();
          case _compression:
            compression = value();
          case _stripOffsets when values == 1:
            stripAt = value();
          case _stripByteCounts when values == 1:
            stripLength = value();
          case _panasonicJpeg:
            offer(data.getUint32(entry + 8, endian), values);
          case _subIfds:
            if (values == 1) {
              walk(data.getUint32(entry + 8, endian));
            } else {
              final list = data.getUint32(entry + 8, endian);
              for (
                var n = 0;
                n < values && list + n * 4 + 4 <= raw.length;
                n++
              ) {
                walk(data.getUint32(list + n * 4, endian));
              }
            }
        }
      }
      if (jpegAt != null && jpegLength != null) {
        offer(jpegAt, jpegLength);
      }
      // A picture stored as one JPEG strip (DNG's previews).
      if ((compression == 6 || compression == 7) &&
          stripAt != null &&
          stripLength != null) {
        offer(stripAt, stripLength);
      }
      at = data.getUint32(at + 2 + count * 12, endian);
    }
  }

  walk(data.getUint32(4, endian));
  final found = best;
  return found == null
      ? null
      : Uint8List.sublistView(raw, found.$1, found.$1 + found.$2);
}
