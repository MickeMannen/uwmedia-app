/// The colour adjustments by hand of the Color page (owner, 2026-12-26;
/// roadmap v0.4.0 O2; spec §10.275): warmth, red, brightness and contrast
/// on top of the profile chosen, and a photo's sharpness (owner,
/// 2026-12-27; spec §10.279), each from -1 to 1 with 0 the profile as
/// it is. They are kept with the profile they were set for, in the
/// settings, and given to the engine as four values of the profile
/// ([ColorAdjust.onto]), so the preview, a photo, a video's tables and
/// Auto's choice all take them. Pure Dart.
library;

/// The setting that holds the adjustments of every profile: the profile's
/// name (a look's, "Auto" included) to its four values.
const colorAdjustKey = 'color_adjustments';

/// The profile values the engine reads the adjustments from
/// (`ColorProfile.adjustWarmth` and the others). Not parameters of
/// `color.yaml`: Color Tuning neither shows nor saves them.
const adjustWarmthKey = 'adjust_warmth';
const adjustRedKey = 'adjust_red';
const adjustBrightnessKey = 'adjust_brightness';
const adjustContrastKey = 'adjust_contrast';
const adjustSharpnessKey = 'adjust_sharpness';
const adjustDehazeKey = 'adjust_dehaze';

/// Warmth at its end: red up and blue down by this share (and the other
/// way at the other end).
const adjustWarmthMost = 0.25;

/// Red at its end: this share more or less red (as the profile's own
/// `red_push` goes, spec §10.134).
const adjustRedMost = 0.4;

/// Brightness at its end: this share more or less light (a quarter of
/// the light at the dark end, as the phones' Color Tuning, spec §10.135).
const adjustBrightnessMost = 0.75;

/// Contrast at its end: an S-curve of its own on the lightness, this
/// much of a full one, after the profile's `contrast` (spec §10.101). It
/// is laid over the profile's curve and not added to it: a profile's own
/// contrast leaves the one curve little room, and too little shows. Under
/// 1 the curve still rises everywhere, both ways.
const adjustContrastMost = 0.9;

/// The lightness the contrast by hand turns about: OKLab's lightness of
/// middle grey (sRGB 0.5). The profile's own curve turns about 0.5, under
/// most of a picture's lightness, so more of it mostly brightens; this
/// one darkens what is under middle grey and brightens what is over.
const adjustContrastPivot = 0.6;

/// The S-curve of the contrast by hand on a lightness [l] of 0 to 1: a
/// smoothstep whose middle is at [adjustContrastPivot], which it leaves
/// where it is, as it does 0 and 1.
double adjustContrastCurved(double l) {
  const p = adjustContrastPivot;
  final t = l < p ? 0.5 * l / p : 0.5 + 0.5 * (l - p) / (1.0 - p);
  final s = t * t * (3.0 - 2.0 * t);
  return s < 0.5 ? s * 2.0 * p : p + (s - 0.5) * 2.0 * (1.0 - p);
}

/// Sharpness at its upper end: this much more of the unsharp mask than
/// the profile's own `sharpness` (the bundled profiles have 0.3 to 0.5;
/// Color Tuning's slider goes to [adjustSharpnessCeiling]). At the lower
/// end the photo is not sharpened at all.
const adjustSharpnessMost = 1.5;
const adjustSharpnessCeiling = 3.0;

/// A photo's sharpness with the adjustment [adjust] (-1 to 1) on the
/// profile's own [sharpness]: down to none at -1, [adjustSharpnessMost]
/// more at 1.
double adjustedSharpness(double sharpness, double adjust) {
  final a = adjust.clamp(-1.0, 1.0);
  if (a == 0.0) {
    return sharpness;
  }
  final base = sharpness < 0.0 ? 0.0 : sharpness;
  return a < 0.0
      ? base * (1.0 + a)
      : (base + adjustSharpnessMost * a).clamp(0.0, adjustSharpnessCeiling);
}

/// One of the sliders. [sharpness] is a photo's alone: a video has its
/// own choice (spec §10.273). [dehaze] is a photo's too, and goes from 0
/// (none) to 1 only: the veil of the water taken off (`dehazed`, spec
/// §10.286).
enum ColorAdjustSlider {
  warmth('warmth', 'Warmth'),
  red('red', 'Red'),
  brightness('brightness', 'Brightness'),
  contrast('contrast', 'Contrast'),
  sharpness('sharpness', 'Sharpness'),
  dehaze('dehaze', 'Dehaze', least: 0.0);

  const ColorAdjustSlider(this.id, this.label, {this.least = -1.0});

  /// The slider's lower end; the upper is 1.
  final double least;

  /// The slider's steps: a twentieth each.
  int get divisions => ((1.0 - least) * 20).round();

  /// What the settings file holds it under.
  final String id;

  /// What the page calls it.
  final String label;
}

