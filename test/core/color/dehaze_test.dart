// The Dehaze slider's step (lib/core/color/dehaze.dart, spec §10.286).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/color_adjust.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/dehaze.dart';

// A scene of coloured squares with dark and light in each, as sharp as
// the camera would have it close by.
Uint8List _scene(int w, int h) {
  final random = math.Random(4);
  final cells = [
    for (var i = 0; i < 64; i++)
      [random.nextInt(256), random.nextInt(256), random.nextInt(256)],
  ];
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final cell = cells[(y * 8 ~/ h) * 8 + x * 8 ~/ w];
      // A dark line through every square: each has its dark channel.
      final dark = (x * 8 % w) * 8 < w;
      for (var c = 0; c < 3; c++) {
        out[(y * w + x) * 3 + c] = dark ? cell[c] ~/ 8 : cell[c];
      }
    }
  }
  return out;
}

// [scene] seen through water: this much of its own light left, the rest
// the water's colour.
Uint8List _veiled(Uint8List scene, double light, List<int> water) {
  final out = Uint8List(scene.length);
  for (var i = 0; i < scene.length; i++) {
    out[i] = (scene[i] * light + water[i % 3] * (1 - light)).round();
  }
  return out;
}

double _spread(Uint8List rgb) {
  var sum = 0.0;
  var squares = 0.0;
  for (final v in rgb) {
    sum += v;
    squares += v * v;
  }
  final mean = sum / rgb.length;
  return math.sqrt(squares / rgb.length - mean * mean);
}

double _apart(Uint8List a, Uint8List b) {
  var sum = 0;
  for (var i = 0; i < a.length; i++) {
    sum += (a[i] - b[i]).abs();
  }
  return sum / a.length;
}

