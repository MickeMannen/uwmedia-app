// The Designer's box of an element that shows nothing now is its name,
// fitted to the value's place (owner, 2026-12-22; spec §10.258): on every
// bundled page and tank setup it stays on the device's screen, where a long
// name at full size ran far past it ("ndl before clear is way out of the
// screen").
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/hud/hud_designer.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/image_size.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';

import '../../helpers/renderer_reference.dart' show withoutParents;
import 'template_tree_test.dart' show bundledFolder;

void main() {
  final fonts = TtfFonts(
    (file) => File('assets/fonts/$file').readAsBytesSync(),
    inkTables: InkTables.parse(
      File('assets/fonts/ink_tables.bin').readAsBytesSync(),
    ),
  );
  HudRenderer renderer() => HudRenderer(
    fonts,
    HudRules(
      jsonDecode(File('assets/hud_rules.json').readAsStringSync())
          as Map<String, dynamic>,
    ),
  );
  final designer = HudDesigner(renderer());
  final tree = TemplateTree(bundled: bundledFolder());

  test('an empty element is boxed on the screen, on every page', () {
    final wrong = <String>[];
    var boxes = 0;
    for (final MapEntry(key: brand, value: computers) in tree.brands.entries) {
      for (final MapEntry(key: computer, value: manifest)
          in computers.entries) {
        for (final page
            in (manifest['pages'] as List<dynamic>)
                .cast<Map<String, dynamic>>()) {
          final variants = (page['variants'] as List<dynamic>).cast<String>();
          for (final variant in variants.isEmpty ? [null] : variants) {
            final path = tree
                .resolveState(
                  brand,
                  computer,
                  page['id'] as String,
                  variant: variant,
                )!
                .replaceFirst('bundled/', 'assets/overlays/templates/');
            final layout = stripVariantMarkers(
              loadLayoutFile(path, (file) => File(file).readAsStringSync()),
            );
            final skin = layout['hud_skin'] as Map<String, dynamic>;
            final screen = skin['screen'] as Map<String, dynamic>?;
            if (skin['type'] == 'shape' || screen == null) {
              continue;
            }
            final (w, h) = imageSize(
              File(withoutParents('${File(path).parent.path}/${skin['path']}'))
                  .readAsBytesSync(),
            )!;
            final left = (screen['x0'] as num) * w;
            final right = (screen['x1'] as num) * w;
            for (final elem
                in (skin['linked_elements'] as List<dynamic>)
                    .cast<Map<String, dynamic>>()) {
              final field = elem['field'] as String? ?? '';
              if (field.startsWith('custom:') || elem['type'] != null) {
                continue;
              }
              boxes++;
              final (x0, _, x1, _) = designer.elementNativeBounds(elem, w, h);
              // A little past the edge is a value's own reach (a unit, a
              // wide digit); the names went a third of the screen past it.
              final past = [
                left - x0,
                x1 - right,
              ].reduce((a, b) => a > b ? a : b);
              if (past > 0.03 * w) {
                wrong.add(
                  '$brand/$computer/${page['id']}/${variant ?? ''} $field: '
                  '${(past / w * 100).round()} % of the width past the screen',
                );
              }
            }
          }
        }
      }
    }
    expect(boxes, greaterThan(500));
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('a value is boxed as it is drawn, and Python boxed the name whole', () {
    final elem = <String, dynamic>{
      'field': 'ndl_before_clear',
      'rel_x': 0.5,
      'rel_y': 0.5,
      'font_size': 128,
      'align': 'right',
    };
    final (n0, _, n1, _) = designer.elementNativeBounds(elem, 1000, 500);
    final (v0, _, v1, _) = designer.elementNativeBounds(
      elem,
      1000,
      500,
      text: '99',
    );
    final (d0, _, d1, _) = designer.elementNativeBounds(
      elem,
      1000,
      500,
      text: '999',
    );
    // The name: no wider than three digits.
    expect(n1 - n0, lessThanOrEqualTo(d1 - d0 + 1));
    // A value as before.
    expect(v1 - v0, lessThan(d1 - d0));
    final python = HudDesigner(renderer()..pythonCrowding = true);
    final (p0, _, p1, _) = python.elementNativeBounds(elem, 1000, 500);
    expect(p1 - p0, greaterThan(2 * (d1 - d0)));
    // With a max_width of its own, the name fits that.
    final (m0, _, m1, _) = designer.elementNativeBounds(
      {...elem, 'max_width': 100},
      1000,
      500,
    );
    expect(m1 - m0, lessThanOrEqualTo(101));
  });
}
