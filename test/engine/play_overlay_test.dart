// The overlays on a frame that is played (spec §10.190) against the
// overlays as a run draws them on a picture (PhotoRun.overlaid, the still
// frame's and a photo's way): the same pixels.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/hud/dummy_telemetry.dart';
import 'package:uwmedia_app/core/hud/hud_fonts.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/engine/photo_run.dart';
import 'package:uwmedia_app/hud/hud_layer_stream.dart';
import 'package:uwmedia_app/hud/hud_painter.dart';

const _templates = 'assets/overlays/templates';

void main() {
  testWidgets('a played frame has the overlays where and as a run draws '
      'them, to a level of 255', (tester) async {
    await tester.runAsync(() async {
      for (final family in fontRegistry.values) {
        for (final file in family.values) {
          await (FontLoader(fontFamilyOf(file))..addFont(
                Future.value(
                  ByteData.sublistView(
                    File('assets/fonts/$file').readAsBytesSync(),
                  ),
                ),
              ))
              .load();
        }
      }
      final fonts = TtfFonts(
        (file) => File('assets/fonts/$file').readAsBytesSync(),
        inkTables: InkTables.parse(
          File('assets/fonts/ink_tables.bin').readAsBytesSync(),
        ),
      );
      final run = PhotoRun(
        renderer: HudRenderer(
          fonts,
          HudRules(
            jsonDecode(File('assets/hud_rules.json').readAsStringSync())
                as Map<String, dynamic>,
          ),
        ),
        painter: HudPainter(fonts),
      );
      HudLayerSource layer(String page, double x, double y, double scale) =>
          HudLayerSource(
            loadLayoutFile(
              '$_templates/$page/normal.json',
              (path) => File(path).readAsStringSync(),
            ),
            skinBytes: File('$_templates/$page/normal.png').readAsBytesSync(),
            placement: (x: x, y: y, scale: scale),
          );
      // Two overlays at places of their own, one of them see-through in
      // parts (a watch's round picture).
      final layers = [
        layer('garmin/mk3i/main', 0.05, 0.5, 0.6),
        layer('shearwater/peregrine/main', 0.55, 0.1, 0.5),
      ];
      final dive = buildDummyDive();
      final sample = dive.shown(dive.waypoints[dive.waypoints.length ~/ 3]);

      // A frame as it is played: 960 wide, a picture with colour in it.
      const w = 960;
      const h = 540;
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawRect(
        const ui.Rect.fromLTWH(0, 0, 960, 540),
        ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset.zero,
            const ui.Offset(960, 540),
            [const ui.Color(0xFF0B4F6C), const ui.Color(0xFFE8C170)],
          ),
      );
      final scene = recorder.endRecording();
      final frame = await scene.toImage(w, h);
      scene.dispose();

      Future<Uint8List> rgba(ui.Image image) async =>
          (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!
              .buffer
              .asUint8List();

      // As a run draws them on the picture.
      final drawn = await run.overlaid(frame, layers, sample, dive.waypoints);
      // As a played frame gets them: their own picture, laid over.
      final picture = await overlayPicture(
        w,
        h,
        (clear) => run.overlaid(clear, layers, sample, dive.waypoints),
      );
      final played = await laidOver(frame, picture);

      final a = await rgba(drawn);
      final b = await rgba(played);
      final plain = await rgba(frame);
      expect(b.length, a.length);
      var most = 0;
      var changed = 0;
      for (var i = 0; i < a.length; i++) {
        final d = (a[i] - b[i]).abs();
        if (d > most) {
          most = d;
        }
        if (i % 4 == 0 && (a[i] != plain[i] || a[i + 1] != plain[i + 1])) {
          changed++;
        }
      }
      // The overlays are there (a fair share of the picture is theirs),
      // and no pixel differs by more than a level: the rounding of a
      // see-through edge laid over in two steps.
      expect(changed, greaterThan(w * h ~/ 20));
      expect(most, lessThanOrEqualTo(1));
      for (final image in [frame, drawn, picture, played]) {
        image.dispose();
      }
    });
  });
}
