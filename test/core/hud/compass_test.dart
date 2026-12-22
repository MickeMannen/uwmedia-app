// The compass tape (spec §10.250): the heading of the sample shown under
// its middle, ticks and numbers beside it, through north, cut off at its
// edges, and nothing without a heading. This app's own element.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/hud/hud_geometry.dart';
import 'package:uwmedia_app/core/hud/hud_ops.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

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

  Waypoint at(int? heading) => Waypoint(
    timestamp: naive(2026, 1, 1, 10),
    timeSinceStart: 0,
    depth: 10,
    heading: heading,
  );

  // A tape 170 wide and 44 high at (10, 10): two pixels a degree, its
  // middle at 95.
  List<HudOp> drawn(int? heading, [Map<String, dynamic> more = const {}]) =>
      renderer.drawHud(
        frameWidth: 1920,
        frameHeight: 1080,
        layout: {
          'hud_skin': {
            'type': 'shape',
            'anchor': 'TOP_LEFT',
            'ref_offset_x': 0.0,
            'ref_offset_y': 0.0,
            'width': 200,
            'height': 100,
            'color': '#000000',
            'linked_elements': [
              {
                'type': 'compass',
                'field': 'heading',
                'rel_x': 0.05,
                'rel_y': 0.1,
                ...more,
              },
            ],
          },
          'design_width': 1920,
          'design_height': 1080,
        },
        waypoint: at(heading),
      );

  ClippedOp tape(int heading) => drawn(heading).whereType<ClippedOp>().single;
  List<TextOp> numbers(int heading) =>
      tape(heading).ops.whereType<TextOp>().toList();

  test('it is cut off at its box', () {
    final op = tape(130);
    expect((op.x0, op.y0, op.x1, op.y1), (10, 10, 180, 54));
  });

  test('a tick every 5 degrees, a longer one every 10', () {
    final ticks = tape(130).ops.whereType<RectOp>().toList();
    final middle = ticks.singleWhere((t) => t.x0 == 95);
    final next = ticks.singleWhere((t) => t.x0 == 105);
    expect(middle.y1 - middle.y0, 15);
    expect(next.y1 - next.y0, 7);
    expect(ticks.where((t) => t.x0 == 100), isEmpty);
  });

  test('the numbers move against the heading', () {
    double xOf(int heading, String number) =>
        numbers(heading).singleWhere((t) => t.text == number).x;
    // Turning 10 degrees to the right moves the tape 20 px to the left.
    expect(xOf(130, '150') - xOf(140, '150'), closeTo(20, 0.01));
    expect(xOf(130, '120'), lessThan(xOf(130, '150')));
  });

  test('through north: 330, 0, 30, the same at 360 as at 0', () {
    expect([
      for (final n in numbers(360)) n.text,
    ], containsAllInOrder(['330', '0', '30']));
    expect(tape(360).toJson(), tape(0).toJson());
  });

  test('darker towards the edges', () {
    expect(compassBrightness(0), 1);
    expect(compassBrightness(0.4), 1);
    expect(compassBrightness(-0.7), closeTo(0.6, 1e-9));
    expect(compassBrightness(1), closeTo(0.2, 1e-9));
    expect(compassBrightness(1.5), 0.2);
  });

  test('no heading: only the band, and that when it has a colour', () {
    expect(drawn(null).whereType<ClippedOp>(), isEmpty);
    expect(drawn(null).whereType<RectOp>(), isEmpty);
    final band = drawn(null, {
      'track_color': '#0018FF',
    }).whereType<RectOp>().single;
    expect(band.fill, (0, 24, 255));
  });

  test('the heading is in the JSON only when there is one', () {
    expect(at(null).toJson().containsKey('heading'), isFalse);
    expect(Waypoint.fromJson(at(275).toJson()).heading, 275);
    expect(at(275).withTanks(const {}).heading, 275);
  });
}
