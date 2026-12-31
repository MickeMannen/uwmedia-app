/// The "Auto" colour choice: a profile worked out for one picture (roadmap
/// v0.2.0 E8 and E9, `docs/design/color-engine-study.md`; not in the Python
/// app).
///
/// A fixed profile restores red the same way for every picture: where red
/// is under half of green, green is added to red in full, and red and green
/// then say the same thing, so what red the picture still had is drowned
/// (a reef comes out grey and beige). Auto measures how much red is left
/// and adds only as much green as is needed: the rest of the balance is
/// left to the grey-world factors, which scale the red that is there. It
/// then tries the correction on the reduced frame and sets the strengths
/// from what comes out: less brightening and contrast when the bright part
/// of the frame would wash out, more vibrance when the result is grey.
///
/// The result is an ordinary [ColorProfile]: the engine, the LUT and the
/// preview's shader take it as they take any other. Pure Dart.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uwmedia_app/core/color/color_engine.dart';

/// The name the profile list shows for the choice per picture.
const autoProfileName = 'Auto';

/// The bundled profile Auto starts from when it is there.
const autoBaseProfileName = 'punchy';

/// What Auto chose for one picture.
class AutoColor {
  const AutoColor({
    required this.profile,
    required this.redLeft,
    required this.redFill,
    required this.washed,
    required this.colour,
    this.fullFill,
    this.asBase = false,
  });

  /// The profile to correct the picture with.
  final ColorProfile profile;

  /// Red against green in the picture (the means in linear light): 0 when
  /// no red is left, 1 when there is as much red as green.
  final double redLeft;

  /// How much of green is added to red (the engine's red factor, 0 to 1).
  final double redFill;

  /// The share of the corrected reduced frame that is washed out.
  final double washed;

  /// The mean OKLCH chroma of the corrected reduced frame.
  final double colour;

  /// [profile] with the red filled in full, when the picture is also
  /// corrected with that and a pixel takes the one or the other (the
  /// green of a lower fill taken out, spec §10.119 (a)(2)); `null` when
  /// the picture is corrected once.
  final ColorProfile? fullFill;

  /// The picture has so little red left that it takes the base profile
  /// as it is (under [autoPunchyUnder], spec §10.119 (a)(1)).
  final bool asBase;

  /// The choice in a few words, for a log line or a status.
  String get summary => asBase
      ? 'red left ${redLeft.toStringAsFixed(2)}, the profile as it is'
      : 'red left ${redLeft.toStringAsFixed(2)}, '
            'red fill ${redFill.toStringAsFixed(2)}, '
            'vibrance ${profile.vibrance.toStringAsFixed(1)}, '
            'contrast ${profile.contrast.toStringAsFixed(2)}, '
            'darkness ${profile.darkness.toStringAsFixed(2)}'
            '${fullFill == null ? '' : ', the green taken out'}';

  /// [image] corrected as chosen: with [profile] by the picture's own
  /// analysis, and, with a [fullFill], once more with that, a pixel
  /// taking of the two results full + (own − full) × k, k = ((R − G of
  /// own) − (R − G of full)) / [autoWarmSpan] held to 0..1: what has red
  /// keeps its own, what is short of red takes the full fill's and comes
  /// out grey, not teal. Sharpened last, when the profile asks for it.
  RgbImage correct(RgbImage image, {Uint16List? deep}) {
    final bytes = correctUnsharpened(image, deep: deep);
    return RgbImage(
      image.width,
      image.height,
      profile.finished(bytes, image.width, image.height),
    );
  }

  /// [correct] before the sharpening: the bytes of the correction, or of
  /// the two blended.
  ///
  /// With [deep] (the same picture at more than 8 bits, three 16-bit
  /// values a pixel) the correction starts from it
  /// ([ColorEngine.correctDeep]); the picture is looked at in [image]
  /// either way.
  Uint8List correctUnsharpened(RgbImage image, {Uint16List? deep}) {
    final engine = ColorEngine(profile);
    Uint8List made(ColorEngine by) {
      final filter = by.analyze(image).filter;
      return deep == null
          ? by.correct(image.rgb, filter)
          : by.correctDeep(deep, filter);
    }

    final bytes = made(engine);
    final full = fullFill;
    if (full != null) {
      final filled = made(ColorEngine(full));
      for (var i = 0; i < bytes.length; i += 3) {
        final warmer = (bytes[i] - bytes[i + 1]) - (filled[i] - filled[i + 1]);
        final k = (warmer / autoWarmSpan).clamp(0.0, 1.0);
        for (var c = 0; c < 3; c++) {
          bytes[i + c] = (filled[i + c] + (bytes[i + c] - filled[i + c]) * k)
              .round();
        }
      }
    }
    return bytes;
  }
}

