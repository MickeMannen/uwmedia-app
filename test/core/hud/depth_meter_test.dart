// The depth meter (spec §10.164, roadmap v0.3.0 K3 and K4): an upright
// scale from the surface to the dive's greatest depth and a tenth more,
// a marker at the depth now, and the dive time under it. This app's own
// element; the Python app has none.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/hud/dummy_telemetry.dart';
import 'package:uwmedia_app/core/hud/hud_designer.dart';
import 'package:uwmedia_app/core/hud/hud_geometry.dart';
import 'package:uwmedia_app/core/hud/hud_ops.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

import 'template_tree_test.dart' show bundledFolder;

void main() {
  final renderer = HudRenderer(
    TtfFonts(
      (file) => File('assets/fonts/$file').readAsBytesSync(),
      inkTables: InkTables.parse(
        File('assets/fonts/ink_tables.bin').readAsBytesSync(),
      ),
    ),
    HudRules(const {}),
  );

  // A skin of 100 x 400 at the frame's corner, the meter's track at
  // (40, 20), 10 wide and 300 high.
  Map<String, dynamic> layout(Map<String, dynamic> more) => {
    'hud_skin': {
      'type': 'shape',
      'anchor': 'TOP_LEFT',
      'ref_offset_x': 0.0,
      'ref_offset_y': 0.0,
      'width': 100,
      'height': 400,
      'color': '#000000',
      'linked_elements': [
        {
          'type': 'depth_meter',
          'field': 'depth',
          'rel_x': 0.4,
          'rel_y': 0.05,
          'width': 10,
          'height': 300,
          ...more,
        },
      ],
    },
    'design_width': 1920,
    'design_height': 1080,
  };

  Waypoint at(double? depth, {int seconds = 0}) => Waypoint(
    timestamp: naive(2026, 1, 1, 10),
    timeSinceStart: seconds,
    depth: depth,
  );

  List<HudOp> drawn(
    Map<String, dynamic> more,
    Waypoint? waypoint, {
    List<Waypoint>? waypoints,
    UnitSystem units = UnitSystem.metric,
  }) => renderer.drawHud(
    frameWidth: 1920,
    frameHeight: 1080,
    layout: {
      ...layout(more),
      if (units == UnitSystem.imperial) 'units': 'imperial',
    },
    waypoint: waypoint,
    waypoints: waypoints,
  );

  List<String> texts(List<HudOp> ops) => [
    for (final op in ops.whereType<TextOp>()) op.text,
  ];

  test('the scale: the greatest depth and a tenth more, or the one asked', () {
    expect(depthMeterRange({}, 20), closeTo(22, 1e-9));
    expect(depthMeterRange({'range_max': 40}, 20), 40);
    expect(depthMeterRange({'range_max': 0}, 20), closeTo(22, 1e-9));
    expect(depthMeterRange({}, null), 10);
    expect(depthMeterRange({}, 0), 10);
  });

  test('the ticks: at most six below the surface, on a round step', () {
    expect(depthMeterStep({}, 5.5), 1);
    expect(depthMeterStep({}, 11), 2);
    expect(depthMeterStep({}, 22), 5);
    expect(depthMeterStep({}, 46.2), 10);
    expect(depthMeterStep({}, 110), 20);
    expect(depthMeterStep({}, 145), 50);
    expect(depthMeterStep({'tick_step': 3}, 22), 3);
    expect(depthMeterTicks(22, 5), [0, 5, 10, 15, 20]);
    expect(depthMeterTicks(20, 5), [0, 5, 10, 15, 20]);
  });

  test('the marker stands at the depth now, on the side without numbers', () {
    final dive = [at(0), at(20), at(10)];
    final ops = drawn({}, at(11), waypoints: dive);
    // The scale is 22 m over 300 px: 11 m is half way down the track,
    // which starts at y = 20.
    final marker = ops.whereType<PolygonOp>().single;
    final tip = marker.points[1];
    expect(tip.$2, 170);
    expect(tip.$1, lessThan(40));
    expect(texts(ops), ['0', '5', '10', '15', '20']);
    // The numbers are right of the track.
    for (final op in ops.whereType<TextOp>()) {
      expect(op.x, greaterThan(50));
    }

    final mirrored = drawn({'side': 'left'}, at(11), waypoints: dive);
    expect(
      mirrored.whereType<PolygonOp>().single.points[1].$1,
      greaterThan(50),
    );
    for (final op in mirrored.whereType<TextOp>()) {
      expect(op.x, lessThan(40));
    }
  });

  test('the marker moves with the depth and stays on the scale', () {
    final dive = [at(0), at(20)];
    double tipY(double depth) => drawn(
      {},
      at(depth),
      waypoints: dive,
    ).whereType<PolygonOp>().single.points[1].$2;
    expect(tipY(0), 20);
    expect(tipY(5.5), 95);
    expect(tipY(22), 320);
    expect(tipY(30), 320);
  });

  test('no depth: the scale without a marker; no dive: 10 m', () {
    final ops = drawn({}, at(null));
    expect(ops.whereType<PolygonOp>(), isEmpty);
    expect(texts(ops), ['0', '2', '4', '6', '8', '10']);
    expect(texts(drawn({}, null)), ['0', '2', '4', '6', '8', '10']);
  });

  test('feet: the numbers are feet, the marker is where the depth is', () {
    final dive = [at(0), at(20)];
    final ops = drawn({}, at(11), waypoints: dive, units: UnitSystem.imperial);
    // 22 m is 72.2 ft: a tick every 20 ft.
    expect(texts(ops), ['0', '20', '40', '60']);
    expect(ops.whereType<PolygonOp>().single.points[1].$2, 170);
  });

  test('the dive time under the scale, when asked for (K4)', () {
    final dive = [at(0), at(20)];
    expect(texts(drawn({}, at(11, seconds: 754), waypoints: dive)).last, '20');
    final ops = drawn({'time': true}, at(11, seconds: 754), waypoints: dive);
    final time = ops.whereType<TextOp>().last;
    expect(time.text, '12:34');
    expect(time.y, greaterThan(320));
  });

  test('the bundled depth meters: each edge, with and without the time', () {
    final tree = TemplateTree(bundled: bundledFolder());
    final model = tree.brands['generic']!['depth_meter']!;
    expect(model['model'], 'Depth meter');
    expect(
      [for (final page in model['pages'] as List<dynamic>) (page as Map)['id']],
      ['left', 'left_time', 'right', 'right_time', 'strip_left', 'strip_right'],
    );
    final dive = buildDummyDive();
    for (final page in ['left', 'left_time', 'right', 'right_time']) {
      final layout = jsonDecode(
        File('assets/overlays/templates/generic/depth_meter/$page/normal.json')
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      for (final (w, h) in [(1920, 1080), (1080, 1920)]) {
        final ops = renderer.drawHud(
          frameWidth: w,
          frameHeight: h,
          layout: layout,
          waypoint: waypointAt(dive, 900),
          waypoints: dive.waypoints,
        );
        expect(ops.whereType<PolygonOp>(), hasLength(1), reason: page);
        expect(
          texts(ops).any((t) => t.contains(':')),
          page.endsWith('_time'),
          reason: page,
        );
      }
    }
  });

  test('the strips along a portrait video (K2): the scale between the '
      'depth and the other values, all inside the strip', () {
    final dive = buildDummyDive();
    for (final side in ['left', 'right']) {
      final layout = jsonDecode(
        File(
          'assets/overlays/templates/generic/depth_meter/strip_$side/normal.json',
        ).readAsStringSync(),
      ) as Map<String, dynamic>;
      final ops = renderer.drawHud(
        frameWidth: 1080,
        frameHeight: 1920,
        layout: layout,
        waypoint: waypointAt(dive, 600),
        waypoints: dive.waypoints,
      );
      final shown = texts(ops);
      for (final label in ['DEPTH', 'TIME', 'NDL', 'TEMP', 'TANK']) {
        expect(shown, contains(label), reason: side);
      }
      expect(shown, isNot(contains('STOP')), reason: side);
      expect(ops.whereType<PolygonOp>(), hasLength(1), reason: side);
      // Nothing is written outside the strip: 190 wide, 16 from the edge.
      final (x0, x1) = side == 'left' ? (16.0, 206.0) : (874.0, 1064.0);
      for (final op in ops.whereType<TextOp>()) {
        expect(op.x, inInclusiveRange(x0, x1), reason: '$side ${op.text}');
      }
      final deco = texts(
        renderer.drawHud(
          frameWidth: 1080,
          frameHeight: 1920,
          layout: layout,
          waypoint: waypointAt(dive, 900),
          waypoints: dive.waypoints,
        ),
      );
      expect(deco, contains('STOP'), reason: side);
      expect(deco, isNot(contains('NDL')), reason: side);
    }
  });

  test('in the Overlay Designer: a kind of its own, with its box', () {
    final meter = elementDefaults('depth_meter', 'depth');
    expect(elementKind(meter), 'depth_meter');
    expect(meter['field'], 'depth');
    final parsed = parseLayoutElements({
      'linked_elements': [
        {'type': 'depth_meter', 'rel_x': 0.1, 'rel_y': 0.1},
      ],
    });
    expect(parsed.single['field'], 'depth');
    expect(parsed.single['height'], 300);
  });
}
