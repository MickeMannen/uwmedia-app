// AP Diving's 2020VISION Colour Display, which the Python app does not
// have: the dive screen and the oxygen exposure screen of the rebreather's
// wrist display, made from its manuals on a skin of
// tool/overlay_skins/ap_skins.dart.
// What each shows on the loop, in deco and on open circuit; the colours of
// the SMART theme; no safety stop.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/hud/dummy_telemetry.dart';
import 'package:uwmedia_app/core/hud/hud_ops.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/image_size.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';
import 'package:uwmedia_app/core/hud/true_size.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';

import 'template_tree_test.dart' show bundledFolder;

const _assets = 'assets/overlays/templates';
const _folder = '$_assets/ap_diving/vision2020';

/// The skin's size in pixels, the same for both pages.
const _skinSize = (1000, 617);
const _frame = (3840, 2160);

/// The SMART theme's colours (manual p.17-18).
const _white = (255, 255, 255);
const _grey = (168, 168, 168);
const _green = (0, 224, 0);
const _yellow = (255, 212, 0);
const _black = (0, 0, 0);

const _pages = ['dive', 'oxygen_exposure'];

void main() {
  final tree = TemplateTree(bundled: bundledFolder());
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

  Map<String, dynamic> layoutOf(String page) {
    final path = tree.resolveState('ap_diving', 'vision2020', page)!;
    return stripVariantMarkers(
      loadLayoutFile(
        path.replaceFirst('bundled/', '$_assets/'),
        (file) => File(file).readAsStringSync(),
      ),
    );
  }

  List<T> all<T extends HudOp>(List<HudOp> ops) => [
    for (final op in ops)
      if (op is T) op else if (op is BlendOp) ...all<T>(op.ops),
  ];

  List<HudOp> draw(String page, Waypoint? waypoint, List<Waypoint>? history) =>
      renderer.drawHud(
        frameWidth: _frame.$1,
        frameHeight: _frame.$2,
        layout: layoutOf(page),
        waypoint: waypoint,
        waypoints: history,
        skinSize: _skinSize,
      );

  /// What [page] draws [seconds] into the sample rebreather dive, or in a
  /// forced [state] of it.
  List<HudOp> ccrOps(String page, {int seconds = 600, String? state}) {
    final dive = buildDummyDive(ccr: true);
    final waypoint = waypointAt(dive, seconds);
    if (state != null) {
      final (forced, history) = forcedDive(waypoint, state);
      return draw(page, forced, history);
    }
    return draw(page, waypoint, dive.waypoints);
  }

  Set<String> texts(List<HudOp> ops) => {
    for (final op in all<TextOp>(ops)) op.text,
  };

  Object colourOf(List<HudOp> ops, String text) =>
      all<TextOp>(ops).firstWhere((op) => op.text == text).color;

  test('one computer, two pages, under AP Diving', () {
    expect(tree.brands['ap_diving']!.keys.toSet(), {'vision2020'});
    final manifest = tree.brands['ap_diving']!['vision2020']!;
    expect(manifest['manufacturer'], 'AP Diving');
    expect(manifest['model'], '2020VISION Colour Display');
    expect([
      for (final page in manifest['pages'] as List<dynamic>)
        (page as Map<String, dynamic>)['id'],
    ], _pages);
    expect(bundledPictureWidthsMm['ap_diving/vision2020'], 102);
  });

  test('each page has its skin, and says what a log cannot give', () {
    for (final page in _pages) {
      final skin = layoutOf(page)['hud_skin'] as Map<String, dynamic>;
      expect(skin['type'], 'image', reason: page);
      final file = File('$_folder/$page/${skin['path']}');
      expect(file.existsSync(), isTrue, reason: page);
      expect(imageSize(file.readAsBytesSync()), _skinSize, reason: page);
    }
    final notes =
        tree.brands['ap_diving']!['vision2020']!['notes']
            as Map<String, dynamic>;
    final notShown = (notes['not_shown'] as List<dynamic>).join(' ');
    for (final missing in ['scrubber', 'battery', 'OTU', 'compass']) {
      expect(notShown, contains(missing));
    }
  });

  test('a sample without an NST reads 999, as the handset starts', () {
    // AP DiveSight's logs have none in their first samples, all at 0 s
    // (owner, 2026-12-21: "it should start at 999").
    final waypoint = Waypoint(
      timestamp: dummyStart,
      timeSinceStart: 0,
      depth: 0,
      divemode: 'closedcircuit',
    );
    final said = texts(draw('dive', waypoint, [waypoint]));
    expect(said, containsAll(['999', 'NST']));
    expect(said, isNot(contains('99+')));
  });

  test('three digits of NST and TTS fit on the screen at full size', () {
    // NST starts at 999 minutes (Inspiration manual p.153); a rebreather's
    // TTS can pass 99 (owner, 2026-12-21).
    final skin = layoutOf('dive')['hud_skin'] as Map<String, dynamic>;
    final screen = skin['screen'] as Map<String, dynamic>;
    for (final (state, label) in [('normal', 'NST'), ('deco', 'TTS')]) {
      final (waypoint, history) = forcedDive(
        waypointAt(buildDummyDive(ccr: true), 600),
        state,
      );
      TextOp shown(int minutes) {
        waypoint!
          ..ndl = state == 'normal' ? minutes * 60 : waypoint.ndl
          ..tts = state == 'deco' ? minutes * 60 : waypoint.tts;
        final ops = draw('dive', waypoint, history);
        final op = all<TextOp>(ops).singleWhere((op) => op.text == '$minutes');
        final (left, _, right, _) = fonts
            .font(op.size, op.fontFile)
            .getbbox(op.text);
        final at = all<SkinOp>(ops).single;
        expect(
          op.x + left,
          greaterThan(at.x + at.width * (screen['x0'] as num)),
          reason: '$label $minutes',
        );
        final after = all<TextOp>(ops).singleWhere((op) => op.text == label);
        expect(op.x + right, lessThanOrEqualTo(after.x + 4), reason: label);
        return op;
      }

      expect(shown(999).size, shown(22).size, reason: label);
    }
  });

  test('the dive screen: the setpoint, the three cells, the diluent', () {
    final drawn = ccrOps('dive');
    final said = texts(drawn);
    final dive = buildDummyDive(ccr: true);
    final waypoint = waypointAt(dive, 600)!;
    for (final cell in [waypoint.po2_1, waypoint.po2_2, waypoint.po2_3]) {
      expect(said, contains(cell!.toStringAsFixed(2)));
    }
    // The setpoint in grey; DIL and the diluent black on its yellow box.
    expect(said, containsAll(['1.30', 'DIL', '18/45', '10:00']));
    expect(colourOf(drawn, '1.30'), _grey);
    expect(colourOf(drawn, 'DIL'), _black);
    expect(said, isNot(contains('OC')));
    expect(said, isNot(contains('GAS')));
  });

  test('before deco: the no stop time in green, the depth in white', () {
    final drawn = ccrOps('dive', state: 'normal');
    final said = texts(drawn);
    expect(said, containsAll(['NST', '7']));
    expect(colourOf(drawn, 'NST'), _green);
    expect(colourOf(drawn, '7'), _green);
    expect(said, isNot(contains('TTS')));
    expect(colourOf(drawn, '30.0'), anyOf(_white, _grey));
  });

  test('in deco: the time to the surface and the ceiling in yellow', () {
    final drawn = ccrOps('dive', state: 'deco');
    final said = texts(drawn);
    expect(said, containsAll(['TTS', '10']));
    expect(colourOf(drawn, 'TTS'), _yellow);
    expect(colourOf(drawn, '10'), _yellow);
    expect(said, isNot(contains('NST')));
  });

  test('the handset counts no safety stop', () {
    final said = texts(ccrOps('dive', state: 'safety_stop'));
    expect(said, isNot(contains('SAFETY')));
    expect(said, isNot(contains('SAFETY STOP')));
  });

  test('on open circuit: OC for the setpoint, GAS for DIL', () {
    // The sample dive bails out to EAN50 from 20 to 24 minutes.
    final said = texts(ccrOps('dive', seconds: 1300));
    expect(said, containsAll(['OC', 'GAS']));
    expect(said, isNot(contains('DIL')));
  });

  test('the oxygen exposure screen: CNS and its percent', () {
    final drawn = ccrOps('oxygen_exposure');
    final said = texts(drawn);
    expect(said, containsAll(['OXYGEN EXPOSURE%', 'CNS']));
    final cns = waypointAt(buildDummyDive(ccr: true), 600)!.cns;
    expect(said, contains('$cns'));
    expect(colourOf(drawn, 'CNS'), _white);
  });
}
