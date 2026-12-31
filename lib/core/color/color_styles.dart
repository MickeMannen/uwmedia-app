/// The styles of a photo (spec §10.261): a fixed colour table, a 3D LUT,
/// laid over the colour correction. The correction is worked out from
/// each picture (spec §6) and takes the water's cast away; a style then
/// gives the corrected picture a colour of its own (warmer, bluer,
/// softer, black and white). A fixed table cannot do the correction
/// itself: the cast differs with the depth, the distance and the water.
///
/// Pure Dart: the tables are made here from the styles' formulas, and a
/// picture's pixels are looked up in them with trilinear interpolation.
/// `shaders/color_style.frag` does the same on the graphics card for the
/// previews.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// The points of a style's table along each axis.
const colorStyleSize = 33;

/// The name of "no style".
const colorStyleNone = 'None';

/// One style: its name and its table of [size]³ byte triples, red
/// fastest, then green, then blue (as `ColorEngine.lut3d`).
class ColorStyle {
  ColorStyle(this.name, this.table, {this.size = colorStyleSize})
    : assert(table.length == size * size * size * 3, 'three bytes a point');

  final String name;
  final Uint8List table;
  final int size;

  /// The table as an RGBA picture of [size]² x [size] pixels: the point
  /// (r, g, b) at x = r + b × size, y = g. The preview's shader reads it.
  Uint8List get rgbaStrip {
    final n = size;
    final out = Uint8List(n * n * n * 4);
    for (var b = 0; b < n; b++) {
      for (var g = 0; g < n; g++) {
        for (var r = 0; r < n; r++) {
          final from = ((b * n + g) * n + r) * 3;
          final to = (g * n * n + b * n + r) * 4;
          out[to] = table[from];
          out[to + 1] = table[from + 1];
          out[to + 2] = table[from + 2];
          out[to + 3] = 255;
        }
      }
    }
    return out;
  }
}

/// The bundled styles' names, in the order the page shows them.
const colorStyleNames = [
  'Golden',
  'Tropical',
  'Deep blue',
  'Soft',
  'Film',
  'Black & white',
];

final _made = <String, ColorStyle>{};

/// The bundled style [name]; `null` for [colorStyleNone] and a name that
/// is none of [colorStyleNames]. Made once and kept.
ColorStyle? colorStyleNamed(String? name) {
  if (name == null || !colorStyleNames.contains(name)) {
    return null;
  }
  return _made[name] ??= ColorStyle(name, _tableOf(_formulas[name]!));
}

/// [pixels] (3 bytes a pixel, or 4 with [stride] 4, the fourth kept)
/// looked up in [style]'s table, and mixed with the pixel as it was by
/// [strength] (0 the pixel as it was, 1 the style's whole). A new list.
Uint8List applyColorStyle(
  Uint8List pixels,
  ColorStyle style, {
  double strength = 1.0,
  int stride = 3,
}) {
  final out = Uint8List.fromList(pixels);
  final k = strength.clamp(0.0, 1.0);
  if (k == 0.0) {
    return out;
  }
  final n = style.size;
  final t = style.table;
  final scale = (n - 1) / 255.0;
  final rowG = n * 3;
  final rowB = n * n * 3;
  for (var i = 0; i + 2 < out.length; i += stride) {
    final fr = pixels[i] * scale;
    final fg = pixels[i + 1] * scale;
    final fb = pixels[i + 2] * scale;
    final r0 = math.min(fr.floor(), n - 2);
    final g0 = math.min(fg.floor(), n - 2);
    final b0 = math.min(fb.floor(), n - 2);
    final dr = fr - r0;
    final dg = fg - g0;
    final db = fb - b0;
    final base = b0 * rowB + g0 * rowG + r0 * 3;
    for (var c = 0; c < 3; c++) {
      final p = base + c;
      final c00 = t[p] + (t[p + 3] - t[p]) * dr;
      final c10 = t[p + rowG] + (t[p + rowG + 3] - t[p + rowG]) * dr;
      final c01 = t[p + rowB] + (t[p + rowB + 3] - t[p + rowB]) * dr;
      final c11 =
          t[p + rowB + rowG] +
          (t[p + rowB + rowG + 3] - t[p + rowB + rowG]) * dr;
      final c0 = c00 + (c10 - c00) * dg;
      final c1 = c01 + (c11 - c01) * dg;
      final styled = c0 + (c1 - c0) * db;
      final was = pixels[i + c];
      out[i + c] = (was + (styled - was) * k).round().clamp(0, 255);
    }
  }
  return out;
}

// -- the styles' formulas ----------------------------------------------------

/// A colour as sRGB, each 0 to 1, to the style's colour.
typedef _Formula = List<double> Function(double r, double g, double b);

