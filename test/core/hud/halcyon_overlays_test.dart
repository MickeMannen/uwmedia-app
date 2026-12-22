// The Halcyon Symbios Handset's overlays, which the Python app does not
// have: the main screen, the detailed screen (without its compass), the
// info screen, the depth chart, the bottom timer and the two rebreather
// screens, made from the handset's manual on a skin of
// tool/overlay_skins/halcyon_skins.dart.
// What each shows in a normal moment, in deco and at the safety stop; the
// two tanks of the sidemount pages; the bars beside the scales; the
// pressure in red below 50 bar.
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
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/core/units/units.dart';

import 'template_tree_test.dart' show bundledFolder;

const _assets = 'assets/overlays/templates';
const _folder = '$_assets/halcyon/symbios';

/// The skin's size in pixels, the same for every page.
const _skinSize = (1000, 680);

/// The frame the pages are drawn on: with the layouts' scale of 0.5 a
/// skin pixel is a frame pixel, and the skin's top left corner is at
/// (32, 2160 - 32 - 680).
const _frame = (3840, 2160);
const _skinLeft = 32;
const _skinTop = 2160 - 32 - 680;

/// The labels' blue and the alarm's red.
const _blue = (0, 0, 255);
const _white = (255, 255, 255);
const _red = (255, 0, 0);

