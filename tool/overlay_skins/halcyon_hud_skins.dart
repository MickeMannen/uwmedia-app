// Draws the skins of the Halcyon Symbios HUD's overlay pages
// (assets/overlays/templates/halcyon/symbios_hud/<page>/normal.png).
//
//   flutter test tool/overlay_skins/halcyon_hud_skins.dart
//
// The HUD is a small display in front of the diver's eye, so there is no
// case: the skin is its black square, with what never changes on it. That
// is the two curved scales, the blue band behind the compass (its ticks
// and numbers are the `compass` element's) and, on the info screen, the
// three lines. All of it is drawn here; the places are
// measured on the manual's figures (Symbios HUD manual v2.1.26, 244 px
// square) and scaled to a skin of 1000 px. A layout names them as shares
// of this size, so change the two together.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

const _out = 'assets/overlays/templates/halcyon/symbios_hud';
const _size = 1000;

/// A pixel of the manual's figures on the skin.
const _px = _size / 244;

const _white = ui.Color(0xFFFFFFFF);

/// The scales' curve: a circle through the bars' outer edge, its middle
/// for the left one, in figure pixels. The right one is its mirror image.
/// The layouts' arcs follow the same circle.
const _radius = 259.0;
const _middle = ui.Offset(266, 125);

/// The compass band, in figure pixels.
const _band = ui.Rect.fromLTRB(37, 7, 207, 51);

/// The figure's ticks: every 8 px from 10.5 down, every fifth a thick one.
void _scales(ui.Canvas canvas) {
  for (var i = 0; i < 29; i++) {
    final y = 10.5 + 8 * i;
    final thick = i % 5 == 4;
    final dy = y - _middle.dy;
    final curve = _middle.dx - math.sqrt(_radius * _radius - dy * dy);
    final paint = ui.Paint()..color = _white;
    final inner = curve - 1.5;
    final tick = ui.Rect.fromLTRB(
      math.max(1.5, inner - (thick ? 7.5 : 5.5)),
      y - (thick ? 1.4 : 0.5),
      inner,
      y + (thick ? 1.4 : 0.5),
    );
    canvas
      ..drawRect(tick, paint)
      ..drawRect(
        ui.Rect.fromLTRB(
          243 - tick.right,
          tick.top,
          243 - tick.left,
          y + (thick ? 1.4 : 0.5),
        ),
        paint,
      );
  }
}

void _compassBand(ui.Canvas canvas) {
  const blue = ui.Color(0xFF0018FF);
  const dark = ui.Color(0xFF00081E);
  canvas.drawRect(
    _band,
    ui.Paint()
      ..shader = ui.Gradient.linear(
        _band.centerLeft,
        _band.centerRight,
        const [dark, blue, blue, dark],
        const [0, 0.3, 0.75, 1],
      ),
  );
}

void main() {
  testWidgets('the Halcyon Symbios HUD skins, drawn', (tester) async {
    await tester.runAsync(() async {
      for (final page in ['main', 'ccr_main', 'ccr_simple', 'info']) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder)
          ..scale(_px)
          ..clipRRect(
            ui.RRect.fromLTRBR(0, 0, 244, 244, const ui.Radius.circular(12)),
          )
          ..drawPaint(ui.Paint()..color = const ui.Color(0xFF000000));
        if (page == 'info') {
          for (final y in const [69.5, 131.5, 193.5]) {
            canvas.drawLine(
              ui.Offset(9, y),
              ui.Offset(235, y),
              ui.Paint()
                ..color = const ui.Color(0xFF808080)
                ..strokeWidth = 1,
            );
          }
        } else {
          _scales(canvas);
          _compassBand(canvas);
        }
        final image = await recorder.endRecording().toImage(_size, _size);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        File('$_out/$page/normal.png')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
  });
}
