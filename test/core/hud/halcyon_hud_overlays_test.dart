// The Halcyon Symbios HUD's overlay (spec §10.249), which the Python app
// does not have: what each page shows on open circuit, in deco, with two
// tanks and on a rebreather, and the bars along its curved scales.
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
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

import 'template_tree_test.dart' show bundledFolder;

const _assets = 'assets/overlays/templates';
const _skinSize = (1000, 1000);
const _white = (255, 255, 255);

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

  // A page with tank setups, opened without one, is opened as a picker
  // opens it: with its tanks (spec §10.259).
  Map<String, dynamic> layoutOf(String page, [String? variant]) {
    final variants =
        (tree.page('halcyon', 'symbios_hud', page)!['variants']
                as List<dynamic>)
            .cast<String>();
    return stripVariantMarkers(
      loadLayoutFile(
        tree
            .resolveState(
              'halcyon',
              'symbios_hud',
              page,
              variant: variant ?? defaultVariant(variants),
            )!
            .replaceFirst('bundled/', '$_assets/'),
        (file) => File(file).readAsStringSync(),
      ),
    );
  }

  List<T> all<T extends HudOp>(List<HudOp> ops) => [
    for (final op in ops)
      if (op is T) op else if (op is BlendOp) ...all<T>(op.ops),
  ];

  List<HudOp> ops(
    String page,
    String state, {
    String? variant,
    bool ccr = false,
    int seconds = 600,
    bool noSetpoint = false,
  }) {
    final dive = buildDummyDive(variant: variant ?? 'single_tank', ccr: ccr);
    if (noSetpoint) {
      for (final waypoint in dive.waypoints) {
        waypoint.setpoint = null;
      }
    }
    final (waypoint, history) = forcedDive(waypointAt(dive, seconds), state);
    return renderer.drawHud(
      frameWidth: 3840,
      frameHeight: 2160,
      layout: layoutOf(page, variant),
      waypoint: waypoint,
      waypoints: history,
      skinSize: _skinSize,
    );
  }

  Set<String> words(List<HudOp> ops) => {
    for (final op in all<TextOp>(ops)) op.text,
  };

  test('a computer of its own beside the Handset, each page with its skin', () {
    final manifest = tree.brands['halcyon']!['symbios_hud']!;
    expect(manifest['model'], 'Symbios HUD');
    final pages = [
      for (final page in manifest['pages'] as List<dynamic>)
        (page as Map<String, dynamic>)['id'] as String,
    ];
    expect(pages, ['main', 'info', 'ccr_main', 'ccr_simple']);
    for (final page in pages) {
      final file = File('$_assets/halcyon/symbios_hud/$page/normal.png');
      expect(imageSize(file.readAsBytesSync()), _skinSize, reason: page);
    }
  });

  test('the compass is on every screen but the info one', () {
    for (final (page, variant) in [
      ('main', 'single_tank'),
      ('main', 'sidemount'),
      ('ccr_main', null),
      ('ccr_simple', null),
    ]) {
      final tape = all<ClippedOp>(
        ops(page, 'normal', variant: variant, ccr: variant == null),
      );
      expect(tape, hasLength(1), reason: page);
      expect(all<TextOp>(tape.single.ops), isNotEmpty, reason: page);
    }
    expect(all<ClippedOp>(ops('info', 'normal')), isEmpty);
  });

  test('main: NDL, in deco STOP and TTS, at the safety stop SAFETY', () {
    final normal = words(ops('main', 'normal', variant: 'single_tank'));
    expect(normal, containsAll(['DEPTH', 'TIME', 'NX32', 'NDL', '7', 'ASC']));
    expect(normal, isNot(contains('TTS')));
    final deco = words(ops('main', 'deco', variant: 'single_tank'));
    expect(deco, containsAll(['STOP', '6', 'TTS', '10']));
    expect(deco, isNot(contains('NDL')));
    expect(
      words(ops('main', 'safety_stop', variant: 'single_tank')),
      contains('SAFETY'),
    );
  });

  test('sidemount: both pressures, and no ascent speed', () {
    final said = words(ops('main', 'normal', variant: 'sidemount'));
    expect(said, containsAll(['◀', '▶', 'GAS', '158', '177']));
    expect(said, isNot(contains('ASC')));
  });

  test('CCR: the three sensors, or PO2 over their average', () {
    final waypoint = waypointAt(buildDummyDive(ccr: true), 600)!;
    final cells = [
      for (final cell in [waypoint.po2_1, waypoint.po2_2, waypoint.po2_3])
        cell!.toStringAsFixed(2),
    ];
    final main = words(ops('ccr_main', 'normal', ccr: true));
    expect(main, containsAll([...cells, 'CC', 'SP', '1.3', '18/45']));
    final simple = words(ops('ccr_simple', 'normal', ccr: true));
    expect(simple, containsAll(['PO2', waypoint.po2!.toStringAsFixed(2)]));
    expect(simple, isNot(contains(cells.first)));
    // On bailout there is no setpoint.
    final out = words(ops('ccr_main', 'normal', ccr: true, seconds: 1300));
    expect(out, contains('BO'));
    expect(out, isNot(contains('SP')));
  });

  test('CCR: no SP without a setpoint in the log, as on a HUD without its '
      'own CCR (a user report, 2026-12-24)', () {
    for (final page in ['ccr_main', 'ccr_simple']) {
      final said = words(ops(page, 'normal', ccr: true, noSetpoint: true));
      expect(said, containsAll(['DEPTH', 'TIME', 'CC']), reason: page);
      expect(said, isNot(contains('SP')), reason: page);
      expect(said, isNot(contains('--')), reason: page);
    }
  });

  test('CCR: after the mode the O2 % over the He %, not 18/45 '
      '(manual p.24-26; a user report, 2026-12-24)', () {
    for (final page in ['ccr_main', 'ccr_simple']) {
      final texts = all<TextOp>(ops(page, 'normal', ccr: true));
      TextOp one(String text) => texts.singleWhere(
        (op) => op.text == text,
        orElse: () {
          fail('$page: no $text');
        },
      );
      final (mode, o2, he) = (one('CC'), one('18'), one('45'));
      expect(o2.y, lessThan(he.y), reason: page);
      expect(o2.x, greaterThan(mode.x), reason: page);
      expect((o2.x - he.x).abs(), lessThan(1), reason: page);
    }
    // Air reads 21 over 00.
    final air = Waypoint(
      timestamp: naive(2000),
      timeSinceStart: 0,
      gasO2Percent: 21,
    );
    expect((air.gasO2, air.gasHe), ('21', '00'));
    expect((Waypoint(timestamp: naive(2000), timeSinceStart: 0).gasO2), '--');
  });

  test('the bars fill along the curves from the foot up', () {
    final arcs = [
      for (final op in all<ArcOp>(ops('main', 'normal', variant: 'sidemount')))
        if (op.color == _white) op,
    ];
    expect(arcs, hasLength(2));
    final [left, right] = arcs;
    // 158 and 177 of 300 bar over 55 degrees; the feet at 153 and 27.
    expect(left.start, closeTo(153, 0.01));
    expect(left.end - left.start, closeTo(55 * 158 / 300, 0.3));
    expect(right.end % 360, closeTo(27, 0.01));
    expect(right.end - right.start, closeTo(55 * 177 / 300, 0.3));
  });
}
