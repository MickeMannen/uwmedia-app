/// How much of a dive computer's picture (its skin) an overlay shows, set
/// for each overlay on the Color page and in the Overlay Generator (owner,
/// 2026-12-22: "should we add that when adding Overlays to photo and
/// videos you can make them transparent"; spec §10.260). The readings are
/// drawn at full strength whatever is chosen; only the picture behind them
/// fades, through the skin's `opacity`, which every renderer already
/// takes.
library;

/// The pick as the pages name it, its transparency (owner, 2026-12-22:
/// "use transparency instead of background, transparency 0% means
/// solid"): a [background] of 1 is "0 %", of 0 "100 %".
String overlayTransparencyLabel(double background) =>
    '${((1 - background) * 100).round()} %';

/// The page's own opacity, kept in a working copy beside the one in force.
const String templateOpacityKey = 'template_opacity';

/// [layout] with its skin shown at [background] of the page's own opacity:
/// that opacity is kept under [templateOpacityKey] the first time, so a
/// second choice starts from the page again and never from the first.
/// Changes [layout] and gives it back.
Map<String, dynamic> withOverlayBackground(
  Map<String, dynamic> layout,
  double background,
) {
  final skin = (layout['hud_skin'] ??= <String, dynamic>{});
  if (skin is! Map<String, dynamic>) {
    return layout;
  }
  final own = skin[templateOpacityKey] ?? skin['opacity'];
  final base = own is num ? own.toDouble() : 1.0;
  skin[templateOpacityKey] = base;
  skin['opacity'] = base * background.clamp(0.0, 1.0);
  return layout;
}

/// The background a working copy is drawn with: its opacity over the
/// page's own, or 1 when it was never set.
double overlayBackgroundOf(Map<String, dynamic> layout) {
  final skin = layout['hud_skin'];
  if (skin is! Map) {
    return 1;
  }
  final base = skin[templateOpacityKey];
  final now = skin['opacity'];
  if (base is! num || now is! num || base <= 0) {
    return 1;
  }
  return (now / base).clamp(0.0, 1.0).toDouble();
}
