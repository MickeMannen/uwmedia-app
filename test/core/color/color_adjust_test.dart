// The Color page's adjustments by hand (lib/core/color/color_adjust.dart;
// spec §10.275): what is kept for a profile, what the engine does with
// each of the four, and that Auto's choice is not moved by them.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/auto_color.dart';
import 'package:uwmedia_app/core/color/color_adjust.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';

/// A reef-like picture of 160 x 120 under water: noisy patches, each of a
/// colour of its own, red scaled by [red].
RgbImage _reef({double red = 0.45}) {
  const w = 160, h = 120;
  final random = math.Random(7);
  final patches = [
    for (var i = 0; i < 48; i++)
      [
        0.15 + random.nextDouble() * 0.8,
        0.15 + random.nextDouble() * 0.8,
        0.15 + random.nextDouble() * 0.8,
      ],
  ];
  final rgb = Uint8List(w * h * 3);
  final scale = [red, 0.8, 0.75];
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final patch = patches[(y ~/ 20) * 8 + x ~/ 20];
      final grain = 0.9 + random.nextDouble() * 0.2;
      final i = (y * w + x) * 3;
      for (var c = 0; c < 3; c++) {
        rgb[i + c] = (patch[c] * scale[c] * grain * 255).round().clamp(0, 255);
      }
    }
  }
  return RgbImage(w, h, rgb);
}

/// The mean of each channel.
List<double> _means(Uint8List rgb) {
  final sums = [0, 0, 0];
  for (var i = 0; i < rgb.length; i++) {
    sums[i % 3] += rgb[i];
  }
  return [for (final s in sums) s / (rgb.length / 3)];
}

/// How far the brightness of the pixels spreads (the standard deviation
/// of the channels' mean).
double _spread(Uint8List rgb) {
  final n = rgb.length ~/ 3;
  var sum = 0.0;
  var squares = 0.0;
  for (var i = 0; i < rgb.length; i += 3) {
    final v = (rgb[i] + rgb[i + 1] + rgb[i + 2]) / 3;
    sum += v;
    squares += v * v;
  }
  final mean = sum / n;
  return math.sqrt(squares / n - mean * mean);
}

