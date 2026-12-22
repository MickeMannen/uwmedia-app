/// The picture transparency last chosen for each dive computer page,
/// shared by the Color page and the Overlay Generator (owner, 2026-12-22;
/// spec §10.260): judged once on the Color page over a real frame, it is
/// where the same page starts in the Generator, and the other way round.
library;

import 'package:uwmedia_app/core/config/config_store.dart';

/// The field of the config that keeps them: "brand/computer/page" to the
/// share of the picture kept (1 solid, 0 none of it).
const overlayTransparencyField = 'overlay_transparency_by_page';

String? _keyOf(Map<String, String>? choice) {
  final brand = choice?['brand'];
  final computer = choice?['computer'];
  final page = choice?['page'];
  return brand == null || computer == null || page == null
      ? null
      : '$brand/$computer/$page';
}

/// The share kept last for the page of [choice]; `null` when none was.
double? rememberedBackground(ConfigStore config, Map<String, String>? choice) {
  final key = _keyOf(choice);
  final kept = config.fields()[overlayTransparencyField];
  final value = key != null && kept is Map ? kept[key] : null;
  return value is num ? value.toDouble().clamp(0.0, 1.0) : null;
}

/// Keeps [background] for the page of [choice]. A config that cannot be
/// written only keeps nothing.
void rememberBackground(
  ConfigStore config,
  Map<String, String>? choice,
  double background,
) {
  final key = _keyOf(choice);
  if (key == null) {
    return;
  }
  final kept = config.fields()[overlayTransparencyField];
  try {
    config.setField(overlayTransparencyField, {
      if (kept is Map)
        for (final MapEntry(:key, :value) in kept.entries)
          if (key is String && value is num) key: value,
      key: background,
    });
  } on Object {
    // Only not kept.
  }
}
