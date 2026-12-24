// A dive time, a no-stop time or a time to surface over 99 minutes, as a
// rebreather has (spec §10.251): on every bundled overlay it stays on the computer's
// screen and off the texts beside it, and one or two digits are drawn as
// large as ever.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/hud/dummy_telemetry.dart';
import 'package:uwmedia_app/core/hud/hud_ops.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/image_size.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';

import '../../helpers/renderer_reference.dart' show ownMaxWidths;

const _root = 'assets/overlays/templates';

void main() {
  final fonts = TtfFonts(
    (file) => File('assets/fonts/$file').readAsBytesSync(),
    inkTables: InkTables.parse(
      File('assets/fonts/ink_tables.bin').readAsBytesSync(),
    ),
  );
  final renderer = HudRenderer(
    fonts,
    HudRules(
      jsonDecode(File('assets/hud_rules.json').readAsStringSync())
          as Map<String, dynamic>,
    ),
  );

  List<TextOp> texts(List<HudOp> ops) => [
    for (final op in ops)
      if (op is TextOp)
        op
      else if (op is BlendOp)
        ...texts(op.ops)
      else if (op is ClippedOp)
        ...texts(op.ops),
  ];

  (double, double, double, double) inkOf(TextOp op) {
    final (x0, y0, x1, y1) = fonts.font(op.size, op.fontFile).getbbox(op.text);
    return (op.x + x0, op.y + y0, op.x + x1, op.y + y1);
  }

  (int, int)? skinSizeOf(File layout) {
    for (
      var folder = layout.parent;
      folder.path.length > _root.length;
      folder = folder.parent
    ) {
      final skin = File('${folder.path}/normal.png');
      if (skin.existsSync()) {
        return imageSize(skin.readAsBytesSync());
      }
    }
    return null;
  }

  /// The overlay with [minutes] of [field]: "ndl", "tts" or "dive_time".
  List<HudOp> draw(File file, String state, String field, int minutes) {
    final layout = stripVariantMarkers(
      // The system's own paths: on Windows a listed file's are with
      // backslashes, and a tank setup's "../normal.json" is found by them.
      loadLayoutFile(
        file.path,
        (path) => File(path).readAsStringSync(),
        context: p.context,
      ),
    );
    final path = file.path;
    final dive = buildDummyDive(
      variant: path.contains('sidemount') ? 'sidemount' : 'single_tank',
      ccr: path.contains('cc') || path.contains('ap_diving'),
    );
    final (waypoint, history) = forcedDive(waypointAt(dive, 600), state);
    // Seconds as wide as they get.
    switch (field) {
      case 'tts':
        waypoint!.tts = minutes * 60;
      case 'ndl':
        waypoint!.ndl = minutes * 60;
      case 'dive_time':
        waypoint!.diveTime = minutes * 60 + 28;
    }
    return renderer.drawHud(
      frameWidth: 3840,
      frameHeight: 2160,
      layout: layout,
      waypoint: waypoint,
      waypoints: history,
      skinSize: skinSizeOf(file),
    );
  }

  List<TextOp> shown(List<HudOp> ops, int minutes) => [
    for (final op in texts(ops))
      if (op.text.startsWith('$minutes')) op,
  ];

  final layouts = [
    for (final file in Directory(_root).listSync(recursive: true))
      if (file is File &&
          file.path.endsWith('.json') &&
          !file.path.endsWith('manifest.json'))
        file,
  ];

  // 186, as no pressure of the sample dive reads the same.
  test('186 minutes: on the screen, and on no other text', () {
    final wrong = <String>[];
    var checked = 0;
    for (final file in layouts) {
      final layout = loadLayoutFile(
        file.path,
        (path) => File(path).readAsStringSync(),
        context: p.context,
      );
      final screen = (layout['hud_skin'] as Map<String, dynamic>)['screen'];
      for (final (state, field) in [
        ('normal', 'ndl'),
        ('deco', 'tts'),
        for (final state in ['normal', 'deco', 'safety_stop', 'clear'])
          (state, 'dive_time'),
      ]) {
        final ops = draw(file, state, field, 186);
        final skin = ops.whereType<SkinOp>().firstOrNull;
        for (final op in shown(ops, 186)) {
          checked++;
          final (x0, y0, x1, y1) = inkOf(op);
          final what = '${file.path} $state $field "${op.text}"';
          if (skin != null && screen is Map<String, dynamic>) {
            final left = skin.x + skin.width * (screen['x0'] as num);
            final right = skin.x + skin.width * (screen['x1'] as num);
            if (x0 < left || x1 > right) {
              wrong.add('$what: cut off');
            }
          }
          for (final other in texts(ops)) {
            // The time's own small seconds end where it begins.
            if (identical(other, op) ||
                other.text.trim().isEmpty ||
                (field == 'dive_time' && other.text == ':28')) {
              continue;
            }
            final (a0, b0, a1, b1) = inkOf(other);
            if (x0 < a1 && a0 < x1 && y0 < b1 && b0 < y1) {
              wrong.add('$what: on "${other.text}"');
            }
          }
          // Nor on a drawn shape: a Petrel's ascent arrows.
          for (final shape in ops.whereType<PolygonOp>()) {
            final xs = [for (final p in shape.points) p.$1];
            final ys = [for (final p in shape.points) p.$2];
            if (x0 < xs.reduce(math.max) &&
                xs.reduce(math.min) < x1 &&
                y0 < ys.reduce(math.max) &&
                ys.reduce(math.min) < y1) {
              wrong.add('$what: on a shape');
              break;
            }
          }
        }
      }
    }
    expect(checked, greaterThan(40));
    expect(wrong, isEmpty);
  });

  test('one and two digits keep their size, three are smaller', () {
    for (final MapEntry(key: folder, value: widths) in ownMaxWidths.entries) {
      final file = File('$_root/$folder/normal.json');
      for (final field in widths.keys) {
        int sizeOf(int minutes) =>
            shown(draw(file, 'deco', field, minutes), minutes).last.size;
        final reason = '$folder $field';
        final size = sizeOf(88);
        expect(sizeOf(77), size, reason: reason);
        expect(sizeOf(186), lessThan(size), reason: reason);
        expect(sizeOf(186), greaterThan(size * 0.65), reason: reason);
      }
    }
  });
}