/// Under this much red left a picture takes the base profile as it is
/// (owner's choices on 192 photos, spec §10.119: there `punchy`'s full
/// contrast and brightening are wanted, which Auto takes back).
const autoPunchyUnder = 0.4;

/// From how much red over green (levels of the result) a pixel is its
/// own correction's and not the full fill's.
const autoWarmSpan = 16.0;

/// From this fill on the picture is corrected once: the two corrections
/// would be the same.
const autoFullFill = 0.995;

/// Red against green from which Auto starts to hold the green fill back.
const autoRedLeftNone = 0.02;

/// How fast the fill falls as more red is left.
const autoFillSlope = 2.0;

/// The fill never goes under this while the picture is short of red: red
/// scaled up alone turns garish and shows its noise.
const autoFillFloor = 0.5;

/// From this much red the fill falls further, to none at [autoRedLeftAll]:
/// a picture lit by a lamp or taken near the surface needs none.
const autoRedLeftLit = 0.5;
const autoRedLeftAll = 0.8;

/// The share of the frame that may be washed out before Auto takes
/// contrast and brightening back, and what counts as washed out.
const autoWashedLimit = 0.02;
const autoWashedTop = 250;
const autoWashedFloor = 200;

/// The mean chroma Auto raises the vibrance towards.
const autoColourTarget = 0.045;

/// The vibrance steps tried, in order.
const autoVibranceSteps = [0.4, 0.7, 1.0];

/// The green fill for a picture with [redLeft] red against green.
double autoRedFill(
  double redLeft, {
  double slope = autoFillSlope,
  double floor = autoFillFloor,
}) {
  if (redLeft >= autoRedLeftAll) {
    return 0;
  }
  final falling = 1.0 - slope * (redLeft - autoRedLeftNone);
  final fill = math.max(floor, math.min(1.0, falling));
  if (redLeft <= autoRedLeftLit) {
    return fill;
  }
  return fill * (autoRedLeftAll - redLeft) / (autoRedLeftAll - autoRedLeftLit);
}

/// [base] with [values] in place of its own.
ColorProfile _with(ColorProfile base, Map<String, num> values) =>
    ColorProfile.fromMap({...base.toMap(), ...values});

/// Red against green in [small]: the means in linear light, as the
/// engine's red factor compares them.
double redLeftOf(RgbImage small, ColorEngine engine) {
  var red = 0.0;
  var green = 0.0;
  for (var i = 0; i < small.rgb.length; i += 3) {
    red += engine.lutLinear[small.rgb[i]];
    green += engine.lutLinear[small.rgb[i + 1]];
  }
  return green == 0 ? 1.0 : red / green;
}

/// The share of [rgb] that is washed out (a channel at [autoWashedTop] or
/// over and none under [autoWashedFloor]: bright and nearly white, not a
/// strong colour at the edge of sRGB), and its mean OKLCH chroma.
(double, double) _washedAndColour(Uint8List rgb, ColorEngine engine) {
  final n = rgb.length ~/ 3;
  if (n == 0) {
    return (0, 0);
  }
  var washed = 0;
  var chroma = 0.0;
  for (var i = 0; i < rgb.length; i += 3) {
    final r8 = rgb[i];
    final g8 = rgb[i + 1];
    final b8 = rgb[i + 2];
    if (math.max(r8, math.max(g8, b8)) >= autoWashedTop &&
        math.min(r8, math.min(g8, b8)) >= autoWashedFloor) {
      washed++;
    }
    final r = engine.lutLinear[r8];
    final g = engine.lutLinear[g8];
    final b = engine.lutLinear[b8];
    final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    final a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
    final bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
    chroma += math.sqrt(a * a + bb * bb);
  }
  return (washed / n, chroma / n);
}

double _cbrt(double x) => x <= 0 ? 0 : math.pow(x, 1.0 / 3.0).toDouble();

