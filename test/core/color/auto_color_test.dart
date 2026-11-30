// The "Auto" colour choice (lib/core/color/auto_color.dart) on pictures
// made here: how much green it adds to red for how much red is left, what
// it takes back in a bright frame, and that it leaves a fixed profile's
// result alone.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/auto_color.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';

/// A reef-like picture of 160 x 120: noisy patches, each of a colour of
/// its own, with red, green and blue scaled by [red], [green] and [blue]
/// (the water's cast).
RgbImage _reef({
  required double red,
  double green = 0.8,
  double blue = 0.75,
  int seed = 7,
}) {
  const w = 160, h = 120;
  final random = math.Random(seed);
  final patches = [
    for (var i = 0; i < 48; i++)
      [
        0.15 + random.nextDouble() * 0.8,
        0.15 + random.nextDouble() * 0.8,
        0.15 + random.nextDouble() * 0.8,
      ],
  ];
  final rgb = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final patch = patches[(y ~/ 20) * 8 + x ~/ 20];
      final grain = 0.9 + random.nextDouble() * 0.2;
      final i = (y * w + x) * 3;
      final scale = [red, green, blue];
      for (var c = 0; c < 3; c++) {
        final v = patch[c] * scale[c] * grain;
        rgb[i + c] = (v * 255).round().clamp(0, 255);
      }
    }
  }
  return RgbImage(w, h, rgb);
}

/// Open water of 160 x 120 with no red in it, bright at the top and
/// darker down the frame, and a dark diver in the middle.
RgbImage _water() {
  const w = 160, h = 120;
  final random = math.Random(3);
  final rgb = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 3;
      final down = y / (h - 1);
      final grain = random.nextInt(5) - 2;
      final diver = (x - 80).abs() < 18 && (y - 70).abs() < 35;
      rgb[i] = 0;
      rgb[i + 1] = diver ? 20 + grain : (240 - 150 * down).round() + grain;
      rgb[i + 2] = diver ? 25 + grain : (252 - 70 * down).round() + grain;
    }
  }
  return RgbImage(w, h, rgb);
}

double _washed(Uint8List rgb) {
  var n = 0;
  for (var i = 0; i < rgb.length; i += 3) {
    final high = math.max(rgb[i], math.max(rgb[i + 1], rgb[i + 2]));
    final low = math.min(rgb[i], math.min(rgb[i + 1], rgb[i + 2]));
    if (high >= autoWashedTop && low >= autoWashedFloor) {
      n++;
    }
  }
  return n / (rgb.length ~/ 3);
}

