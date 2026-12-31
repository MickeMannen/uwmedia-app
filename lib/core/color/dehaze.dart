/// The Dehaze slider of the Color page (owner, 2026-12-30; spec §10.286):
/// the veil of the water between the camera and the subject taken off a
/// corrected photo, by the dark channel prior (He, Sun and Tang 2009, with
/// the guided filter of He, Sun and Tang 2010 in its fast form), written
/// from the papers and tried in `spike/color-fusion` on the owner's
/// photos. It works on the picture after the colour correction and before
/// the sharpening.
///
/// The veil's map is made on a picture [dehazeMapWidth] wide whatever the
/// photo's size (the dark channel over the water's own colour, smoothed
/// along the picture's edges), so a preview and the photo written get the
/// same map; one pass over the photo applies it and a second gives half
/// of the brightness it took back. Pure Dart.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// How wide the picture is that the veil's map is made on.
const dehazeMapWidth = 600;

/// The least share of a pixel's light taken to be its own: the rest is
/// veil. Under this the grain of deep water would be multiplied too far.
const dehazeLeastLight = 0.2;

/// How many times a pixel's colour (its distance from its own grey) may
/// grow at most. The veil taken off multiplies what is left, a faint
/// cast of dark water with it: a night shot lit by a torch turned purple
/// at high strength (owner, 2026-12-31). Up to half strength next to
/// nothing changes by it (1 pixel in 200 of the spike's hazy photos).
const dehazeMostColour = 1.5;

// On the small picture: the dark channel's patch, the guided filter's
// radius and its smoothing.
const _patch = 7;
const _radius = 30;
const _eps = 1e-3;

Float32List _box(Float32List src, int w, int h, int r) {
  final tmp = Float32List(w * h);
  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var sum = 0.0;
    var n = 0;
    for (var x = 0; x <= math.min(r, w - 1); x++) {
      sum += src[row + x];
      n++;
    }
    for (var x = 0; x < w; x++) {
      tmp[row + x] = sum / n;
      final add = x + r + 1;
      final drop = x - r;
      if (add < w) {
        sum += src[row + add];
        n++;
      }
      if (drop >= 0) {
        sum -= src[row + drop];
        n--;
      }
    }
  }
  for (var x = 0; x < w; x++) {
    var sum = 0.0;
    var n = 0;
    for (var y = 0; y <= math.min(r, h - 1); y++) {
      sum += tmp[y * w + x];
      n++;
    }
    for (var y = 0; y < h; y++) {
      out[y * w + x] = sum / n;
      final add = y + r + 1;
      final drop = y - r;
      if (add < h) {
        sum += tmp[add * w + x];
        n++;
      }
      if (drop >= 0) {
        sum -= tmp[drop * w + x];
        n--;
      }
    }
  }
  return out;
}

Float32List _eroded(Float32List src, int w, int h, int size) {
  final r = size ~/ 2;
  final tmp = Float32List(w * h);
  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var low = 2.0;
      for (var k = math.max(0, x - r); k <= math.min(w - 1, x + r); k++) {
        final v = src[y * w + k];
        if (v < low) low = v;
      }
      tmp[y * w + x] = low;
    }
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var low = 2.0;
      for (var k = math.max(0, y - r); k <= math.min(h - 1, y + r); k++) {
        final v = tmp[k * w + x];
        if (v < low) low = v;
      }
      out[y * w + x] = low;
    }
  }
  return out;
}