/// The profile Auto chooses for [frame] (any size; the engine's reduced
/// frame is what is looked at), starting from [base]: its analysis
/// parameters stay, its red restore, darkness, contrast and vibrance are
/// set for the picture.
///
/// Under [punchyUnder] red left the choice is [base] as it is; from
/// there it is Auto's own, with a full fill beside it for the green to be
/// taken out ([AutoColor.fullFill], [AutoColor.correct]).
///
/// [fillSlope], [fillFloor], [vibranceSteps], [darkenSteps] and
/// [punchyUnder] are the study's to vary
/// (`docs/design/color-engine-study.md`); the app uses the defaults.
/// With [punchyUnder] 0 the choice is Auto's as it was before §10.119:
/// its own profile for every picture, corrected once. [darkenSteps] are darkness values tried in order, without
/// contrast, when the frame is still washed out with the brightening
/// gone (a bright surface seen from below).
AutoColor autoColorFor(
  RgbImage frame,
  ColorProfile base, {
  double fillSlope = autoFillSlope,
  double fillFloor = autoFillFloor,
  List<double> vibranceSteps = autoVibranceSteps,
  List<double> darkenSteps = const [],
  double punchyUnder = autoPunchyUnder,
}) {
  if (base.adjusted) {
    // The Color page's adjustments by hand (spec §10.275) are no part of
    // what Auto looks at: it chooses for the picture as the profile makes
    // it, and they go on top of its choice. Otherwise Auto would take a
    // raised brightness or contrast back as washed out.
    final choice = autoColorFor(
      frame,
      base.unadjusted,
      fillSlope: fillSlope,
      fillFloor: fillFloor,
      vibranceSteps: vibranceSteps,
      darkenSteps: darkenSteps,
      punchyUnder: punchyUnder,
    );
    return AutoColor(
      profile: choice.profile.adjustedAs(base),
      redLeft: choice.redLeft,
      redFill: choice.redFill,
      washed: choice.washed,
      colour: choice.colour,
      fullFill: choice.fullFill?.adjustedAs(base),
      asBase: choice.asBase,
    );
  }
  final baseEngine = ColorEngine(base);
  final small = baseEngine.reduced(frame);
  final redLeft = redLeftOf(small, baseEngine);
  if (redLeft < punchyUnder) {
    // Little red left: the base profile as it is.
    final filter = baseEngine.filterOf(small);
    final (washed, colour) = _washedAndColour(
      baseEngine.correct(small.rgb, filter),
      baseEngine,
    );
    return AutoColor(
      profile: base,
      redLeft: redLeft,
      redFill: filter[0],
      washed: washed,
      colour: colour,
      asBase: true,
    );
  }
  final fill = autoRedFill(redLeft, slope: fillSlope, floor: fillFloor);
  // The engine's factor is ((G - R) / G - threshold) / scale: with a scale
  // of 1 this threshold gives the fill wanted.
  final restored = _with(base, {
    'red_threshold': (1.0 - redLeft) - fill,
    'red_scale': 1.0,
  });
  final filter = ColorEngine(restored).filterOf(small);

  (double, double) tried(ColorProfile profile) => _washedAndColour(
    ColorEngine(profile).correct(small.rgb, filter),
    baseEngine,
  );

  // Contrast and brightening taken back, a step at a time, while too much
  // of the frame sits at the top. The vibrance is left out of this: it
  // keeps a colour inside sRGB by itself.
  final brighten = base.darkness < 0 ? base.darkness : 0.0;
  final steps = <(double, double)>[
    (base.contrast, base.darkness),
    (base.contrast / 2, base.darkness),
    (base.contrast / 2, brighten / 2),
    (0, brighten / 2),
    (0, math.max(0, base.darkness)),
    for (final darkness in darkenSteps) (0, darkness),
  ];
  var chosen = restored;
  var washed = 0.0;
  for (final (contrast, darkness) in steps) {
    chosen = _with(restored, {
      'contrast': contrast,
      'darkness': darkness,
      'vibrance': 0.0,
    });
    washed = tried(chosen).$1;
    if (washed <= autoWashedLimit) {
      break;
    }
  }
  // The least vibrance that brings the colour up to the target.
  var colour = 0.0;
  for (final vibrance in vibranceSteps) {
    chosen = _with(chosen, {'vibrance': vibrance});
    colour = tried(chosen).$2;
    if (colour >= autoColourTarget) {
      break;
    }
  }
  return AutoColor(
    profile: chosen,
    redLeft: redLeft,
    redFill: filter[0],
    washed: washed,
    colour: colour,
    // The green a lower fill leaves is taken out by a second correction
    // with the full one.
    fullFill: punchyUnder > 0 && filter[0] < autoFullFill
        ? _with(chosen, {'red_threshold': -1.0, 'red_scale': 1.0})
        : null,
  );
}