/// The adjustments of one profile, each -1 to 1.
class ColorAdjust {
  const ColorAdjust({
    this.warmth = 0.0,
    this.red = 0.0,
    this.brightness = 0.0,
    this.contrast = 0.0,
    this.sharpness = 0.0,
    this.dehaze = 0.0,
  });

  /// From what the settings hold for a profile; anything that is not a
  /// number is 0, a number outside -1 to 1 is held to it.
  factory ColorAdjust.fromSaved(Object? saved) {
    if (saved is! Map) {
      return none;
    }
    double of(ColorAdjustSlider slider) {
      final v = saved[slider.id];
      return v is num && v.isFinite
          ? v.toDouble().clamp(slider.least, 1.0)
          : 0.0;
    }

    return ColorAdjust(
      warmth: of(ColorAdjustSlider.warmth),
      red: of(ColorAdjustSlider.red),
      brightness: of(ColorAdjustSlider.brightness),
      contrast: of(ColorAdjustSlider.contrast),
      sharpness: of(ColorAdjustSlider.sharpness),
      dehaze: of(ColorAdjustSlider.dehaze),
    );
  }

  /// No adjustment: the profile as it is.
  static const none = ColorAdjust();

  final double warmth;
  final double red;
  final double brightness;
  final double contrast;
  final double sharpness;
  final double dehaze;

  bool get isNone =>
      warmth == 0.0 &&
      red == 0.0 &&
      brightness == 0.0 &&
      contrast == 0.0 &&
      sharpness == 0.0 &&
      dehaze == 0.0;

  double valueOf(ColorAdjustSlider slider) => switch (slider) {
    ColorAdjustSlider.warmth => warmth,
    ColorAdjustSlider.red => red,
    ColorAdjustSlider.brightness => brightness,
    ColorAdjustSlider.contrast => contrast,
    ColorAdjustSlider.sharpness => sharpness,
    ColorAdjustSlider.dehaze => dehaze,
  };

  /// These with [slider] at [value], held to the slider's ends and kept to whole
  /// hundredths (the slider's steps).
  ColorAdjust withValue(ColorAdjustSlider slider, double value) {
    final v = (value.clamp(slider.least, 1.0) * 100).round() / 100;
    return ColorAdjust(
      warmth: slider == ColorAdjustSlider.warmth ? v : warmth,
      red: slider == ColorAdjustSlider.red ? v : red,
      brightness: slider == ColorAdjustSlider.brightness ? v : brightness,
      contrast: slider == ColorAdjustSlider.contrast ? v : contrast,
      sharpness: slider == ColorAdjustSlider.sharpness ? v : sharpness,
      dehaze: slider == ColorAdjustSlider.dehaze ? v : dehaze,
    );
  }

  /// What the settings hold for a profile.
  Map<String, double> toSaved() => {
    for (final slider in ColorAdjustSlider.values) slider.id: valueOf(slider),
  };

  /// A profile's [values] (keys as in `color.yaml`) with these laid on
  /// them, for `ColorProfile.fromMap`. With no adjustment [values] itself.
  Map<String, Object?> onto(Map<String, Object?> values) => isNone
      ? values
      : {
          ...values,
          adjustWarmthKey: warmth,
          adjustRedKey: red,
          adjustBrightnessKey: brightness,
          adjustContrastKey: contrast,
          adjustSharpnessKey: sharpness,
          adjustDehazeKey: dehaze,
        };

  @override
  bool operator ==(Object other) =>
      other is ColorAdjust &&
      other.warmth == warmth &&
      other.red == red &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.sharpness == sharpness &&
      other.dehaze == dehaze;

  @override
  int get hashCode =>
      Object.hash(warmth, red, brightness, contrast, sharpness, dehaze);

  @override
  String toString() => 'ColorAdjust(${toSaved()})';
}

/// The adjustments of every profile as the settings hold them
/// ([colorAdjustKey] of [settings]); those that adjust nothing left out.
Map<String, ColorAdjust> colorAdjustsIn(Map<String, Object?> settings) {
  final saved = settings[colorAdjustKey];
  if (saved is! Map) {
    return {};
  }
  return {
    for (final MapEntry(:key, :value) in saved.entries)
      if (key is String)
        if (ColorAdjust.fromSaved(value) case final adjust when !adjust.isNone)
          key: adjust,
  };
}

/// What the settings hold for [adjusts].
Map<String, Map<String, double>> colorAdjustsSaved(
  Map<String, ColorAdjust> adjusts,
) => {
  for (final MapEntry(:key, :value) in adjusts.entries)
    if (!value.isNone) key: value.toSaved(),
};

/// A slider's value as the page shows it beside it: -100 to +100.
String colorAdjustText(double value) {
  final shown = (value * 100).round();
  return shown > 0 ? '+$shown' : '$shown';
}