void main() {
  final profiles = mergedColorProfiles(
    File('assets/color.yaml').readAsStringSync(),
    null,
  );
  final punchy = ColorProfile.fromMap(
    profiles[autoBaseProfileName]!.cast<String, dynamic>(),
  );

  Uint8List corrected(ColorProfile profile, RgbImage image) {
    final engine = ColorEngine(profile);
    return engine.correct(image.rgb, engine.filterOf(image));
  }

  test('the green fill falls as more red is left', () {
    expect(autoRedFill(0), 1.0);
    expect(autoRedFill(autoRedLeftNone), 1.0);
    expect(autoRedFill(0.12), closeTo(0.8, 1e-9));
    expect(autoRedFill(0.27), closeTo(autoFillFloor, 1e-9));
    expect(autoRedFill(0.45), autoFillFloor);
    expect(autoRedFill(0.65), closeTo(autoFillFloor / 2, 1e-9));
    expect(autoRedFill(autoRedLeftAll), 0);
    expect(autoRedFill(1.3), 0);
    var before = 1.0;
    for (var redLeft = 0.0; redLeft <= 1.2; redLeft += 0.01) {
      final fill = autoRedFill(redLeft);
      expect(fill, lessThanOrEqualTo(before), reason: '$redLeft');
      expect(fill, inInclusiveRange(0, 1));
      before = fill;
    }
  });

  test('no red left: green fills red in full, as a fixed profile does', () {
    final image = _reef(red: 0.02);
    final choice = autoColorFor(image, punchy, punchyUnder: 0);
    expect(choice.redLeft, lessThan(0.02));
    expect(choice.redFill, 1.0);
    // The base's analysis parameters stay.
    expect(choice.profile.gwMaskMult, punchy.gwMaskMult);
    expect(choice.profile.dehazeMin, punchy.dehazeMin);
    expect(choice.profile.sharpness, punchy.sharpness);
  });

  test('red left: less green is added, and red tells more than green', () {
    final image = _reef(red: 0.45);
    final choice = autoColorFor(image, punchy, punchyUnder: 0);
    expect(choice.redLeft, inInclusiveRange(0.15, 0.4));
    expect(choice.redFill, closeTo(autoRedFill(choice.redLeft), 1e-3));
    expect(choice.redFill, lessThan(0.8));
    // The engine's own factor for this picture, with the chosen profile.
    final filter = ColorEngine(choice.profile).filterOf(image);
    expect(filter[0], closeTo(choice.redFill, 1e-6));
    // With the fixed profile the fill is full for the same picture.
    expect(ColorEngine(punchy).filterOf(image)[0], 1.0);
    // Two things alike but for their red come out further apart in red
    // than with the fill in full, all else the same: the red that was
    // there is scaled up, not drowned in green.
    final likePunchy = ColorProfile.fromMap({
      ...punchy.toMap(),
      'red_threshold': choice.profile.redThreshold,
      'red_scale': choice.profile.redScale,
    });
    int redApart(ColorProfile profile) {
      final engine = ColorEngine(profile);
      final out = engine.correct(
        Uint8List.fromList([95, 150, 140, 40, 150, 140]),
        engine.filterOf(image),
      );
      return out[0] - out[3];
    }

    expect(redApart(punchy), greaterThan(0));
    expect(redApart(likePunchy), greaterThan(1.3 * redApart(punchy)));
  });

  test('as much red as green: nothing is added', () {
    final choice = autoColorFor(_reef(red: 0.85), punchy, punchyUnder: 0);
    expect(choice.redLeft, greaterThan(autoRedLeftAll));
    expect(choice.redFill, 0);
  });

  test('a bright frame: contrast and brightening are taken back', () {
    // Bright water with no red: the fill turns its top white.
    final image = _water();
    final choice = autoColorFor(image, punchy, punchyUnder: 0);
    expect(_washed(corrected(punchy, image)), greaterThan(autoWashedLimit));
    expect(choice.profile.contrast, lessThan(punchy.contrast));
    expect(choice.profile.darkness, greaterThanOrEqualTo(punchy.darkness));
    expect(choice.profile.darkness, lessThanOrEqualTo(0));
    expect(
      _washed(corrected(choice.profile, image)),
      lessThan(_washed(corrected(punchy, image))),
    );
    // A darker frame of the same kind keeps the base's.
    final dark = autoColorFor(_reef(red: 0.02), punchy, punchyUnder: 0);
    expect(dark.profile.contrast, punchy.contrast);
    expect(dark.profile.darkness, punchy.darkness);
  });

  test('the vibrance: one of the steps, the least that reaches the target', () {
    for (final red in [0.02, 0.2, 0.45, 0.85]) {
      final choice = autoColorFor(_reef(red: red), punchy, punchyUnder: 0);
      final vibrance = choice.profile.vibrance;
      expect(autoVibranceSteps, contains(vibrance));
      if (vibrance != autoVibranceSteps.last) {
        expect(choice.colour, greaterThanOrEqualTo(autoColourTarget));
      }
      if (vibrance != autoVibranceSteps.first) {
        // The step before did not reach it.
        final less = autoVibranceSteps[autoVibranceSteps.indexOf(vibrance) - 1];
        final again = autoColorFor(
          _reef(red: red),
          punchy,
          vibranceSteps: [less],
          punchyUnder: 0,
        );
        expect(again.colour, lessThan(autoColourTarget));
      }
    }
    // A grey picture gets the most, and stays grey: what colour is not
    // there is not made up.
    final grey = RgbImage(
      64,
      48,
      Uint8List.fromList([for (var i = 0; i < 64 * 48 * 3; i++) 90 + i % 7]),
    );
    final choice = autoColorFor(grey, punchy, punchyUnder: 0);
    expect(choice.profile.vibrance, autoVibranceSteps.last);
    expect(choice.colour, lessThan(autoColourTarget));
  });

  test('a black frame and a tiny one are taken as they are', () {
    final black = autoColorFor(RgbImage(8, 8, Uint8List(8 * 8 * 3)), punchy);
    expect(black.redLeft, 1.0);
    expect(black.redFill, 0);
    expect(black.colour, 0);
    expect(black.washed, 0);
    final one = autoColorFor(
      RgbImage(1, 1, Uint8List.fromList([10, 200, 180])),
      punchy,
    );
    expect(one.redFill.isFinite, isTrue);
    expect(one.profile.vibrance.isFinite, isTrue);
  });

  test('the same picture four times the size gets the same choice', () {
    final image = _reef(red: 0.3);
    const k = 4;
    final big = Uint8List(image.rgb.length * k * k);
    for (var y = 0; y < image.height * k; y++) {
      for (var x = 0; x < image.width * k; x++) {
        final from = ((y ~/ k) * image.width + x ~/ k) * 3;
        big.setRange(
          (y * image.width * k + x) * 3,
          (y * image.width * k + x) * 3 + 3,
          image.rgb,
          from,
        );
      }
    }
    expect(
      autoColorFor(
        RgbImage(image.width * k, image.height * k, big),
        punchy,
        punchyUnder: 0,
      ).summary,
      autoColorFor(image, punchy, punchyUnder: 0).summary,
    );
  });

  test('the summary names what was chosen', () {
    final choice = autoColorFor(_reef(red: 0.45), punchy, punchyUnder: 0);
    expect(
      choice.summary,
      matches(
        RegExp(
          r'^red left 0\.\d\d, red fill 0\.\d\d, vibrance \d\.\d, '
          r'contrast 0\.\d\d, darkness -?0\.\d\d$',
        ),
      ),
    );
  });

  group('the rule of the owner\'s choices (spec §10.119)', () {
    test('little red left: the base profile as it is', () {
      for (final red in [0.02, 0.2, 0.45]) {
        final image = _reef(red: red);
        final choice = autoColorFor(image, punchy);
        expect(choice.redLeft, lessThan(autoPunchyUnder), reason: '$red');
        expect(choice.asBase, isTrue);
        expect(choice.fullFill, isNull);
        expect(choice.profile.toMap(), punchy.toMap());
        // The fill the base gives the picture.
        expect(choice.redFill, ColorEngine(punchy).filterOf(image)[0]);
        expect(
          choice.summary,
          matches(RegExp(r'^red left 0\.\d\d, the profile as it is$')),
        );
        // Corrected as the fixed profile corrects it, sharpening and all.
        final engine = ColorEngine(punchy);
        expect(
          choice.correct(image).rgb,
          engine.applyFilter(image, engine.analyze(image).filter).rgb,
        );
      }
      // Bright water with no red keeps the base's contrast and
      // brightening: under the limit nothing is taken back.
      final water = autoColorFor(_water(), punchy);
      expect(water.asBase, isTrue);
      expect(water.profile.contrast, punchy.contrast);
    });

    test('from the limit on: Auto\'s own choice, the green taken out', () {
      final image = _reef(red: 0.85);
      final choice = autoColorFor(image, punchy);
      final before = autoColorFor(image, punchy, punchyUnder: 0);
      expect(choice.redLeft, greaterThanOrEqualTo(autoPunchyUnder));
      expect(choice.asBase, isFalse);
      // The profile is the one Auto chose before the rule.
      expect(choice.profile.toMap(), before.profile.toMap());
      expect(before.fullFill, isNull);
      // A fill under the full one: the same profile with the full fill
      // beside it.
      expect(choice.redFill, lessThan(autoFullFill));
      final full = choice.fullFill!;
      expect(full.redThreshold, -1);
      expect(full.redScale, 1);
      expect(
        {...full.toMap()}
          ..remove('red_threshold')
          ..remove('red_scale'),
        {...choice.profile.toMap()}
          ..remove('red_threshold')
          ..remove('red_scale'),
      );
      expect(ColorEngine(full).filterOf(image)[0], 1.0);
      expect(choice.summary, endsWith(', the green taken out'));
      expect(before.summary, isNot(contains('green')));
    });

    test('corrected twice: a pixel takes its own or the full fill\'s', () {
      final image = _reef(red: 0.85);
      final choice = autoColorFor(image, punchy);
      // Without the sharpening, to see the blend alone.
      final plain = ColorProfile.fromMap({
        ...choice.profile.toMap(),
        'sharpness': 0.0,
      });
      final full = ColorProfile.fromMap({
        ...choice.fullFill!.toMap(),
        'sharpness': 0.0,
      });
      final unsharpened = AutoColor(
        profile: plain,
        redLeft: choice.redLeft,
        redFill: choice.redFill,
        washed: choice.washed,
        colour: choice.colour,
        fullFill: full,
      );
      final out = unsharpened.correct(image).rgb;
      final own = corrected(plain, image);
      final filled = corrected(full, image);
      var ownKept = 0;
      var fullTaken = 0;
      var between = 0;
      for (var i = 0; i < out.length; i += 3) {
        final warmer = (own[i] - own[i + 1]) - (filled[i] - filled[i + 1]);
        final k = (warmer / autoWarmSpan).clamp(0.0, 1.0);
        for (var c = 0; c < 3; c++) {
          expect(
            out[i + c],
            (filled[i + c] + (own[i + c] - filled[i + c]) * k).round(),
          );
        }
        if (k >= 1) {
          ownKept++;
        } else if (k <= 0) {
          fullTaken++;
        } else {
          between++;
        }
      }
      // What has red keeps its own; what is short of red takes the full
      // fill's. Both are found in a reef.
      expect(ownKept, greaterThan(0));
      expect(fullTaken + between, greaterThan(0));
      // A pixel short of red comes out no greener than grey by the full
      // fill, where its own correction leaves it green.
      final shortOwn = ColorEngine(plain).correct(
        Uint8List.fromList([30, 150, 140]),
        ColorEngine(plain).filterOf(image),
      );
      final shortFull = ColorEngine(full).correct(
        Uint8List.fromList([30, 150, 140]),
        ColorEngine(full).filterOf(image),
      );
      expect(
        shortFull[0] - shortFull[1],
        greaterThan(shortOwn[0] - shortOwn[1]),
      );

      // With the sharpening it is sharpened after the blend.
      expect(
        choice.correct(image).rgb,
        unsharp(
          AutoColor(
            profile: choice.profile,
            redLeft: choice.redLeft,
            redFill: choice.redFill,
            washed: choice.washed,
            colour: choice.colour,
            fullFill: choice.fullFill,
          ).correctUnsharpened(image),
          image.width,
          image.height,
          choice.profile.sharpness,
        ),
      );
    });

    test('the limit itself, and the study\'s way round it', () {
      expect(autoPunchyUnder, 0.4);
      final image = _reef(red: 0.45);
      // A limit of nothing: Auto's own choice for every picture, once.
      final old = autoColorFor(image, punchy, punchyUnder: 0);
      expect(old.asBase, isFalse);
      expect(old.fullFill, isNull);
      // A limit under the picture's red: the rule's second half.
      final above = autoColorFor(image, punchy, punchyUnder: 0.1);
      expect(above.asBase, isFalse);
      expect(above.profile.toMap(), old.profile.toMap());
      expect(above.fullFill, isNotNull);
    });
  });

  test('Auto is no bundled profile and changes none', () {
    expect(profiles.keys, isNot(contains(autoProfileName)));
    final before = punchy.toMap();
    autoColorFor(_reef(red: 0.3), punchy, punchyUnder: 0);
    expect(punchy.toMap(), before);
  });
}
