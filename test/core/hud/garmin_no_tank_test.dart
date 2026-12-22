// Garmin's pages without a transmitter (spec §10.254): the tank setup "No
// tank" on both computers, and every rebreather page, on which a Descent takes none.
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

import 'template_tree_test.dart' show bundledFolder;

const _assets = 'assets/overlays/templates';

/// What only a transmitter gives.
final _ofTank = RegExp(
  'tank|pressure_sac|volume_sac|air_remaining|rmv|custom:(VSAC|PSAC|ATR)',
);

void main() {
  final tree = TemplateTree(bundled: bundledFolder());
  final renderer = HudRenderer(
    TtfFonts(
      (file) => File('assets/fonts/$file').readAsBytesSync(),
      inkTables: InkTables.parse(
        File('assets/fonts/ink_tables.bin').readAsBytesSync(),
      ),
    ),
    HudRules(
      jsonDecode(File('assets/hud_rules.json').readAsStringSync())
          as Map<String, dynamic>,
    ),
  );

  String fileOf(String computer, String page, [String? variant]) => tree
      .resolveState('garmin', computer, page, variant: variant)!
      .replaceFirst('bundled/', '$_assets/');

  Map<String, dynamic> layoutOf(
    String computer,
    String page, [
    String? variant,
  ]) => loadLayoutFile(
    fileOf(computer, page, variant),
    (file) => File(file).readAsStringSync(),
  );

  List<String> shown(
    String computer,
    String page, {
    String? variant,
    bool ccr = false,
  }) {
    final file = fileOf(computer, page, variant);
    final layout = layoutOf(computer, page, variant);
    final skin = (layout['hud_skin'] as Map<String, dynamic>)['path'];
    final dive = buildDummyDive(ccr: ccr);
    return [
      for (final op in renderer.drawHud(
        frameWidth: 1920,
        frameHeight: 1080,
        layout: layout,
        waypoint: waypointAt(dive, 600),
        waypoints: dive.waypoints,
        skinSize: imageSize(
          File('${File(file).parent.path}/$skin').readAsBytesSync(),
        ),
      ))
        if (op is TextOp) op.text,
    ];
  }

  test('No Tank and the rebreather pages have nothing of a tank', () {
    var pages = 0;
    for (final computer in ['mk3i', 'x50i']) {
      final manifest = tree.brands['garmin']![computer]!;
      for (final page
          in (manifest['pages'] as List<dynamic>)
              .cast<Map<String, dynamic>>()) {
        final variants = page['variants'] as List<dynamic>;
        final ccr = page['dive'] == 'ccr';
        if (!ccr && !variants.contains('no_tank')) {
          continue;
        }
        final id = page['id'] as String;
        // No choice of a tank setup on a rebreather page.
        expect(
          variants,
          ccr ? isEmpty : ['no_tank', 'single_tank', 'sidemount'],
          reason: '$computer/$id',
        );
        final skin =
            layoutOf(computer, id, ccr ? null : 'no_tank')['hud_skin']
                as Map<String, dynamic>;
        for (final elem
            in (skin['linked_elements'] as List<dynamic>)
                .cast<Map<String, dynamic>>()) {
          expect('${elem['field']}', isNot(matches(_ofTank)), reason: id);
        }
        pages++;
      }
    }
    expect(pages, 7);
  });

  test('a dive without a transmitter', () {
    final dive = buildDummyDive();
    expect(hasNoTankPressure(dive), isFalse);
    for (final wp in dive.waypoints) {
      for (final tank in wp.tanks.values) {
        tank.pressureBar = null;
      }
    }
    expect(hasNoTankPressure(dive), isTrue);
    expect(hasNoTankPressure(null), isFalse);
  });

  test('what stands there instead', () {
    expect(
      shown('x50i', 'main', variant: 'no_tank'),
      containsAll([
        'CURRENT GAS', 'PO2', 'TTS', 'MAX. DEPTH', 'BATT.', '87', '%', //
        'TOD', '10:10', 'TEMP.', '23',
      ]),
    );
    for (final page in ['main', 'standard']) {
      expect(
        shown('mk3i', page, variant: 'no_tank'),
        containsAll(['TIME OF DAY', '10:10', 'BATTERY', '87', '%']),
      );
    }
    expect(
      shown('x50i', 'cc', ccr: true),
      containsAll(['TTS', 'MAX. DEPTH', 'DILUENT PO2', 'TEMP.']),
    );
    for (final page in ['cc', 'standard_cc']) {
      expect(shown('mk3i', page, ccr: true), containsAll(['CNS', 'TTS', 'CC']));
    }
  });
}
