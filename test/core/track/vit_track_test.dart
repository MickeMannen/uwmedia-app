// The tracker's own steps (lib/core/track/vit_track.dart, spec §10.283)
// against the Python of spike/android-follow/vittrack_ort.py, which was
// checked against OpenCV's tracker: the cut-out, the resize and the
// normalising, and the box kept inside the picture. The fixture is the
// Python's answers on a picture of noise (the one Android's
// VitTrackerStepsTest reads); the model is not needed.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/track/vit_track.dart';

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/track/vittrack_steps.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final width = fixture['width'] as int;
  final height = fixture['height'] as int;
  final rgb = base64Decode(fixture['rgb'] as String);
  VitBox boxOf(List<dynamic> v) =>
      (x: v[0] as int, y: v[1] as int, width: v[2] as int, height: v[3] as int);

  test('the cut-out and the planes as the Python makes them', () {
    final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();
    expect(cases, isNotEmpty);
    for (final c in cases) {
      final cut = vitCrop(
        rgb,
        width,
        height,
        boxOf(c['box'] as List),
        c['factor'] as int,
      );
      expect(cut.size, c['size'], reason: '${c['box']}');
      final blob = vitBlob(cut.rgb, cut.size, c['side'] as int);
      expect(
        blob.fold<double>(0, (sum, v) => sum + v),
        closeTo((c['sum'] as num).toDouble(), 0.05),
      );
      final at = (c['at'] as List).cast<int>();
      final values = (c['values'] as List).cast<num>();
      for (var k = 0; k < at.length; k++) {
        expect(blob[at[k]], closeTo(values[k].toDouble(), 1e-4));
      }
    }
  });

  test('the box kept inside the picture as the Python keeps it', () {
    final clips = (fixture['clips'] as List).cast<Map<String, dynamic>>();
    expect(clips, isNotEmpty);
    for (final c in clips) {
      final out = vitClip(boxOf(c['box'] as List), width, height);
      expect([out.x, out.y, out.width, out.height], c['out']);
    }
  });

  test('the box read from the maps: the highest point under the window, '
      'lost under 0.2', () {
    const cells = vitMapSide * vitMapSide;
    final conf = Float32List(cells);
    final sizes = Float32List(2 * cells);
    final offsets = Float32List(2 * cells);
    // The middle of the map (8, 8), half a cell further right and down:
    // the subject at the middle of the search area, a quarter of it wide
    // and an eighth high.
    const at = 8 * vitMapSide + 8;
    conf[at] = 0.9;
    // A higher score in a corner loses under the window.
    conf[0] = 1;
    sizes[at] = 0.25;
    sizes[cells + at] = 0.125;
    offsets[at] = 0.5;
    offsets[cells + at] = 0.5;
    const last = (x: 400, y: 300, width: 100, height: 50);
    final read = vitRead(
      conf: conf,
      sizes: sizes,
      offsets: offsets,
      last: last,
      size: 284,
      width: 960,
      height: 540,
    );
    expect(read.score, closeTo(0.9 * vitHann[at], 1e-6));
    // The search area's top left is at (308, 183); the point found is
    // 150.875 in from it both ways; the box 71 by 35.5 around it.
    expect(read.box, (x: 423, y: 316, width: 71, height: 35));
    conf[at] = 0.15;
    conf[0] = 0;
    final lost = vitRead(
      conf: conf,
      sizes: sizes,
      offsets: offsets,
      last: last,
      size: 284,
      width: 960,
      height: 540,
    );
    expect(lost.box, isNull);
    expect(lost.score, lessThan(vitLost));
  });
}