/// The pages, each with its variants (none: the page itself).
const _pages = <String, List<String?>>{
  'main': ['no_tank', 'single_tank', 'sidemount'],
  'detail': ['no_tank', 'single_tank', 'sidemount'],
  'info': ['no_tank', 'single_tank'],
  'depth_chart': ['no_tank', 'single_tank'],
  'bottom_timer': ['no_tank', 'single_tank'],
  'ccr_main': [null],
  'ccr_detail': ['no_tank', 'tanks'],
};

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
        (tree.page('halcyon', 'symbios', page)!['variants'] as List<dynamic>)
            .cast<String>();
    final path = tree.resolveState(
      'halcyon',
      'symbios',
      page,
      variant: variant ?? defaultVariant(variants),
    )!;
    return stripVariantMarkers(
      loadLayoutFile(
        path.replaceFirst('bundled/', '$_assets/'),
        (file) => File(file).readAsStringSync(),
      ),
    );
  }

  /// What is drawn on [page] in a forced [state].
  List<HudOp> ops(
    String page,
    String? variant,
    String state, {
    UnitSystem units = UnitSystem.metric,
  }) {
    final dive = buildDummyDive(variant: variant ?? 'single_tank');
    final (waypoint, history) = forcedDive(waypointAt(dive, 600), state);
    return renderer.drawHud(
      frameWidth: _frame.$1,
      frameHeight: _frame.$2,
      layout: layoutOf(page, variant),
      waypoint: waypoint,
      waypoints: history,
      skinSize: _skinSize,
      units: units,
    );
  }

  List<T> all<T extends HudOp>(List<HudOp> ops) => [
    for (final op in ops)
      if (op is T) op else if (op is BlendOp) ...all<T>(op.ops),
  ];

  Set<String> words(
    String page,
    String? variant,
    String state, {
    UnitSystem units = UnitSystem.metric,
  }) => {
    for (final op in all<TextOp>(ops(page, variant, state, units: units)))
      op.text,
  };

  /// The colour of the text [text] on a page.
  Object colourOf(List<HudOp> ops, String text) =>
      all<TextOp>(ops).firstWhere((op) => op.text == text).color;

  /// The lit part of a bar beside a scale, as (top, bottom) in skin
  /// pixels, or `null` when nothing of it is lit: the white box whose left
  /// edge is at [x] of the skin.
  (int, int)? bar(List<HudOp> ops, int x, {Object color = _white}) {
    for (final op in all<RectOp>(ops)) {
      if (op.x0.round() == _skinLeft + x && op.fill == color) {
        return (op.y0.round() - _skinTop, op.y1.round() - _skinTop);
      }
    }
    return null;
  }

  test('the Handset, seven pages; two of them for one tank or two', () {
    expect(tree.brands['halcyon']!.keys.toSet(), {'symbios', 'symbios_hud'});
    final manifest = tree.brands['halcyon']!['symbios']!;
    expect(manifest['manufacturer'], 'Halcyon');
    expect(manifest['model'], 'Symbios Handset');
    final pages = (manifest['pages'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    expect([for (final page in pages) page['id']], _pages.keys.toList());
    for (final page in pages) {
      expect(
        page['variants'],
        _pages[page['id']]!.whereType<String>().toList(),
        reason: '${page['id']}',
      );
    }
  });

  test('each page has its skin, and says what is assumed', () {
    for (final MapEntry(key: page, value: variants) in _pages.entries) {
      for (final variant in variants) {
        final skin =
            layoutOf(page, variant)['hud_skin'] as Map<String, dynamic>;
        expect(skin['type'], 'image', reason: page);
        // A variant's skin is its page's, named from the variant's folder.
        final file = File(
          '$_folder/$page/${variant == null ? '' : '$variant/'}${skin['path']}',
        );
        expect(file.existsSync(), isTrue, reason: page);
        expect(imageSize(file.readAsBytesSync()), _skinSize, reason: page);
        expect((skin['screen'] as Map<String, dynamic>)['shape'], 'rect');
      }
    }
    final notes =
        tree.brands['halcyon']!['symbios']!['notes'] as Map<String, dynamic>;
    expect(
      (notes['assumed'] as List<dynamic>).join(' '),
      contains('a picture of the handset'),
    );
    // What a log cannot give is said, not made up.
    final notShown = (notes['not_shown'] as List<dynamic>).join(' ');
    for (final missing in ['compass', 'deco screen', 'OTU', 'battery']) {
      expect(notShown, contains(missing));
    }
    // The maker's size, no longer a guess (owner, 2026-12-16).
    expect(bundledPictureWidthsMm['halcyon/symbios'], 94.4);
    expect(
      (notes['assumed'] as List<dynamic>).join(' '),
      isNot(contains('85 mm')),
    );
  });

  test('main: the depth under the greatest depth, TIME, the gas, NDL', () {
    final drawn = ops('main', 'single_tank', 'normal');
    final normal = {for (final op in all<TextOp>(drawn)) op.text};
    // The depth and the dive time with their small ends, the gas with the
    // pressure's unit, the pressure, the NDL in whole minutes.
    expect(
      normal,
      containsAll(['30', '.0', '10', ':00', 'TIME', 'NX32', 'BAR', 'NDL', '7']),
    );
    expect(normal, contains('135'));
    expect(normal, isNot(contains('SAFETY')));
    expect(normal, isNot(contains('TTS')));
    // The greatest depth is the depth's label, in the labels' blue.
    expect(colourOf(drawn, '30.0'), _blue);
    expect(colourOf(drawn, 'TIME'), _blue);
    expect(colourOf(drawn, 'NDL'), _blue);
    expect(colourOf(drawn, '30'), _white);
    // The NDL stays white however little is left.
    final low = ops('main', 'single_tank', 'ndl_low');
    for (final op in all<TextOp>(low)) {
      expect(op.color, anyOf(_white, _blue), reason: op.text);
    }
  });

  test('main in deco: the stop over the time to the surface', () {
    final drawn = ops('main', 'single_tank', 'deco');
    final deco = {for (final op in all<TextOp>(drawn)) op.text};
    // The stop's depth in whole metres, the minutes to the surface, the
    // arrow and T, T, S stacked beside them.
    expect(deco, containsAll(['6', '10', '↑', 'T', 'S']));
    expect(deco, isNot(contains('NDL')));
    expect(deco, isNot(contains('SAFETY')));
    expect(deco, isNot(contains('DECO')));
    expect(colourOf(drawn, '↑'), _blue);
    expect(colourOf(drawn, '6'), _white);
    // In feet the stop is a stop level in feet.
    expect(
      words('main', 'single_tank', 'deco', units: UnitSystem.imperial),
      contains('20'),
    );
  });

  test('main at the safety stop: SAFETY over the countdown', () {
    final drawn = ops('main', 'single_tank', 'safety_stop');
    final stop = {for (final op in all<TextOp>(drawn)) op.text};
    expect(stop, containsAll(['SAFETY', '2:50']));
    expect(stop, isNot(contains('NDL')));
    expect(colourOf(drawn, 'SAFETY'), _blue);
    expect(colourOf(drawn, '2:50'), _white);
    // Not before the stop is reached: a dive past 10 m shows its NDL
    // until then.
    expect(words('main', 'single_tank', 'fast_ascent'), contains('NDL'));
    expect(
      words('main', 'single_tank', 'fast_ascent'),
      isNot(contains('SAFETY')),
    );
  });

  test('detailed screen: three rows, and no compass', () {
    final normal = words('detail', 'single_tank', 'normal');
    expect(
      normal,
      containsAll(['DEPTH', 'TIME', 'NX32', 'NDL', '7', 'BAR', '135', 'ASC']),
    );
    expect(normal, isNot(contains('STOP')));

    final deco = words('detail', 'single_tank', 'deco');
    expect(deco, containsAll(['STOP', '6', 'TTS', '10']));
    expect(deco, isNot(contains('NDL')));

    // The countdown with its leading zero here (manual p.20: "02:53").
    final stop = words('detail', 'single_tank', 'safety_stop');
    expect(stop, containsAll(['SAFETY', '02:50']));
    expect(stop, isNot(contains('NDL')));

    // The ascent speed as a number, in feet a minute too.
    expect(words('detail', 'single_tank', 'fast_ascent'), contains('12'));
    expect(
      words('detail', 'single_tank', 'fast_ascent', units: UnitSystem.imperial),
      containsAll(['PSI', '39']),
    );
  });

  test('sidemount: both tanks, with their marks', () {
    final main = ops('main', 'sidemount', 'normal');
    final texts = [for (final op in all<TextOp>(main)) op.text];
    expect(texts, containsAll(['◀', '▶', 'NX32', 'BAR']));
    // Two pressures: the left tank's and the right tank's.
    final dive = buildDummyDive(variant: 'sidemount');
    final (waypoint, _) = forcedDive(waypointAt(dive, 600), 'normal');
    final left = waypoint!.tanks.values.first.pressureBar!.round();
    final right = waypoint.tanks.values.last.pressureBar!.round();
    expect(texts, containsAll(['$left', '$right']));
    // The gas is a label here, in blue (manual p.27).
    expect(colourOf(main, 'NX32'), _blue);

    final detail = words('detail', 'sidemount', 'normal');
    expect(detail, containsAll(['◀', '▶', 'BAR', '$left', '$right']));
    // The right tank's pressure takes the ascent speed's place.
    expect(detail, isNot(contains('ASC')));

    // And the right bar is the right tank's: both lit.
    expect(bar(main, 168), isNotNull);
    expect(bar(main, 724), isNotNull);
  });

  test('the bars: the pressure of 300 bar at the left, 18 m/min right', () {
    for (final (page, variant) in [
      ('main', 'single_tank'),
      ('detail', 'single_tank'),
      ('info', null),
      ('depth_chart', null),
      ('bottom_timer', null),
    ]) {
      // 135 bar of 300 lights 45 % of the scale's 437 px, from its foot.
      final level = bar(ops(page, variant, 'normal'), 168);
      expect(level, isNotNull, reason: page);
      expect(level!.$2, closeTo(555, 1), reason: page);
      expect(555 - level.$1, closeTo(437 * 135 / 300, 2), reason: page);
      // Level: nothing lit at the right. Rising at 12 m/min: two thirds.
      expect(bar(ops(page, variant, 'normal'), 724), isNull, reason: page);
      final rising = bar(ops(page, variant, 'fast_ascent'), 724);
      expect(rising, isNotNull, reason: page);
      expect(555 - rising!.$1, closeTo(437 * 12 / 18, 2), reason: page);
    }
  });

  test('below 50 bar the pressure and its bar are red', () {
    // 47 bar: the value flashes between white and red by the dive's time,
    // the bar is red.
    for (final state in ['low_gas', 'critical_gas']) {
      final drawn = ops('main', 'single_tank', state);
      final value = state == 'low_gas' ? '47' : '23';
      expect(colourOf(drawn, value), anyOf(_red, _white), reason: state);
      expect(bar(drawn, 168, color: _red), isNotNull, reason: state);
      expect(bar(drawn, 168), isNull, reason: state);
    }
    // At 135 bar it is white.
    expect(colourOf(ops('main', 'single_tank', 'normal'), '135'), _white);
  });

  test('info: the greatest and average depth, the clock, the GFs', () {
    final info = words('info', null, 'normal');
    expect(
      info,
      containsAll(['MAX', 'AVG', 'TEMP', 'CNS %', 'GF', '40/85', '10:10']),
    );
    expect(info, contains('01-Jan-26'));
    // No OTU: a log does not hold it.
    expect(info, isNot(contains('OTU')));
  });

  test('depth chart: the profile up to now, filled in blue', () {
    final drawn = ops('depth_chart', null, 'deco');
    final texts = {for (final op in all<TextOp>(drawn)) op.text};
    expect(texts, containsAll(['DEPTH', 'TIME', 'BAR', 'GF SUR', '135']));
    final fills = all<CvFillOp>(drawn);
    expect(fills, hasLength(1));
    expect(fills.single.color, _blue);
    // Inside the cells, between the two lines.
    for (final (x, y) in fills.single.points) {
      expect(x - _skinLeft, inInclusiveRange(182, 718));
      expect(y - _skinTop, inInclusiveRange(208, 407));
    }
  });

  test('bottom timer: no decompression, the dive time as the stopwatch', () {
    for (final state in ['normal', 'deco', 'safety_stop', 'clear']) {
      final timer = words('bottom_timer', null, state);
      expect(
        timer,
        containsAll(['DEPTH', 'TIME', 'STOP', 'NX32', 'BAR']),
        reason: state,
      );
      for (final absent in ['NDL', 'SAFETY', 'TTS', 'DECO']) {
        expect(timer, isNot(contains(absent)), reason: '$state $absent');
      }
    }
  });

  test('air reads NX21', () {
    final layout = layoutOf('main', 'single_tank');
    final rules = layout['rules'] as Map<String, dynamic>;
    expect((rules['display'] as Map<String, dynamic>)['air_text'], 'NX21');
  });

  group('a rebreather dive (manual p.24-25)', () {
    /// What a CCR page draws [seconds] into the sample rebreather dive.
    List<HudOp> ccrOps(String page, int seconds) {
      final dive = buildDummyDive(ccr: true);
      final waypoint = waypointAt(dive, seconds);
      return renderer.drawHud(
        frameWidth: _frame.$1,
        frameHeight: _frame.$2,
        layout: layoutOf(page),
        waypoint: waypoint,
        waypoints: dive.waypoints,
        skinSize: _skinSize,
      );
    }

    Set<String> said(String page, int seconds) => {
      for (final op in all<TextOp>(ccrOps(page, seconds))) op.text,
    };

    test('the main screen: the mode, the diluent and the pO2', () {
      final drawn = ccrOps('ccr_main', 600);
      final texts = {for (final op in all<TextOp>(drawn)) op.text};
      expect(texts, containsAll(['CC', '18/45', 'PO2', 'TIME']));
      expect(colourOf(drawn, 'PO2'), _blue);
      // The setpoint is breathed on the loop.
      expect(texts, contains('1.30'));
      // No tank pressure on this screen: the pO2 has its cell.
      expect(texts, isNot(contains('BAR')));
    });

    test('on bailout the mode reads BO and the gas is the bailout gas', () {
      final texts = said('ccr_main', 1300);
      expect(texts, contains('BO'));
      expect(texts, contains('NX50'));
      expect(texts, isNot(contains('CC')));
    });

    test('the detailed screen: three sensors, the setpoint, two tanks', () {
      final drawn = ccrOps('ccr_detail', 600);
      final texts = [for (final op in all<TextOp>(drawn)) op.text];
      expect(texts.where((text) => text == 'PO2'), hasLength(3));
      expect(
        texts,
        containsAll(['DEPTH', 'TIME', 'D.', 'SP', '1.3', 'CC', '18/45', 'O2']),
      );
      // The diluent at the left scale and the oxygen at the right one.
      expect(bar(drawn, 168), isNotNull);
      expect(bar(drawn, 724), isNotNull);
      // Every value of the sensors is a number here.
      final dive = buildDummyDive(ccr: true);
      final waypoint = waypointAt(dive, 600);
      for (final cell in [waypoint!.po2_1, waypoint.po2_2, waypoint.po2_3]) {
        expect(cell, isNotNull);
        expect(texts, contains(cell!.toStringAsFixed(2)));
      }
    });

    test('on bailout the detailed screen has no setpoint', () {
      final texts = said('ccr_detail', 1300);
      expect(texts, contains('BO'));
      expect(texts, isNot(contains('SP')));
    });

    test('on an open-circuit dive the sensors read --', () {
      final texts = [
        for (final op in all<TextOp>(ops('ccr_detail', null, 'normal')))
          op.text,
      ];
      expect(texts.where((text) => text == '--').length, greaterThan(2));
      expect(texts, contains('OC'));
    });
  });
}