final Map<String, _Formula> _formulas = {
  // Warmer light: more red, less blue, white kept near white, and a little
  // more colour.
  'Golden': (r, g, b) {
    final lin = [_lin(r) * 1.14, _lin(g) * 1.02, _lin(b) * 0.8];
    final lab = _oklab(lin);
    return _srgbOf(_labToLinear(_chroma(lab, 1.1)));
  },
  // Turquoise water and stronger reef colours: the blues moved towards
  // cyan, the warm hues given more colour.
  'Tropical': (r, g, b) {
    final lab = _oklab([_lin(r), _lin(g), _lin(b)]);
    var (l, c, h) = _lch(lab);
    // Blue (about 0.6 to 0.75 of a turn) towards cyan (0.55).
    final blue = _bump(h, 0.66, 0.12);
    h -= 0.06 * blue;
    final warm = math.max(_bump(h, 0.08, 0.12), _bump(h, 1.08, 0.12));
    c *= 1.0 + 0.3 * warm + 0.12 * blue;
    return _srgbOf(_labToLinear(_fromLch(l, c, h)));
  },
  // Cooler and a little darker: the blue of open water kept.
  'Deep blue': (r, g, b) {
    final lin = [_lin(r) * 0.9, _lin(g) * 0.97, _lin(b) * 1.06];
    var lab = _oklab(lin);
    lab = [math.pow(lab[0].clamp(0.0, 1.0), 1.08).toDouble(), lab[1], lab[2]];
    return _srgbOf(_labToLinear(_chroma(lab, 1.08)));
  },
  // Less contrast and colour: the blacks lifted, the whites lowered.
  'Soft': (r, g, b) {
    final lab = _oklab([_lin(r), _lin(g), _lin(b)]);
    final l = 0.15 + 0.8 * lab[0].clamp(0.0, 1.0);
    return _srgbOf(_labToLinear(_chroma([l, lab[1], lab[2]], 0.82)));
  },
  // A film's split tones: teal in the shadows, warm in the highlights,
  // the blacks lifted a little.
  'Film': (r, g, b) {
    final lab = _oklab([_lin(r), _lin(g), _lin(b)]);
    final l = lab[0].clamp(0.0, 1.0);
    final shadow = (1 - l) * (1 - l);
    final light = l * l;
    final out = [
      0.1 + 0.88 * l,
      lab[1] * 0.9 - 0.035 * shadow + 0.02 * light,
      lab[2] * 0.9 - 0.025 * shadow + 0.05 * light,
    ];
    return _srgbOf(_labToLinear(out));
  },
  // The lightness alone, with a gentle S-curve.
  'Black & white': (r, g, b) {
    final lab = _oklab([_lin(r), _lin(g), _lin(b)]);
    final l = lab[0].clamp(0.0, 1.0);
    final curved = l + 0.25 * (l * l * (3 - 2 * l) - l);
    return _srgbOf(_labToLinear([curved, 0, 0]));
  },
};

Uint8List _tableOf(_Formula formula, {int size = colorStyleSize}) {
  final out = Uint8List(size * size * size * 3);
  var o = 0;
  for (var b = 0; b < size; b++) {
    for (var g = 0; g < size; g++) {
      for (var r = 0; r < size; r++) {
        final v = formula(r / (size - 1), g / (size - 1), b / (size - 1));
        for (var c = 0; c < 3; c++) {
          out[o++] = (v[c].clamp(0.0, 1.0) * 255).round();
        }
      }
    }
  }
  return out;
}

// How near [h] is to [centre] (turns), 1 there and 0 from [width] away.
double _bump(double h, double centre, double width) {
  final d = (h - centre).abs() / width;
  return d >= 1 ? 0 : 0.5 + 0.5 * math.cos(math.pi * d);
}

double _lin(double v) =>
    v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

double _srgb(double v) {
  final x = v.clamp(0.0, 1.0);
  return x <= 0.0031308
      ? x * 12.92
      : 1.055 * math.pow(x, 1 / 2.4).toDouble() - 0.055;
}

List<double> _srgbOf(List<double> lin) => [
  _srgb(lin[0]),
  _srgb(lin[1]),
  _srgb(lin[2]),
];

double _cbrt(double v) =>
    v < 0 ? -math.pow(-v, 1 / 3).toDouble() : math.pow(v, 1 / 3).toDouble();

// Linear sRGB to OKLab (Björn Ottosson's matrices, as the engine's).
List<double> _oklab(List<double> v) {
  final l = _cbrt(
    0.4122214708 * v[0] + 0.5363325363 * v[1] + 0.0514459929 * v[2],
  );
  final m = _cbrt(
    0.2119034982 * v[0] + 0.6806995451 * v[1] + 0.1073969566 * v[2],
  );
  final s = _cbrt(
    0.0883024619 * v[0] + 0.2817188376 * v[1] + 0.6299787005 * v[2],
  );
  return [
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  ];
}

List<double> _labToLinear(List<double> lab) {
  final l = lab[0] + 0.3963377774 * lab[1] + 0.2158037573 * lab[2];
  final m = lab[0] - 0.1055613458 * lab[1] - 0.0638541728 * lab[2];
  final s = lab[0] - 0.0894841775 * lab[1] - 1.2914855480 * lab[2];
  final l3 = l * l * l;
  final m3 = m * m * m;
  final s3 = s * s * s;
  return [
    4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
    -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
    -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3,
  ];
}

// Lightness, chroma and hue in turns (0 to 1).
(double, double, double) _lch(List<double> lab) {
  var h = math.atan2(lab[2], lab[1]) / (2 * math.pi);
  if (h < 0) {
    h += 1;
  }
  return (lab[0], math.sqrt(lab[1] * lab[1] + lab[2] * lab[2]), h);
}

List<double> _fromLch(double l, double c, double h) => [
  l,
  c * math.cos(2 * math.pi * h),
  c * math.sin(2 * math.pi * h),
];

List<double> _chroma(List<double> lab, double factor) => [
  lab[0],
  lab[1] * factor,
  lab[2] * factor,
];
