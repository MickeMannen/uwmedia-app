// The Halcyon Symbios without tank pods (owner, 2026-12-22; spec §10.259):
// every page that shows a tank pressure has the tank setup "No tank", the
// pages that had none a second one with the tanks, and a picker starts on
// the tanks.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';

import 'template_tree_test.dart' show bundledFolder;

const _assets = 'assets/overlays/templates';

/// What only a tank pod gives, and its labels.
const _ofTank = {
  'primary_tank_pressure',
  'secondary_tank_pressure',
  'unit:pressure',
  'custom:D.',
  'custom:O2',
};

void main() {
  final tree = TemplateTree(bundled: bundledFolder());

  Set<String> fieldsOf(String computer, String page, String? variant) {
    final path = tree
        .resolveState('halcyon', computer, page, variant: variant)!
        .replaceFirst('bundled/', '$_assets/');
    final layout = stripVariantMarkers(
      loadLayoutFile(path, (file) => File(file).readAsStringSync()),
    );
    return {
      for (final e
          in ((layout['hud_skin'] as Map<String, dynamic>)['linked_elements']
                  as List<dynamic>)
              .cast<Map<String, dynamic>>())
        e['field'] as String,
    };
  }

  test('each page with a tank pressure has No tank, which shows none', () {
    final checked = <String>[];
    for (final computer in ['symbios', 'symbios_hud']) {
      final manifest = tree.brands['halcyon']![computer]!;
      for (final page
          in (manifest['pages'] as List<dynamic>)
              .cast<Map<String, dynamic>>()) {
        final id = page['id'] as String;
        final variants = (page['variants'] as List<dynamic>).cast<String>();
        final withTanks = [
          for (final v in variants.isEmpty ? [null] : variants)
            if (v != 'no_tank') fieldsOf(computer, id, v),
        ];
        if (!withTanks.any((f) => f.any(_ofTank.contains))) {
          expect(variants, isNot(contains('no_tank')), reason: id);
          continue;
        }
        expect(variants, contains('no_tank'), reason: '$computer/$id');
        final none = fieldsOf(computer, id, 'no_tank');
        expect(none.intersection(_ofTank), isEmpty, reason: '$computer/$id');
        // What does not come from a tank stays.
        final kept = defaultVariant(variants);
        expect(
          fieldsOf(computer, id, kept).difference(_ofTank),
          none,
          reason: '$computer/$id',
        );
        checked.add('$computer/$id');
      }
    }
    // Six on the Handset, three on the HUD.
    expect(checked, hasLength(9));
  });

  test('a page that had no tank setup keeps its tanks, as "With tanks"', () {
    for (final (computer, page) in const [
      ('symbios_hud', 'ccr_main'),
      ('symbios_hud', 'ccr_simple'),
      ('symbios', 'ccr_detail'),
    ]) {
      final variants =
          (tree.page('halcyon', computer, page)!['variants'] as List<dynamic>)
              .cast<String>();
      expect(variants, ['no_tank', 'tanks']);
      expect(variantDisplayName('tanks'), 'With tanks');
      expect(defaultVariant(variants), 'tanks');
    }
  });

  test('a picker starts on the tanks, never on No tank', () {
    expect(
      defaultVariant(['no_tank', 'single_tank', 'sidemount']),
      'single_tank',
    );
    expect(defaultVariant(['no_tank', 'tanks']), 'tanks');
    expect(defaultVariant(['no_tank', 'zebra']), 'zebra');
    expect(defaultVariant(['no_tank']), 'no_tank');
    expect(defaultVariant([]), isNull);
  });
}
