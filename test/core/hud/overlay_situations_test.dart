// Every bundled overlay page in the situations of the pictures made before a
// release (spec §10.253, §10.255): no text is cut off at the screen's edge
// or stands on another one. A new kind of fault gets a situation of its own
// in test/helpers/overlay_situations.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/hud/dummy_telemetry.dart';
import 'package:uwmedia_app/core/hud/hud_ops.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/image_size.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/core/units/units.dart';

import '../../helpers/overlay_situations.dart';
import '../../helpers/renderer_reference.dart' show withoutParents;
import 'template_tree_test.dart' show bundledFolder;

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
  final tree = TemplateTree(bundled: bundledFolder());

  for (final MapEntry(key: brand, value: computers) in tree.brands.entries) {
    for (final MapEntry(key: computer, value: manifest) in computers.entries) {
      test('$brand/$computer', () {
        final wrong = <String>[];
        var cells = 0;
        for (final page
            in (manifest['pages'] as List<dynamic>)
                .cast<Map<String, dynamic>>()) {
          final id = page['id'] as String;
          final ccr = isCcrPage(brand, id);
          final variants = (page['variants'] as List<dynamic>).cast<String>();
          for (final variant in variants.isEmpty ? [null] : variants) {
            final path = tree
                .resolveState(brand, computer, id, variant: variant)!
                .replaceFirst('bundled/', 'assets/overlays/templates/');
            final layout = stripVariantMarkers(
              loadLayoutFile(path, (file) => File(file).readAsStringSync()),
            );
            final skin = layout['hud_skin'] as Map<String, dynamic>;
            final size = skin['type'] == 'shape'
                ? null
                : imageSize(
                    File(
                      withoutParents(
                        '${File(path).parent.path}/${skin['path']}',
                      ),
                    ).readAsBytesSync(),
                  );
            for (final situation in overlaySituations) {
              if (situation.onlyCcr && !ccr) {
                continue;
              }
              final dive = buildDummyDive(variant: variant, ccr: ccr);
              final (waypoint, history) = forcedDive(
                waypointAt(dive, 600),
                situation.state,
              );
              situation.change?.call(waypoint!);
              final ops = renderer.drawHud(
                frameWidth: 3840,
                frameHeight: 2160,
                layout: layout,
                waypoint: waypoint,
                waypoints: history ?? dive.waypoints,
                skinSize: size,
                units: situation.imperial
                    ? UnitSystem.imperial
                    : UnitSystem.metric,
              );
              cells++;
              for (final fault in wrongTexts(
                fonts,
                ops,
                ops.whereType<SkinOp>().single,
                skin['screen'],
              )) {
                wrong.add('$id ${variant ?? ''}, ${situation.title}: $fault');
              }
            }
          }
        }
        expect(cells, greaterThan(8));
        expect(wrong, isEmpty, reason: wrong.join('\n'));
      });
    }
  }
}