void main() {
  final profiles = mergedColorProfiles(
    File('assets/color.yaml').readAsStringSync(),
    null,
  );
  Map<String, Object?> values(String name) => profiles[name]!;
  ColorProfile profileOf(
    String name, [
    ColorAdjust adjust = ColorAdjust.none,
  ]) => ColorProfile.fromMap(adjust.onto(values(name)).cast<String, dynamic>());
  Uint8List corrected(ColorProfile profile, RgbImage image) {
    final engine = ColorEngine(profile);
    return engine.correct(image.rgb, engine.analyze(image).filter);
  }

  test('four sliders, each -1 to 1, kept by the profile\'s name', () {
    expect(
      [for (final s in ColorAdjustSlider.values) s.label],
      ['Warmth', 'Red', 'Brightness', 'Contrast', 'Sharpness', 'Dehaze'],
    );
    expect(ColorAdjust.none.isNone, isTrue);
    final adjust = ColorAdjust.none
        .withValue(ColorAdjustSlider.warmth, 0.304)
        .withValue(ColorAdjustSlider.contrast, -3);
    expect(adjust.warmth, 0.3);
    expect(adjust.contrast, -1.0);
    expect(adjust.isNone, isFalse);
    expect(colorAdjustText(0.3), '+30');
    expect(colorAdjustText(-1), '-100');
    expect(colorAdjustText(0), '0');

    final saved = colorAdjustsSaved({
      'punchy': adjust,
      'default': ColorAdjust.none,
    });
    expect(saved, {
      'punchy': {
        'warmth': 0.3,
        'red': 0.0,
        'brightness': 0.0,
        'contrast': -1.0,
        'sharpness': 0.0,
        'dehaze': 0.0,
      },
    });
    expect(colorAdjustsIn({colorAdjustKey: saved}), {'punchy': adjust});
    // What cannot be read is no adjustment.
    expect(colorAdjustsIn({}), isEmpty);
    expect(colorAdjustsIn({colorAdjustKey: 'text'}), isEmpty);
    expect(
      colorAdjustsIn({
        colorAdjustKey: {
          'a': {'warmth': 'much', 'red': 7},
          'b': 3,
          'c': {'warmth': 0},
        },
      }),
      {'a': const ColorAdjust(red: 1)},
    );
  });

  test('no adjustment: the profile\'s values themselves, and the picture '
      'as before', () {
    final plain = values('punchy');
    expect(identical(ColorAdjust.none.onto(plain), plain), isTrue);
    final profile = profileOf('punchy');
    expect(profile.adjusted, isFalse);
    expect(profile.adjustContrastCurve, 0.0);
    expect(identical(profile.unadjusted, profile), isTrue);
    // All four at 0 by name is the same picture.
    final zero = ColorProfile.fromMap({
      ...plain.cast<String, dynamic>(),
      adjustWarmthKey: 0,
      adjustRedKey: 0,
      adjustBrightnessKey: 0,
      adjustContrastKey: 0,
    });
    final reef = _reef();
    expect(corrected(zero, reef), corrected(profile, reef));
  });

  test('sharpness: a photo\'s unsharp mask from none to more than the '
      'profile\'s own (spec §10.279)', () {
    // The profile's own with no adjustment, exactly.
    expect(adjustedSharpness(0.47, 0), 0.47);
    // Down to none, evenly.
    expect(adjustedSharpness(0.4, -1), 0.0);
    expect(adjustedSharpness(0.4, -0.5), closeTo(0.2, 1e-12));
    // Up by the most at the end, also for a profile that has none, and
    // never over Color Tuning's ceiling.
    expect(
      adjustedSharpness(0.4, 1),
      closeTo(0.4 + adjustSharpnessMost, 1e-12),
    );
    expect(adjustedSharpness(0, 0.5), closeTo(adjustSharpnessMost / 2, 1e-12));
    expect(adjustedSharpness(2.5, 1), adjustSharpnessCeiling);
    expect(adjustedSharpness(0.4, 7), adjustedSharpness(0.4, 1));

    // On a profile: the photo's sharpness, the profile's own left as it
    // is; taken away with the other adjustments and carried with them.
    final plain = profileOf('default');
    final sharp = profileOf('default', const ColorAdjust(sharpness: 1));
    expect(plain.photoSharpness, plain.sharpness);
    expect(sharp.sharpness, plain.sharpness);
    expect(
      sharp.photoSharpness,
      closeTo(plain.sharpness + adjustSharpnessMost, 1e-12),
    );
    expect(sharp.adjusted, isTrue);
    expect(sharp.unadjusted.photoSharpness, plain.sharpness);
    expect(profileOf('punchy').adjustedAs(sharp).adjustSharpness, 1.0);
    expect(
      profileOf('default', const ColorAdjust(sharpness: -1)).photoSharpness,
      0.0,
    );
    // The colours are not touched by it.
    final reef = _reef();
    expect(corrected(sharp, reef), corrected(plain, reef));
  });

  test('each slider moves the picture its way, on every bundled '
      'profile', () {
    final reef = _reef();
    for (final name in ['default', 'punchy', 'warm']) {
      final base = corrected(profileOf(name), reef);
      final m = _means(base);
      List<double> with_(ColorAdjust adjust) =>
          _means(corrected(profileOf(name, adjust), reef));

      // Warmth: red up against blue, and the other way.
      final warm = with_(const ColorAdjust(warmth: 1));
      expect(warm[0], greaterThan(m[0] + 3), reason: name);
      expect(warm[0] - warm[2], greaterThan(m[0] - m[2] + 10), reason: name);
      final cool = with_(const ColorAdjust(warmth: -1));
      expect(cool[0], lessThan(m[0] - 3), reason: name);
      expect(cool[0] - cool[2], lessThan(m[0] - m[2] - 10), reason: name);

      // Red: red alone.
      final red = with_(const ColorAdjust(red: 1));
      expect(red[0], greaterThan(m[0] + 5), reason: name);
      expect(with_(const ColorAdjust(red: -1))[0], lessThan(m[0] - 5));
      // Green is all but left where it was.
      expect(red[0] - m[0], greaterThan((red[1] - m[1]).abs() * 4));

      // Brightness: every channel, short of black at the dark end.
      final bright = with_(const ColorAdjust(brightness: 1));
      final dark = with_(const ColorAdjust(brightness: -1));
      for (var c = 0; c < 3; c++) {
        expect(bright[c], greaterThan(m[c] + 5), reason: '$name $c');
        expect(dark[c], lessThan(m[c] - 5), reason: '$name $c');
        expect(dark[c], greaterThan(10), reason: '$name $c');
      }

      // Contrast: the brightness spread wider or narrower.
      final spread = _spread(base);
      expect(
        _spread(
          corrected(profileOf(name, const ColorAdjust(contrast: 1)), reef),
        ),
        greaterThan(spread),
        reason: name,
      );
      expect(
        _spread(
          corrected(profileOf(name, const ColorAdjust(contrast: -1)), reef),
        ),
        lessThan(spread),
        reason: name,
      );
    }
  });

  test('the contrast\'s curve: about middle grey, and rising at both of '
      'the slider\'s ends', () {
    expect(adjustContrastCurved(0), 0.0);
    expect(adjustContrastCurved(1), 1.0);
    expect(adjustContrastCurved(adjustContrastPivot), adjustContrastPivot);
    // Darker under the pivot, brighter over it.
    expect(adjustContrastCurved(0.3), lessThan(0.3));
    expect(adjustContrastCurved(0.8), greaterThan(0.8));
    expect(
      ColorProfile.fromMap({adjustContrastKey: 1}).adjustContrastCurve,
      adjustContrastMost,
    );
    expect(
      ColorProfile.fromMap({adjustContrastKey: -1}).adjustContrastCurve,
      -adjustContrastMost,
    );
    // Lightness 0 to 1 through the curve at both ends: always rising.
    for (final k in [-adjustContrastMost, adjustContrastMost]) {
      var before = -1.0;
      for (var i = 0; i <= 200; i++) {
        final l = i / 200;
        final out = l + k * (adjustContrastCurved(l) - l);
        expect(out, greaterThan(before), reason: '$k at $l');
        before = out;
      }
    }
    // A value out of range in a profile is held as the slider is.
    final wild = ColorProfile.fromMap({adjustBrightnessKey: -9});
    expect(wild.adjustExposureFactor, 1 - adjustBrightnessMost);
  });

  test('the table of a video takes them: the adjustments are in the LUT', () {
    final reef = _reef();
    final plain = ColorEngine(profileOf('punchy'));
    final adjusted = ColorEngine(
      profileOf('punchy', const ColorAdjust(brightness: 0.5, contrast: 0.5)),
    );
    final a = plain.lut3d(plain.analyze(reef).filter, size: 9);
    final b = adjusted.lut3d(adjusted.analyze(reef).filter, size: 9);
    expect(a, isNot(b));
  });

  test('Auto chooses as without them, and they go on top of its choice', () {
    const adjust = ColorAdjust(warmth: 0.4, brightness: 0.6, contrast: 0.8);
    // Enough red left for a choice of Auto's own, and too little.
    for (final red in [0.6, 0.2]) {
      final reef = _reef(red: red);
      final plain = autoColorFor(reef, profileOf(autoBaseProfileName));
      final chosen = autoColorFor(reef, profileOf(autoBaseProfileName, adjust));
      expect(chosen.asBase, plain.asBase, reason: '$red');
      expect(chosen.redFill, plain.redFill, reason: '$red');
      expect(chosen.washed, plain.washed, reason: '$red');
      expect(
        chosen.profile.unadjusted.toMap(),
        plain.profile.toMap(),
        reason: '$red',
      );
      expect(chosen.profile.adjustWarmth, 0.4);
      expect(chosen.profile.adjustBrightness, 0.6);
      expect(chosen.profile.adjustContrast, 0.8);
      expect(chosen.fullFill == null, plain.fullFill == null);
      if (chosen.fullFill != null) {
        expect(chosen.fullFill!.adjustBrightness, 0.6);
      }
      // And the picture is brighter for it.
      final was = _means(plain.correct(reef).rgb);
      final now = _means(chosen.correct(reef).rgb);
      expect(now[1], greaterThan(was[1]), reason: '$red');
    }
  });
}