void main() {
  const water = [70, 120, 150];

  test('no strength: the picture itself', () {
    final scene = _scene(300, 200);
    expect(identical(dehazed(scene, 300, 200, 0), scene), isTrue);
    expect(identical(dehazed(scene, 300, 200, -1), scene), isTrue);
  });

  test('a veiled picture gets its contrast back, more with more strength, '
      'and is not written over', () {
    for (final (w, h) in [(300, 200), (1500, 1000)]) {
      final scene = _scene(w, h);
      final veiled = _veiled(scene, 0.5, water);
      final kept = Uint8List.fromList(veiled);
      final half = dehazed(veiled, w, h, 0.5);
      final most = dehazed(veiled, w, h, 0.9);
      expect(veiled, kept);
      expect(half.length, veiled.length);
      final (was, mid, far) = (_spread(veiled), _spread(half), _spread(most));
      expect(mid, greaterThan(was * 1.15), reason: '$w x $h at 0.5');
      expect(far, greaterThan(mid * 1.1), reason: '$w x $h at 0.9');
      // Nearer the scene without the water than the veiled one was.
      expect(
        _apart(most, scene),
        lessThan(_apart(veiled, scene)),
        reason: '$w x $h',
      );
    }
  });

  test('a faint cast in dim water does not grow without end (owner, '
      '2026-12-31: a night shot turned purple): the colour at most '
      'dehazeMostColour times as far from grey', () {
    // A bright grey veil over most of the picture, and a dim part with a
    // slight purple cast (less green than red and blue).
    const w = 600;
    const h = 400;
    final picture = Uint8List(w * h * 3);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final at = (y * w + x) * 3;
        if (x < 300) {
          picture.setRange(at, at + 3, const [200, 200, 200]);
        } else {
          picture.setRange(at, at + 3, const [120, 110, 120]);
        }
      }
    }
    final out = dehazed(picture, w, h, 1);
    // Well inside the dim part.
    final at = (200 * w + 500) * 3;
    final (r, g, b) = (out[at], out[at + 1], out[at + 2]);
    // Darker than it was: the veil was taken off.
    expect(g, lessThan(100));
    // 10 levels of cast before. Held at 1.5 times, and the brightness
    // given back stretching it once more: 25. Not held it is 5 times
    // (the least light is a fifth), the green gone to black: 38.
    printOnFailure('$r $g $b');
    expect((r + b) / 2 - g, inInclusiveRange(1, 30));
  });

  test('a picture with no veil stays as it is: something dark in every '
      'patch of it', () {
    // Stripes three wide, every other one black, as wide as the map.
    const w = dehazeMapWidth;
    const h = 400;
    final scene = _scene(w, h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (x ~/ 3 % 2 == 0) {
          scene.fillRange((y * w + x) * 3, (y * w + x) * 3 + 3, 0);
        }
      }
    }
    expect(_apart(dehazed(scene, w, h, 0.8), scene), lessThan(0.5));
  });

  test('the map is of the picture, not of its size: a small picture and '
      'the same one large come out alike', () {
    final small = dehazed(_veiled(_scene(600, 400), 0.5, water), 600, 400, 0.6);
    final large = dehazed(
      _veiled(_scene(1800, 1200), 0.5, water),
      1800,
      1200,
      0.6,
    );
    // The large one's every third pixel beside the small one's.
    var sum = 0;
    for (var y = 0; y < 400; y++) {
      for (var x = 0; x < 600; x++) {
        for (var c = 0; c < 3; c++) {
          sum +=
              (small[(y * 600 + x) * 3 + c] -
                      large[((y * 3 + 1) * 1800 + x * 3 + 1) * 3 + c])
                  .abs();
        }
      }
    }
    expect(sum / small.length, lessThan(4));
  });

  test('the smallest pictures: no error', () {
    for (final (w, h) in [(1, 1), (2, 2), (5, 3), (40, 1), (64, 48)]) {
      final rgb = Uint8List(w * h * 3)..fillRange(0, w * h * 3, 90);
      expect(dehazed(rgb, w, h, 0.7).length, rgb.length, reason: '$w x $h');
    }
  });

  test('a profile: Dehaze is 0 to 1, a photo\'s last step but one, and '
      'gone with the other adjustments', () {
    ColorProfile of(ColorAdjust adjust) => ColorProfile.fromMap(
      adjust.onto(const <String, Object?>{}).cast<String, dynamic>(),
    );
    final plain = of(ColorAdjust.none);
    final clear = of(const ColorAdjust(dehaze: 0.6));
    expect(plain.photoDehaze, 0.0);
    expect(plain.adjusted, isFalse);
    expect(clear.photoDehaze, 0.6);
    expect(clear.adjusted, isTrue);
    expect(clear.unadjusted.photoDehaze, 0.0);
    expect(plain.adjustedAs(clear).photoDehaze, 0.6);
    expect(clear.toMap()[adjustDehazeKey], 0.6);
    expect(ColorProfile.fromMap(const {adjustDehazeKey: 7.0}).photoDehaze, 1.0);
    // What is kept: under 0 is none.
    expect(ColorAdjust.fromSaved(const {'dehaze': -0.4}).dehaze, 0.0);
    expect(ColorAdjust.fromSaved(const {'dehaze': 0.4}).dehaze, 0.4);
    expect(ColorAdjustSlider.dehaze.least, 0.0);
    expect(ColorAdjustSlider.dehaze.divisions, 20);
    expect(ColorAdjustSlider.warmth.divisions, 40);
    // The engine's picture: dehazed before it is sharpened.
    final veiled = _veiled(_scene(300, 200), 0.5, water);
    expect(plain.finished(veiled, 300, 200), veiled);
    final engine = ColorEngine(clear);
    final image = RgbImage(300, 200, veiled);
    final filter = engine.analyze(image).filter;
    expect(
      engine.applyFilter(image, filter).rgb,
      clear.finished(engine.correct(veiled, filter), 300, 200),
    );
    expect(
      _spread(engine.applyFilter(image, filter).rgb),
      greaterThan(_spread(ColorEngine(plain).applyFilter(image, filter).rgb)),
    );
  });
}