/// [rgb] (three bytes a pixel, [w] × [h]) with the veil of the water
/// lifted by [strength] (0 to 1; 0 gives [rgb] itself).
Uint8List dehazed(Uint8List rgb, int w, int h, double strength) {
  final omega = strength.clamp(0.0, 1.0);
  if (omega == 0.0 || w < 2 || h < 2) {
    return rgb;
  }
  // The small picture: block means. A picture narrower than
  // [dehazeMapWidth] is its own small picture, the sizes in step.
  final sw = w < dehazeMapWidth ? w : dehazeMapWidth;
  final sh = math.max(1, (h * sw / w).round());
  final patch = math.max(3, (_patch * sw / dehazeMapWidth).round() | 1);
  final radius = math.max(1, (_radius * sw / dehazeMapWidth).round());
  final s = Float32List(sw * sh * 3);
  final counts = Int32List(sw * sh);
  for (var y = 0; y < h; y++) {
    final ty = y * sh ~/ h;
    final sy = ty < sh ? ty : sh - 1;
    for (var x = 0; x < w; x++) {
      final sx = x * sw ~/ w;
      final at = sy * sw + (sx < sw ? sx : sw - 1);
      final from = (y * w + x) * 3;
      s[at * 3] += rgb[from];
      s[at * 3 + 1] += rgb[from + 1];
      s[at * 3 + 2] += rgb[from + 2];
      counts[at]++;
    }
  }
  final n = sw * sh;
  for (var i = 0; i < n; i++) {
    final c = counts[i] * 255.0;
    s[i * 3] /= c;
    s[i * 3 + 1] /= c;
    s[i * 3 + 2] /= c;
  }
  Float32List low(List<double> over) {
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      out[i] = math.min(
        s[i * 3] / over[0],
        math.min(s[i * 3 + 1] / over[1], s[i * 3 + 2] / over[2]),
      );
    }
    return _eroded(out, sw, sh, patch);
  }

  // The water's colour: the mean where the dark channel is highest.
  final first = low([1, 1, 1]);
  final sorted = Float32List.fromList(first)..sort();
  final limit = sorted[(n * 0.999).floor()];
  final water = [0.0, 0.0, 0.0];
  var taken = 0;
  for (var i = 0; i < n; i++) {
    if (first[i] >= limit) {
      for (var c = 0; c < 3; c++) {
        water[c] += s[i * 3 + c];
      }
      taken++;
    }
  }
  for (var c = 0; c < 3; c++) {
    water[c] = math.max(water[c] / taken, 1e-3);
  }
  // The map, and the guided filter's two planes.
  final rough = low(water);
  final guide = Float32List(n);
  final gg = Float32List(n);
  final gr = Float32List(n);
  for (var i = 0; i < n; i++) {
    rough[i] = 1 - omega * rough[i];
    final g = 0.299 * s[i * 3] + 0.587 * s[i * 3 + 1] + 0.114 * s[i * 3 + 2];
    guide[i] = g;
    gg[i] = g * g;
    gr[i] = g * rough[i];
  }
  final meanG = _box(guide, sw, sh, radius);
  final meanR = _box(rough, sw, sh, radius);
  final meanGG = _box(gg, sw, sh, radius);
  final meanGR = _box(gr, sw, sh, radius);
  final a = Float32List(n);
  final b = Float32List(n);
  for (var i = 0; i < n; i++) {
    a[i] =
        (meanGR[i] - meanG[i] * meanR[i]) /
        (meanGG[i] - meanG[i] * meanG[i] + _eps);
    b[i] = meanR[i] - a[i] * meanG[i];
  }
  final ma = _box(a, sw, sh, radius);
  final mb = _box(b, sw, sh, radius);
  // The full picture.
  final out = Uint8List(w * h * 3);
  final wc = [water[0] * 255, water[1] * 255, water[2] * 255];
  var was = 0.0;
  var now = 0.0;
  for (var y = 0; y < h; y++) {
    final fy = math.max(0.0, math.min(sh - 1.0, (y + 0.5) * sh / h - 0.5));
    final y0 = fy.floor();
    final y1 = math.min(sh - 1, y0 + 1);
    final wy = fy - y0;
    for (var x = 0; x < w; x++) {
      final fx = math.max(0.0, math.min(sw - 1.0, (x + 0.5) * sw / w - 0.5));
      final x0 = fx.floor();
      final x1 = math.min(sw - 1, x0 + 1);
      final wx = fx - x0;
      final i00 = y0 * sw + x0;
      final i01 = y0 * sw + x1;
      final i10 = y1 * sw + x0;
      final i11 = y1 * sw + x1;
      final w00 = (1 - wy) * (1 - wx);
      final w01 = (1 - wy) * wx;
      final w10 = wy * (1 - wx);
      final w11 = wy * wx;
      final pa = ma[i00] * w00 + ma[i01] * w01 + ma[i10] * w10 + ma[i11] * w11;
      final pb = mb[i00] * w00 + mb[i01] * w01 + mb[i10] * w10 + mb[i11] * w11;
      final at = (y * w + x) * 3;
      final r = rgb[at];
      final g = rgb[at + 1];
      final bl = rgb[at + 2];
      var t = pa * (0.299 * r + 0.587 * g + 0.114 * bl) / 255 + pb;
      if (t < dehazeLeastLight) t = dehazeLeastLight;
      if (t > 1) t = 1;
      final inv = 1 / t;
      final or = (r - wc[0]) * inv + wc[0];
      final og = (g - wc[1]) * inv + wc[1];
      final ob = (bl - wc[2]) * inv + wc[2];
      // The colour grows with the contrast; past [dehazeMostColour]
      // times it is held there, the brightness going on.
      final keep = t * dehazeMostColour;
      final grey = keep < 1 ? 0.299 * or + 0.587 * og + 0.114 * ob : 0.0;
      for (var c = 0; c < 3; c++) {
        final v = rgb[at + c];
        var o = c == 0 ? or : (c == 1 ? og : ob);
        if (keep < 1) o = grey + (o - grey) * keep;
        if (o < 0) o = 0;
        if (o > 255) o = 255;
        out[at + c] = (o + 0.5).toInt();
        was += v;
        now += o;
      }
    }
  }
  // Half of the lost brightness back, white left where it is.
  was /= w * h * 3 * 255.0;
  now /= w * h * 3 * 255.0;
  if (now > 0 && now < was && was < 1) {
    final gamma = math.log(math.sqrt(was * now)) / math.log(now);
    final table = Uint8List(256);
    for (var i = 0; i < 256; i++) {
      table[i] = (math.pow(i / 255, gamma) * 255 + 0.5).toInt();
    }
    for (var i = 0; i < out.length; i++) {
      out[i] = table[out[i]];
    }
  }
  return out;
}
