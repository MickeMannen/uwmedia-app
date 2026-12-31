/// How much a video is sharpened after its colour correction (owner,
/// 2026-12-26; roadmap v0.4.0 H2; spec §10.273): chosen on the Color page
/// for videos, as photos are sharpened by their profile. Normal is no
/// sharpening, as before; a stronger level than Sharp is not offered
/// (it drew halos and grain, and doubled the file).
library;

enum VideoSharpness {
  /// None: the video as before.
  normal('normal', 'Normal', 0.0),

  /// Half the photos' amount: a little crisper, the file about a quarter
  /// larger.
  crisp('crisp', 'Crisp', 0.25),

  /// The bundled profiles' photo amount.
  sharp('sharp', 'Sharp', 0.47);

  const VideoSharpness(this.id, this.label, this.amount);

  /// What the settings file holds.
  final String id;

  /// What the Color page calls it.
  final String label;

  /// The unsharp mask's amount: the picture plus this times its
  /// difference from a blur of sigma 1 (0 = none).
  final double amount;
}

/// The setting that holds the last choice ([VideoSharpness.id]).
const videoSharpnessKey = 'color_video_sharpness';

/// The level in force with [settings]: the one chosen, else Normal.
VideoSharpness videoSharpnessIn(Map<String, Object?> settings) {
  final saved = settings[videoSharpnessKey];
  for (final level in VideoSharpness.values) {
    if (level.id == saved) {
      return level;
    }
  }
  return VideoSharpness.normal;
}
