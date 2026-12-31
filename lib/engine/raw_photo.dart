/// A photo's bytes as the app's picture reader takes them (spec
/// §10.172): a JPEG, PNG or HEIC file as it is, a camera's RAW file
/// developed by the system's own decoder where there is one, else the
/// JPEG the camera put inside it. The RAW file is only read.
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/app_paths.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart'
    show EngineException;

/// Develops the RAW file at a path into a picture the app reads (the
/// bytes of a PNG or a JPEG); `null` when it cannot develop this file.
typedef RawDeveloper = Future<Uint8List?> Function(String path);

/// The system's developer of RAW files; `null` where there is none (the
/// camera's own JPEG inside the file is used then). Set once when the
/// app starts ([systemRawDeveloper] on Apple systems); a test sets its
/// own.
RawDeveloper? rawDeveloper;

/// A quicker developer for a preview, at a smaller size; [rawDeveloper]
/// where it is `null` (spec §10.221: LibRaw's at half the size).
RawDeveloper? rawPreviewDeveloper;

/// The quickest developer, for the small pictures of a page of many
/// (the Review page, spec §10.261); [rawPreviewDeveloper] where it is
/// `null` ([systemRawThumb] on Apple systems).
RawDeveloper? rawThumbDeveloper;

/// A picture of more than 8 bits: three 16-bit values a pixel (red,
/// green, blue; sRGB, the whole range), upright.
class DeepImage {
  DeepImage(this.width, this.height, this.rgb)
    : assert(rgb.length == width * height * 3, 'three values a pixel');

  final int width;
  final int height;
  final Uint16List rgb;

  /// The picture at 8 bits, three bytes a pixel.
  Uint8List get bytes {
    final out = Uint8List(rgb.length);
    for (var i = 0; i < out.length; i++) {
      // The nearest level, as a picture rendered at 8 bits has it (cut
      // off instead, the little red there is under water came out half
      // a level darker, and the analysis made much of that).
      out[i] = (rgb[i] * 255 + 32767) ~/ 65535;
    }
    return out;
  }

  /// The window ([x], [y], [width] by [height]) of the picture.
  DeepImage cropped(int x, int y, int width, int height) {
    final kept = Uint16List(width * height * 3);
    for (var row = 0; row < height; row++) {
      final from = ((y + row) * this.width + x) * 3;
      kept.setRange(row * width * 3, (row + 1) * width * 3, rgb, from);
    }
    return DeepImage(width, height, kept);
  }
}

/// Develops the RAW file at a path at more than 8 bits; `null` when it
/// cannot develop this file.
typedef RawDeepDeveloper = Future<DeepImage?> Function(String path);

/// The system's developer of RAW files at more than 8 bits (spec
/// §10.174); `null` where there is none, and the picture is then read at
/// 8 bits ([rawDeveloper]). Not set by the app (owner, 2026-12-15; spec
/// §10.176: 8 bits for now, the 16-bit way kept for later).
RawDeepDeveloper? rawDeepDeveloper;

/// Apple's decoder at 16 bits a channel, through a working file the
/// engine writes the pixels to (too many to hand over in a message).
/// [workDir] makes the working folder (the app's temporary one when not
/// given).
Future<DeepImage?> systemRawDeepDeveloper(
  String path, {
  Directory Function()? workDir,
}) async {
  final work = (workDir ?? () => appTempDir('uwmedia_raw_'))();
  try {
    final file = p.join(work.path, 'pixels.rgba16');
    final size = await _channel.invokeMapMethod<String, Object?>(
      'rawDevelopDeep',
      {'path': path, 'output': file, 'gains': ?await rawBalanceGains(path)},
    );
    final width = size?['width'];
    final height = size?['height'];
    if (width is! int || height is! int) {
      return null;
    }
    final bytes = await File(file).readAsBytes();
    if (bytes.length != width * height * 8) {
      return null;
    }
    // Four values a pixel as the system wrote them: the fourth is left.
    final all = bytes.buffer.asUint16List(
      bytes.offsetInBytes,
      width * height * 4,
    );
    final rgb = Uint16List(width * height * 3);
    var o = 0;
    for (var i = 0; i < all.length; i += 4) {
      rgb[o++] = all[i];
      rgb[o++] = all[i + 1];
      rgb[o++] = all[i + 2];
    }
    return DeepImage(width, height, rgb);
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  } on FileSystemException {
    return null;
  } finally {
    try {
      work.deleteSync(recursive: true);
    } on FileSystemException {
      // The sweep at the next start takes it.
    }
  }
}

