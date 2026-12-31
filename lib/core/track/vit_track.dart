/// The steps around OpenCV's VitTrack network (spec §10.267, §10.283):
/// the cut-out around the box, its resize into the network's planes, and
/// the box read from the network's answer. Line for line OpenCV's
/// `tracker_vit.cpp`, as `spike/android-follow/vittrack_ort.py` and
/// Android's `VitTracker.kt` have them; this is the copy the computers
/// without a tracker of their own use (Windows, Linux). No I/O and no
/// network here: the three maps come from whoever runs the model.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// The side of the template the network takes, in pixels.
const vitTemplateSide = 128;

/// The side of the search area the network takes, in pixels.
const vitSearchSide = 256;

/// The side of the network's score, size and offset maps.
const vitMapSide = 16;

/// Under this score the subject is lost and the box kept (OpenCV's).
const vitLost = 0.2;

/// A box in whole pixels of the frame, from its top left.
typedef VitBox = ({int x, int y, int width, int height});

// The planes as OpenCV makes them from its blue-first frames, each less
// the mean over the spread (of 255). OpenCV swaps nothing, so its first
// mean (0.485, ImageNet's red) goes to blue: kept, as the tracker was
// made and checked so.
const _mean = [0.485 * 255, 0.456 * 255, 0.406 * 255];
const _spread = [0.229 * 255, 0.224 * 255, 0.225 * 255];

/// The 16 x 16 Hann window over the score map (centred).
final Float32List vitHann = () {
  final one = [
    for (var i = 0; i < vitMapSide; i++)
      0.5 * (1 - math.cos(2 * math.pi / (vitMapSide + 1) * (i + 1))),
  ];
  final window = Float32List(vitMapSide * vitMapSide);
  for (var y = 0; y < vitMapSide; y++) {
    for (var x = 0; x < vitMapSide; x++) {
      window[y * vitMapSide + x] = one[y] * one[x];
    }
  }
  return window;
}();

/// The square cut-out around [box] of the frame [rgb] ([width] by
/// [height], three bytes a pixel): the root of the box's area times
/// [factor] on a side (2 for the template, 4 for the search area), black
/// outside the picture. OpenCV leaves the last column and row black
/// where the cut-out runs past them.
({Uint8List rgb, int size}) vitCrop(
  Uint8List rgb,
  int width,
  int height,
  VitBox box,
  int factor,
) {
  final size = (math.sqrt(box.width * box.height) * factor).ceil();
  // Kotlin's and C's division, towards zero.
  final x1 = box.x + (box.width - size) ~/ 2;
  final y1 = box.y + (box.height - size) ~/ 2;
  final out = Uint8List(size * size * 3);
  final sx0 = math.max(0, x1);
  final sy0 = math.max(0, y1);
  final sx1 = x1 + size > width - 1
      ? math.min(x1 + size, width - 1)
      : x1 + size;
  final sy1 = y1 + size > height - 1
      ? math.min(y1 + size, height - 1)
      : y1 + size;
  if (sx1 > sx0) {
    final count = (sx1 - sx0) * 3;
    for (var sy = sy0; sy < sy1; sy++) {
      final from = (sy * width + sx0) * 3;
      out.setRange(
        ((sy - y1) * size + (sx0 - x1)) * 3,
        ((sy - y1) * size + (sx0 - x1)) * 3 + count,
        rgb,
        from,
      );
    }
  }
  return (rgb: out, size: size);
}

/// [image] ([size] square, RGB) resized to [side] by bilinear with
/// OpenCV's pixel centres, as the network's planes: blue, green, red,
/// each less its mean over its spread.
Float32List vitBlob(Uint8List image, int size, int side) {
  final out = Float32List(3 * side * side);
  final scale = size / side;
  final i0 = Int32List(side);
  final i1 = Int32List(side);
  final f = Float32List(side);
  for (var o = 0; o < side; o++) {
    final s = math.min(math.max((o + 0.5) * scale - 0.5, 0.0), size - 1.0);
    i0[o] = s.toInt();
    i1[o] = math.min(i0[o] + 1, size - 1);
    f[o] = s - i0[o];
  }
  final plane = side * side;
  for (var oy = 0; oy < side; oy++) {
    final r0 = i0[oy] * size;
    final r1 = i1[oy] * size;
    final fy = f[oy];
    for (var ox = 0; ox < side; ox++) {
      final c0 = i0[ox];
      final c1 = i1[ox];
      final fx = f[ox];
      final at = oy * side + ox;
      for (var c = 0; c < 3; c++) {
        // Plane c is blue, green, red: RGB's 2, 1, 0.
        final k = 2 - c;
        final a = image[(r0 + c0) * 3 + k];
        final b = image[(r0 + c1) * 3 + k];
        final d = image[(r1 + c0) * 3 + k];
        final e = image[(r1 + c1) * 3 + k];
        final top = a + (b - a) * fx;
        final bottom = d + (e - d) * fx;
        out[c * plane + at] =
            (top + (bottom - top) * fy - _mean[c]) / _spread[c];
      }
    }
  }
  return out;
}

/// The box kept inside the picture, at least [margin] pixels of it.
VitBox vitClip(VitBox box, int width, int height, {int margin = 10}) {
  final mx = math.min(margin, width);
  final my = math.min(margin, height);
  final x1 = math.min(math.max(0, box.x), width - mx);
  final y1 = math.min(math.max(0, box.y), height - my);
  final x2 = math.min(math.max(mx, box.x + box.width), width);
  final y2 = math.min(math.max(my, box.y + box.height), height);
  return (
    x: x1,
    y: y1,
    width: math.max(mx, x2 - x1),
    height: math.max(my, y2 - y1),
  );
}

/// What the network's answer says of the frame: the score at the highest
/// point of [conf] times the Hann window, and the box there, read from
/// [sizes] and [offsets] (two maps each, width then height, x then y)
/// for a search area cut around [last] with the side [size]. The box is
/// `null` when the score is under [vitLost]: the subject is lost, and
/// the caller keeps [last].
({double score, VitBox? box}) vitRead({
  required Float32List conf,
  required Float32List sizes,
  required Float32List offsets,
  required VitBox last,
  required int size,
  required int width,
  required int height,
}) {
  const cells = vitMapSide * vitMapSide;
  var best = 0;
  var bestValue = double.negativeInfinity;
  for (var i = 0; i < cells; i++) {
    final v = conf[i] * vitHann[i];
    if (v > bestValue) {
      bestValue = v;
      best = i;
    }
  }
  if (bestValue < vitLost) {
    return (score: bestValue, box: null);
  }
  final x = best % vitMapSide;
  final y = best ~/ vitMapSide;
  final cx = (x + offsets[best]) / vitMapSide;
  final cy = (y + offsets[cells + best]) / vitMapSide;
  final w = sizes[best];
  final h = sizes[cells + best];
  final x0 = last.x + (last.width - size) ~/ 2;
  final y0 = last.y + (last.height - size) ~/ 2;
  return (
    score: bestValue,
    box: vitClip(
      (
        x: ((cx - w / 2) * size + x0).floor(),
        y: ((cy - h / 2) * size + y0).floor(),
        width: (w * size).floor(),
        height: (h * size).floor(),
      ),
      width,
      height,
    ),
  );
}
