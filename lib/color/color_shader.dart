/// The colour correction of the live previews on the graphics card (spec
/// §6): the fragment shaders `shaders/color_correct.frag` and
/// `shaders/unsharp.frag` doing what [ColorEngine.applyFilter] does, to
/// within a level or two. The analysis of the frame stays in Dart; the
/// videos and photos written are still the engine's own.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_styles.dart';
import 'package:uwmedia_app/core/color/dehaze.dart';

const colorCorrectShaderAsset = 'shaders/color_correct.frag';
const unsharpShaderAsset = 'shaders/unsharp.frag';
const colorStyleShaderAsset = 'shaders/color_style.frag';

class ColorShader {
  ColorShader._(this._correct, this._unsharp, this._style);

  final ui.FragmentProgram _correct;
  final ui.FragmentProgram _unsharp;
  final ui.FragmentProgram _style;

  // The styles' tables as pictures, made once each.
  static final _tables = <String, Future<ui.Image>>{};

  static Future<ColorShader?>? _loaded;

  /// The shaders, loaded once; `null` where they cannot be (the previews
  /// then correct with the engine).
  static Future<ColorShader?> load() => _loaded ??= () async {
    try {
      return ColorShader._(
        await ui.FragmentProgram.fromAsset(colorCorrectShaderAsset),
        await ui.FragmentProgram.fromAsset(unsharpShaderAsset),
        await ui.FragmentProgram.fromAsset(colorStyleShaderAsset),
      );
    } on Object {
      return null;
    }
  }();

  /// [source] corrected by [filter] with [profile], then dehazed and
  /// sharpened when the profile asks for it. The dehazing is the engine's
  /// own, off this thread (spec §10.286): its map is of the whole
  /// picture, which a shader does not have. The caller disposes of the
  /// result.
  Future<ui.Image> apply(
    ui.Image source,
    ColorProfile profile,
    Float32List filter,
  ) async {
    // The numbers the engine works them out to, as 32-bit floats.
    final derived = Float32List(3);
    derived[0] = 1.0 - profile.darkness;
    derived[0] = filter[9] * derived[0];
    if (profile.adjustBrightness != 0.0) {
      // The Color page's brightness on top (spec §10.275), as the engine.
      final factor = Float32List(1)..[0] = profile.adjustExposureFactor;
      derived[0] = derived[0] * factor[0];
    }
    derived[1] = profile.bhFallback;
    derived[1] = derived[1] - filter[10];
    derived[2] = profile.cifval;
    final width = source.width.toDouble();
    final height = source.height.toDouble();
    final correct = _correct.fragmentShader()
      ..setFloat(0, width)
      ..setFloat(1, height);
    for (var i = 0; i < 8; i++) {
      // The colour factors, the black point and the grey world.
      correct.setFloat(2 + i, filter[i]);
    }
    correct
      ..setFloat(10, filter[8])
      ..setFloat(11, derived[0])
      ..setFloat(12, derived[1])
      ..setFloat(13, derived[2])
      ..setFloat(14, profile.vibrance)
      ..setFloat(15, profile.contrast)
      ..setFloat(16, profile.bhFallback)
      ..setFloat(17, profile.adjustContrastCurve)
      ..setImageSampler(0, source);
    var corrected = _drawn(correct, source.width, source.height);
    correct.dispose();
    if (profile.photoDehaze > 0.0) {
      final clear = await _dehazed(corrected, profile.photoDehaze);
      corrected.dispose();
      corrected = clear;
    }
    if (profile.photoSharpness <= 0.0) {
      return corrected;
    }
    final kernel = fixedGaussianKernel(7, 1.0);
    final unsharp = _unsharp.fragmentShader()
      ..setFloat(0, width)
      ..setFloat(1, height)
      ..setFloat(2, kernel[3] / 256.0)
      ..setFloat(3, kernel[2] / 256.0)
      ..setFloat(4, kernel[1] / 256.0)
      ..setFloat(5, kernel[0] / 256.0)
      ..setFloat(6, profile.photoSharpness)
      ..setImageSampler(0, corrected);
    try {
      return _drawn(unsharp, source.width, source.height);
    } finally {
      unsharp.dispose();
      corrected.dispose();
    }
  }

  /// [source] with [style] laid over it by [strength] (spec §10.261),
  /// as `applyColorStyle` does. The caller disposes of the result.
  Future<ui.Image> applyStyle(
    ui.Image source,
    ColorStyle style,
    double strength,
  ) async {
    final ui.Image table;
    try {
      table = await (_tables[style.name] ??= _tableImage(style));
    } on Object {
      // Made again the next time.
      _tables.remove(style.name)?.ignore();
      rethrow;
    }
    final shader = _style.fragmentShader()
      ..setFloat(0, source.width.toDouble())
      ..setFloat(1, source.height.toDouble())
      ..setFloat(2, style.size.toDouble())
      ..setFloat(3, strength.clamp(0.0, 1.0))
      ..setImageSampler(0, source)
      ..setImageSampler(1, table);
    try {
      return _drawn(shader, source.width, source.height);
    } finally {
      shader.dispose();
    }
  }

  // [image] dehazed by [strength], as `dehazed` does it.
  static Future<ui.Image> _dehazed(ui.Image image, double strength) async {
    final (width, height) = (image.width, image.height);
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) {
      return image.clone();
    }
    final rgba = data.buffer.asUint8List();
    final clear = await Isolate.run(() {
      final rgb = Uint8List(width * height * 3);
      for (var i = 0, o = 0; o < rgb.length; i += 4, o += 3) {
        rgb[o] = rgba[i];
        rgb[o + 1] = rgba[i + 1];
        rgb[o + 2] = rgba[i + 2];
      }
      final made = dehazed(rgb, width, height, strength);
      final out = Uint8List(width * height * 4);
      for (var i = 0, o = 0; o < made.length; i += 4, o += 3) {
        out[i] = made[o];
        out[i + 1] = made[o + 1];
        out[i + 2] = made[o + 2];
        out[i + 3] = 255;
      }
      return out;
    });
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      clear,
      width,
      height,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }

  static Future<ui.Image> _tableImage(ColorStyle style) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      style.rgbaStrip,
      style.size * style.size,
      style.size,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }

  static ui.Image _drawn(ui.FragmentShader shader, int width, int height) {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..shader = shader,
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(width, height);
    } finally {
      picture.dispose();
    }
  }
}