/// How a RAW photo was read last, for the run's log: by the system's
/// decoder, or the camera's JPEG.
enum RawSource { developed, cameraJpeg }

const _channel = MethodChannel('uwmedia/media_engine');

/// Apple's decoder (Core Image's RAW filter), through the app's engine:
/// the camera's own white balance, as a PNG (nothing lost on the way to
/// the colour correction).
Future<Uint8List?> systemRawDeveloper(String path) async {
  try {
    return await _channel.invokeMethod<Uint8List>('rawDevelop', {
      'path': path,
      'gains': ?await rawBalanceGains(path),
      'exposure': rawExposure,
    });
  } on PlatformException {
    // A camera the system does not know: the camera's JPEG instead.
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// A reader of a photo, small: its longer side [side] at most, upright;
/// `null` when it cannot read the file.
typedef PhotoThumbReader = Future<RgbImage?> Function(String path, int side);

/// The system's quick reader of small pictures of photos that are not
/// RAW files ([systemPhotoThumb] on Apple systems); `null` elsewhere,
/// where the picture reader decodes the file.
PhotoThumbReader? photoThumbReader;

/// Apple's ImageIO's small picture of the photo at [path], made without
/// decoding the photo whole (owner, 2026-12-23: "the review grid loads
/// slowly on the iphone").
Future<RgbImage?> systemPhotoThumb(String path, int side) async {
  final Map<Object?, Object?>? map;
  try {
    map = await _channel.invokeMapMethod<Object?, Object?>('photoThumb', {
      'path': path,
      'side': side,
    });
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
  if (map == null) {
    return null;
  }
  final width = map['width']! as int;
  final height = map['height']! as int;
  final rgba = map['rgba']! as Uint8List;
  final rgb = Uint8List(width * height * 3);
  for (var i = 0, o = 0; i < rgba.length; i += 4, o += 3) {
    rgb[o] = rgba[i];
    rgb[o + 1] = rgba[i + 1];
    rgb[o + 2] = rgba[i + 2];
  }
  return RgbImage(width, height, rgb);
}

/// The scale of [systemRawThumb]'s development: a camera's 6000 pixels
/// become 750, more than a small picture of 480 needs.
const rawThumbScale = 0.125;

/// [systemRawDeveloper] at [rawThumbScale]: the same colours (its white
/// balance looked at in the same small development, which is the
/// picture itself when the camera's balance is kept), in a part of the
/// time a whole development and its PNG take.
Future<Uint8List?> systemRawThumb(String path) async {
  try {
    final looked = await _channel.invokeMethod<Uint8List>('rawDevelop', {
      'path': path,
      'scale': rawThumbScale,
    });
    if (looked == null) {
      return null;
    }
    final gains = rawBalance ? await balanceGainsOfPicture(looked) : null;
    if (gains == null && !rawExposure) {
      return looked;
    }
    return await _channel.invokeMethod<Uint8List>('rawDevelop', {
      'path': path,
      'scale': rawThumbScale,
      'gains': ?gains,
      'exposure': rawExposure,
    });
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// [files] with one picture of each RAW + JPEG pair ([rawPairsSettled]):
/// the RAW file where this system develops RAW data, the JPEG elsewhere.
({List<String> files, List<(String, String)> left}) settledPairs(
  List<String> files,
) => rawPairsSettled(files, developed: rawDeveloper != null);

/// What a run says of a file left out for its pair (owner, 2026-12-18:
/// "not used and xx used"; spec §10.182).
String pairLeftMessage((String, String) left) =>
    '${p.basename(left.$1)}: not used, ${p.basename(left.$2)} used';

/// What a page says under its source when RAW + JPEG pairs are among the
/// files (owner, 2026-12-16: "i cant see that it is the raw that is
/// processed", then the wording; spec §10.200): ". 2 RAW + JPEG pairs
/// detected, RAW is used", or JPEG where the RAW data is not developed. Empty
/// without a pair.
String pairsTakenText(List<(String, String)> left) {
  if (left.isEmpty) {
    return '';
  }
  final taken = isRawPath(left.first.$2) ? 'RAW' : 'JPEG';
  return left.length == 1
      ? '. RAW + JPEG pair detected, $taken is used'
      : '. ${left.length} RAW + JPEG pairs detected, $taken is used';
}

/// Whether a RAW file's white balance is the colour engine's own, set
/// in the development (spec §10.175), and not the camera's. On unless a
/// study wants the camera's.
bool rawBalance = true;

/// Whether a RAW file's exposure is set in the development, on the RAW
/// data, so that the brightest of the picture lies just under white
/// (spec §10.188): highlights the camera's exposure lost come back, and
/// a dark picture is lifted before it is made 8 bits. Off until the
/// owner has judged the sheets (2026-12-16).
bool rawExposure = false;

/// A balance within this of the camera's is left as the camera had it.
const rawBalanceLeast = 0.01;

/// The red, green and blue gains the colour engine's balance asks of
/// the RAW file at [path], green being 1: the file is developed small
/// with the camera's white balance and looked at as the engine looks at
/// any picture (its grey-world step, with the engine's own defaults, so
/// that the development does not depend on the profile chosen). `null`
/// when [rawBalance] is off, the camera's balance is the engine's
/// already, or the file cannot be developed.
Future<List<double>?> rawBalanceGains(String path) async {
  if (!rawBalance) {
    return null;
  }
  try {
    final small = await _channel.invokeMethod<Uint8List>('rawDevelop', {
      'path': path,
      'scale': 0.125,
    });
    return small == null ? null : await balanceGainsOfPicture(small);
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// The gains the colour engine's balance asks of the picture [encoded]
/// (a small development with the camera's white balance), as
/// [balanceGainsOf] gives them.
Future<List<double>?> balanceGainsOfPicture(Uint8List encoded) async {
  final codec = await ui.instantiateImageCodec(encoded);
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  final rgba = (await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  ))!.buffer.asUint8List();
  final (width, height) = (image.width, image.height);
  image.dispose();
  final rgb = Uint8List(width * height * 3);
  var o = 0;
  for (var i = 0; i < rgba.length; i += 4) {
    rgb[o++] = rgba[i];
    rgb[o++] = rgba[i + 1];
    rgb[o++] = rgba[i + 2];
  }
  return balanceGainsOf(
    ColorEngine(ColorProfile.fromMap(const {}))
        .analyze(RgbImage(width, height, rgb))
        .gw,
  );
}

/// The gains of [rawBalanceGains] from the engine's balance [gw]: each
/// against green's; `null` when all are within [rawBalanceLeast] of 1,
/// or the balance is no number to go by.
List<double>? balanceGainsOf((double, double, double) gw) {
  final (r, g, b) = gw;
  if (!(r > 0 && g > 0 && b > 0) || !r.isFinite || !g.isFinite || !b.isFinite) {
    return null;
  }
  final gains = [r / g, 1.0, b / g];
  return gains.every((gain) => (gain - 1).abs() < rawBalanceLeast)
      ? null
      : gains;
}

/// The bytes of the photo at [path] for the picture reader, and for a
/// RAW file how it was read. Throws an [EngineException] for a RAW file
/// that neither the system develops nor carries a JPEG. With [preview]
/// a RAW file may be developed smaller ([rawPreviewDeveloper]).
///
/// With [thumb] it may be developed smaller still ([rawThumbDeveloper]).
Future<(Uint8List bytes, RawSource? raw)> readPhoto(
  String path, {
  bool preview = false,
  bool thumb = false,
}) async {
  if (!isRawPath(path)) {
    return (await File(path).readAsBytes(), null);
  }
  final developer = rawDeveloper == null
      ? null
      : (thumb ? rawThumbDeveloper : null) ??
            (preview || thumb ? rawPreviewDeveloper : null) ??
            rawDeveloper;
  final developed = await developer?.call(path);
  if (developed != null) {
    return (developed, RawSource.developed);
  }
  final jpeg = embeddedJpeg(await File(path).readAsBytes());
  if (jpeg == null) {
    throw EngineException(
      'The RAW file ${p.basename(path)} cannot be read on this system',
    );
  }
  return (jpeg, RawSource.cameraJpeg);
}

/// [readPhoto]'s bytes alone.
Future<Uint8List> photoBytes(
  String path, {
  bool preview = false,
  bool thumb = false,
}) async => (await readPhoto(path, preview: preview, thumb: thumb)).$1;

/// What a run says of a RAW file read as the camera's JPEG.
const cameraJpegNote =
    "the camera's JPEG inside the RAW file was used (this system has "
    'nothing to develop the RAW data with)';
String cameraJpegMessage(String name) => '$name: $cameraJpegNote';
