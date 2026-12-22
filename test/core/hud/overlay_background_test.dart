// How much of a dive computer's picture an overlay shows behind its
// readings (spec §10.260).
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/hud/overlay_background.dart';

void main() {
  test('the picture fades from the page own opacity, never compounds', () {
    final layout = <String, dynamic>{
      'hud_skin': <String, dynamic>{'opacity': 0.8},
    };
    expect(overlayBackgroundOf(layout), 1);
    withOverlayBackground(layout, 0.5);
    final skin = layout['hud_skin'] as Map<String, dynamic>;
    expect(skin['opacity'], closeTo(0.4, 1e-9));
    expect(skin[templateOpacityKey], 0.8);
    expect(overlayBackgroundOf(layout), closeTo(0.5, 1e-9));
    // A second choice starts from the page again.
    withOverlayBackground(layout, 0.25);
    expect(skin['opacity'], closeTo(0.2, 1e-9));
    withOverlayBackground(layout, 1);
    expect(skin['opacity'], closeTo(0.8, 1e-9));
    withOverlayBackground(layout, 0);
    expect(skin['opacity'], 0);
    expect(overlayBackgroundOf(layout), 0);
  });

  test('a page without an opacity has all of its picture', () {
    final layout = <String, dynamic>{};
    withOverlayBackground(layout, 0.75);
    expect((layout['hud_skin'] as Map)['opacity'], 0.75);
    expect(overlayTransparencyLabel(0.75), '25 %');
    expect(overlayTransparencyLabel(1), '0 %');
    expect(overlayTransparencyLabel(0), '100 %');
    expect(overlayTransparencyLabel(0.6), '40 %');
  });
}
