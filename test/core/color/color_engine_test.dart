// The colour engine against the Python app: the fixture made by
// tool/python_reference/color_fixture.py (the analysis of eight frames with
// four profiles, the correction of a piece of each, nine LUTs and a .cube
// text). The made-up frames are built here by the generator's own formula.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';

final Map<String, dynamic> _reference = jsonDecode(
  utf8.decode(
    gzip.decode(
      File('test/fixtures/python_reference/color/color_cases.json.gz')
          .readAsBytesSync(),
    ),
  ),
) as Map<String, dynamic>;

/// `picture()` of the generator: a gradient per channel, noise from a hash
/// of the position, and a bright disc.
RgbImage _picture(List<dynamic> spec) {
  final [width as int, height as int, seed as int, base, gain, torch] = spec;
  final rgb = Uint8List(width * height * 3);
  final radius = (width < height ? width : height) ~/ 6;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final dx = x - width ~/ 3;
      final dy = y - height ~/ 2;
      final disc = dx * dx + dy * dy < radius * radius;
      for (var c = 0; c < 3; c++) {
        final noise =
            ((x * 73856093) ^
                    (y * 19349663) ^
                    ((c + 1) * 83492791) ^
                    (seed * 2654435761)) %
                41 -
            20;
        final g = (gain as List<dynamic>)[c] as List<dynamic>;
        var value =
            ((base as List<dynamic>)[c] as int) +
            (x * (g[0] as int)) ~/ width +
            (y * (g[1] as int)) ~/ height +
            noise;
        if (torch == 1 && disc) {
          value += 70 - 10 * c;
        }
        rgb[(y * width + x) * 3 + c] = value.clamp(0, 255);
      }
    }
  }
  return RgbImage(width, height, rgb);
}

final Map<String, RgbImage> _frames = {
  for (final e in (_reference['pictures'] as Map<String, dynamic>).entries)
    e.key: _picture(e.value as List<dynamic>),
  'photo': () {
    final photo = _reference['photo'] as Map<String, dynamic>;
    final size = photo['size'] as List<dynamic>;
    return RgbImage(
      size[0] as int,
      size[1] as int,
      base64Decode(photo['rgb'] as String),
    );
  }(),
};

final Map<String, ColorEngine> _engines = {
  for (final e in (_reference['profiles'] as Map<String, dynamic>).entries)
    e.key: ColorEngine(ColorProfile.fromMap(e.value as Map<String, dynamic>)),
};

/// How many bytes differ, and by how much at most.
(int, int) _byteDifference(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var count = 0;
  var worst = 0;
  for (var i = 0; i < a.length; i++) {
    final d = (a[i] - b[i]).abs();
    if (d != 0) {
      count++;
      if (d > worst) worst = d;
    }
  }
  return (count, worst);
}

void main() {
  final cases = [
    for (final c in _reference['cases'] as List<dynamic>)
      c as Map<String, dynamic>,
  ];

  test('assets/color.yaml has the Python app\'s default as the fixture has '
      'it, and the app\'s own punchy and vivid (spec §10.101, §10.119)', () {
    final text = File('assets/color.yaml').readAsStringSync();
    // Python's third profile, subtle, is not bundled (owner, 2026-11-24).
    expect(text, isNot(contains('subtle:')));
    final bundled = mergedColorProfiles(text, null);
    expect(bundled.keys, ['default', 'vivid', 'punchy']);
    // punchy: default with a stronger red restore and the look.
    expect(bundled['punchy'], {
      ...bundled['default']!,
      'red_threshold': 0.25,
      'red_scale': 0.15,
      'vibrance': 0.7,
      'contrast': 0.3,
    });
    // vivid (owner, 2026-11-29, from the choices on 192 photos): punchy
    // with more vibrance and a red fill that falls as red is left. The
    // Python app's vivid is not bundled any more; its fixtures carry
    // their own profile.
    expect(bundled['vivid'], {
      ...bundled['punchy']!,
      'red_threshold': 0.45,
      'red_scale': 0.55,
      'vibrance': 1.0,
    });
    final pythonVivid =
        (_reference['profiles'] as Map<String, dynamic>)['vivid']
            as Map<String, dynamic>;
    expect(pythonVivid['red_threshold'], 0.25);
    expect(pythonVivid['dehaze_min'], 0.75);
    expect(bundled['vivid']!['dehaze_min'], isNot(pythonVivid['dehaze_min']));
    // default has no look, so it corrects as the Python app does.
    expect(bundled['default']!.keys, isNot(contains('vibrance')));
    expect(bundled['default']!.keys, isNot(contains('contrast')));
    expect(text, startsWith('default:\n'));
    final profile =
        (_reference['profiles'] as Map<String, dynamic>)['default']
            as Map<String, dynamic>;
    // Every value of the profile stands in the file under its name.
    final block = text.substring(0, text.indexOf('vivid:\n'));
    for (final e in profile.entries) {
      expect(block, contains('  ${e.key}: ${e.value}\n'), reason: e.key);
    }
  });

  test('the look: vibrance and contrast (spec §10.101)', () {
    // A filter that changes nothing, so that only the look is seen.
    final filter = Float32List.fromList([0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 0.67]);
    Uint8List through(ColorProfile profile, List<int> rgb) =>
        ColorEngine(profile).correct(Uint8List.fromList(rgb), filter);
    int spread(List<int> c) =>
        c.reduce((a, b) => a > b ? a : b) - c.reduce((a, b) => a < b ? a : b);
    const plain = ColorProfile();
    const vibrant = ColorProfile(vibrance: 1.0);
    const dull = [150, 120, 100]; // a weak warm colour
    const water = [90, 130, 170]; // a weak blue
    const strong = [255, 40, 0]; // as much colour as there is
    // Greys stay grey, and none of it without the parameters.
    for (final grey in [0, 60, 128, 200, 255]) {
      expect(
        through(vibrant, [grey, grey, grey]),
        through(plain, [grey, grey, grey]),
      );
    }
    // A weak warm colour gains most, the water's hue less, a full colour
    // nothing; none leaves the byte range by being cut (the hue's order
    // of channels stays).
    final warmGain =
        spread(through(vibrant, dull)) - spread(through(plain, dull));
    final waterGain =
        spread(through(vibrant, water)) - spread(through(plain, water));
    expect(warmGain, greaterThan(20));
    expect(waterGain, greaterThan(0));
    expect(waterGain, lessThan(warmGain));
    expect(through(vibrant, strong), through(plain, strong));
    final more = through(const ColorProfile(vibrance: 2.0), dull);
    expect(more[0], greaterThan(more[1]));
    expect(more[1], greaterThan(more[2]));
    expect(spread(more), greaterThan(spread(through(vibrant, dull))));
    // The contrast: darks darker, lights lighter, the ends where they were.
    const contrasty = ColorProfile(contrast: 1.0);
    expect(
      through(contrasty, [60, 60, 60])[0],
      lessThan(through(plain, [60, 60, 60])[0]),
    );
    expect(
      through(contrasty, [220, 220, 220])[0],
      greaterThan(through(plain, [220, 220, 220])[0]),
    );
    expect(through(contrasty, [0, 0, 0]), [0, 0, 0]);
    expect(through(contrasty, [255, 255, 255]), [255, 255, 255]);
    // Both are read from a profile and written back.
    final read = ColorProfile.fromMap(const {'vibrance': 0.7, 'contrast': 0.3});
    expect(read.vibrance, 0.7);
    expect(read.toMap()['contrast'], 0.3);
    expect(plain.vibrance, 0.0);
    expect(plain.contrast, 0.0);
  });

  test('a profile leaves out what it likes', () {
    const d = ColorProfile();
    final p = ColorProfile.fromMap(const {'cifval': 0.5, 'bh_min_idx': 120.9});
    expect(p.cifval, 0.5);
    expect(p.bhMinIdx, 120);
    expect(p.redThreshold, d.redThreshold);
    expect(p.gwBlurRadius, 9);
    expect(p.sharpness, 0.0);
  });

  test('the made-up frames are the generator\'s', () {
    final hashes = _reference['picture_sha256'] as Map<String, dynamic>;
    for (final e in _frames.entries) {
      expect(
        sha256.convert(e.value.rgb).toString(),
        hashes[e.key],
        reason: e.key,
      );
    }
  });

  test('the sRGB tables', () {
    final engine = _engines['default']!;
    final linear = _reference['lut_linear'] as List<dynamic>;
    for (var i = 0; i < 256; i++) {
      expect(engine.lutLinear[i], linear[i], reason: 'level $i');
    }
    expect(
      sha256.convert(engine.lutSrgb.buffer.asUint8List()).toString(),
      _reference['lut_srgb_sha256'],
    );
  });

  test('the reduced frame is OpenCV\'s (INTER_AREA)', () {
    final engine = _engines['default']!;
    final seen = <String>{};
    for (final c in cases) {
      if (!seen.add(c['picture'] as String)) {
        continue;
      }
      final small = engine.reduced(_frames[c['picture']]!);
      expect(
        [small.width, small.height],
        c['small_size'],
        reason: '${c['picture']}',
      );
      expect(
        sha256.convert(small.rgb).toString(),
        c['small_sha256'],
        reason: '${c['picture']}',
      );
    }
  });

  group('the analysis', () {
    for (final c in cases) {
      test('${c['picture']}, profile ${c['profile']}', () {
        final engine = _engines[c['profile']]!;
        final a = engine.analyze(_frames[c['picture']]!);
        void near(Object got, Object? want, String what) {
          final g = switch (got) {
            (final double x, final double y) => [x, y],
            (final double x, final double y, final double z) => [x, y, z],
            _ => [got as double],
          };
          final w = want is List<dynamic> ? want : [want];
          for (var i = 0; i < g.length; i++) {
            expect(g[i], closeTo(w[i] as num, 1e-12), reason: '$what $i');
          }
        }

        near(a.cf, c['cf'], 'colour factor');
        near(a.bp, c['bp'], 'black point');
        near(a.gw, c['gw'], 'grey world');
        near(a.dehaze, c['dehaze'], 'dehaze');
        near(a.exposure, c['exposure'], 'exposure');
        near(a.blueHue, c['blue_hue'], 'blue hue');
        expect(a.filter, c['filter']);
      });
    }
  });

  test('an all-black frame gives a filter that changes nothing (Python: '
      'NaN gains, spec §10.55)', () {
    for (final engine in _engines.values) {
      final black = RgbImage(240, 160, Uint8List(240 * 160 * 3));
      final a = engine.analyze(black);
      expect(a.gw, (1.0, 1.0, 1.0));
      expect(a.filter.every((v) => v.isFinite), isTrue, reason: '${a.filter}');
      expect(
        engine.applyFilter(black, a.filter).rgb.every((v) => v == 0),
        isTrue,
      );
      expect(engine.lut3d(a.filter, size: 4), hasLength(4 * 4 * 4 * 3));
    }
  });

  test('the correction of a piece of each frame', () {
    var bytes = 0;
    var different = 0;
    var worst = 0;
    var sharpDifferent = 0;
    var sharpWorst = 0;
    var sharpBytes = 0;
    for (final c in cases) {
      final engine = _engines[c['profile']]!;
      final small = engine.reduced(_frames[c['picture']]!);
      final [w as int, h as int] = c['piece_size'] as List<dynamic>;
      final piece = Uint8List(w * h * 3);
      for (var y = 0; y < h; y++) {
        piece.setRange(
          y * w * 3,
          (y + 1) * w * 3,
          small.rgb,
          y * small.width * 3,
        );
      }
      final filter = Float32List.fromList([
        for (final v in c['filter'] as List<dynamic>) (v as num).toDouble(),
      ]);
      final plain = engine.correct(piece, filter);
      final (count, most) = _byteDifference(
        plain,
        base64Decode(c['applied'] as String),
      );
      bytes += plain.length;
      different += count;
      if (most > worst) worst = most;
      final sharpened = c['applied_sharpened'] as String?;
      if (sharpened != null) {
        final got = engine.applyFilter(RgbImage(w, h, piece), filter);
        final (sharpCount, sharpMost) = _byteDifference(
          got.rgb,
          base64Decode(sharpened),
        );
        sharpBytes += got.rgb.length;
        sharpDifferent += sharpCount;
        if (sharpMost > sharpWorst) sharpWorst = sharpMost;
      }
    }
    // ignore: avoid_print
    print(
      'corrected: $different of $bytes bytes differ, by at most $worst; '
      'sharpened: $sharpDifferent of $sharpBytes, by at most $sharpWorst',
    );
    expect(worst, lessThanOrEqualTo(1));
    expect(different / bytes, lessThan(0.001));
    expect(sharpWorst, lessThanOrEqualTo(3));
    expect(sharpDifferent / sharpBytes, lessThan(0.01));
  });

  test('the 3D LUTs and the .cube text', () {
    for (final l in _reference['luts'] as List<dynamic>) {
      final entry = l as Map<String, dynamic>;
      final c = cases.firstWhere(
        (c) =>
            c['picture'] == entry['picture'] &&
            c['profile'] == entry['profile'],
      );
      final engine = _engines[entry['profile']]!;
      final filter = Float32List.fromList([
        for (final v in c['filter'] as List<dynamic>) (v as num).toDouble(),
      ]);
      final made = engine.lut3d(filter);
      expect(made.length, 64 * 64 * 64 * 3);
      // The table is the correction alone (spec §10.21, owner
      // 2026-11-19); Python's has the profile's sharpening on it, laid
      // out as one row. Put on ours, it gives Python's.
      final sharpness = engine.profile.sharpness;
      final lut = sharpness > 0
          ? unsharp(made, 64 * 64 * 64, 1, sharpness)
          : made;
      if (sharpness > 0) {
        expect(made, isNot(lut));
      }
      final every = entry['every'] as int;
      final want = base64Decode(entry['lut'] as String);
      final got = every == 1
          ? lut
          : Uint8List.fromList([
              for (var i = 0; i < 64 * 64 * 64; i += every)
                ...lut.sublist(3 * i, 3 * i + 3),
            ]);
      final (count, worst) = _byteDifference(got, want);
      final what = '${entry['picture']}, ${entry['profile']}';
      expect(worst, lessThanOrEqualTo(1), reason: what);
      expect(count / got.length, lessThan(0.001), reason: what);
      if (entry.containsKey('cube_head')) {
        final text = cubeFileText(lut, 64);
        final lines = const LineSplitter().convert(text);
        expect(lines.take(6), entry['cube_head']);
        expect(lines.length, entry['cube_lines']);
        if (count == 0) {
          expect(
            sha256.convert(utf8.encode(text)).toString(),
            entry['cube_sha256'],
          );
        }
      }
    }
  });

  test('which filters are close enough to share a LUT', () {
    final close = _reference['allclose'] as Map<String, dynamic>;
    Float32List filter(Object? values) => Float32List.fromList([
      for (final v in values! as List<dynamic>) (v as num).toDouble(),
    ]);
    final filters = [
      for (final f in close['filters'] as List<dynamic>) filter(f),
    ];
    for (var i = 0; i < filters.length; i++) {
      for (var j = 0; j < filters.length; j++) {
        expect(
          filtersClose(filters[i], filters[j]),
          ((close['close'] as List<dynamic>)[i] as List<dynamic>)[j],
          reason: '$i against $j',
        );
      }
    }
    final nudged = [
      for (final f in close['nudged'] as List<dynamic>) filter(f),
    ];
    expect([
      for (final n in nudged) filtersClose(n, filters[0]),
    ], close['close_nudged']);
    // A clip's filters: the first, then each that left the one before.
    final kept = distinctFilters(
      [0, 100, 200, 300, 400],
      [nudged[0], nudged[1], nudged[4], nudged[4], nudged[0]],
    );
    expect([for (final k in kept) k.$1], [0, 200, 400]);
  });

  test('the push on red and blue, after the balance (spec §10.134)', () {
    // A frame with some of every colour.
    final rgb = Uint8List(64 * 48 * 3);
    for (var i = 0; i < rgb.length; i += 3) {
      final p = i ~/ 3;
      // Dim, as under water: nothing clips once balanced.
      rgb[i] = 15 + p % 30;
      rgb[i + 1] = 50 + p % 40;
      rgb[i + 2] = 60 + (p * 7) % 45;
    }
    final frame = RgbImage(64, 48, rgb);
    final plain = ColorEngine(const ColorProfile()).analyze(frame);
    // No push: exactly as before.
    final none = ColorEngine(
      ColorProfile.fromMap(const {'red_push': 0, 'blue_push': 0}),
    ).analyze(frame);
    expect(none.filter, plain.filter);
    final pushed = ColorEngine(
      ColorProfile.fromMap(const {'red_push': 0.2, 'blue_push': -0.3}),
    ).analyze(frame);
    // The balance's red and blue times 1 + the push; green as it was.
    expect(pushed.gw.$1, closeTo(plain.gw.$1 * 1.2, 1e-12));
    expect(pushed.gw.$2, plain.gw.$2);
    expect(pushed.gw.$3, closeTo(plain.gw.$3 * 0.7, 1e-12));
    // And the picture follows: more red, less blue.
    double mean(Uint8List out, int c) {
      var s = 0;
      for (var i = c; i < out.length; i += 3) {
        s += out[i];
      }
      return s / (out.length / 3);
    }

    final engine = ColorEngine(const ColorProfile());
    final before = engine.correct(rgb, plain.filter);
    final after = engine.correct(rgb, pushed.filter);
    expect(mean(after, 0), greaterThan(mean(before, 0) + 5));
    expect(mean(after, 2), lessThan(mean(before, 2) - 5));
    // Kept with the profile.
    expect(
      ColorProfile.fromMap(
        const ColorProfile(redPush: 0.2, bluePush: -0.1).toMap(),
      ).toMap(),
      containsPair('red_push', 0.2),
    );
  });

  group('the black point no higher than a share of the median (spec '
      '§10.159)', () {
    // Open water: bright blue that falls off towards the edges, nothing
    // dark in it. With [dark], a patch of real darks as well.
    RgbImage water({bool dark = false}) {
      const w = 96;
      const h = 64;
      final rgb = Uint8List(w * h * 3);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final dx = (x - w / 2) / (w / 2);
          final dy = (y - h / 2) / (h / 2);
          final light = 1.0 - 0.35 * (dx * dx + dy * dy) / 2.0;
          final i = (y * w + x) * 3;
          if (dark && x < 12 && y < 12) {
            rgb[i] = 2;
            rgb[i + 1] = 6;
            rgb[i + 2] = 9;
          } else {
            rgb[i] = 0;
            rgb[i + 1] = (150 * light).round();
            rgb[i + 2] = (210 * light).round();
          }
        }
      }
      return RgbImage(w, h, rgb);
    }

    ColorProfile limited(double share) =>
        ColorProfile.fromMap({'black_point_max': share});

    // The median of a channel in linear light, as the engine's histogram
    // has it: the level of the middle pixel.
    double median(RgbImage frame, int c) {
      final engine = ColorEngine(const ColorProfile());
      final levels = [
        for (var i = c; i < frame.rgb.length; i += 3)
          (engine.lutLinear[frame.rgb[i]] * 255.0).truncate(),
      ]..sort();
      return levels[(levels.length - 1) ~/ 2] / 255.0;
    }

    // The mean luma of a block of 8 by 8 pixels of [rgb] (96 wide).
    double luma(Uint8List rgb, int x0, int y0) {
      var sum = 0.0;
      for (var y = y0; y < y0 + 8; y++) {
        for (var x = x0; x < x0 + 8; x++) {
          final i = (y * 96 + x) * 3;
          sum += 0.2126 * rgb[i] + 0.7152 * rgb[i + 1] + 0.0722 * rgb[i + 2];
        }
      }
      return sum / 64;
    }

    test('no limit, or a limit of 0: the numbers as they were', () {
      const plain = ColorProfile();
      expect(plain.blackPointMax, 0.0);
      for (final frame in [water(), water(dark: true), ..._frames.values]) {
        expect(
          ColorEngine(limited(0)).analyze(frame).filter,
          ColorEngine(plain).analyze(frame).filter,
        );
      }
      // And for the fixture's own profiles, which have no such value.
      for (final c in cases) {
        final profile =
            (_reference['profiles'] as Map<String, dynamic>)[c['profile']]
                as Map<String, dynamic>;
        expect(profile.keys, isNot(contains('black_point_max')));
        expect(
          ColorEngine(ColorProfile.fromMap({...profile, 'black_point_max': 0}))
              .analyze(_frames[c['picture']]!)
              .filter,
          c['filter'],
        );
      }
    });

    test('a frame with no darks: a lower black point, a smaller stretch '
        'from the centre to the corner', () {
      final frame = water();
      final engine = ColorEngine(const ColorProfile());
      final before = engine.analyze(frame);
      final after = ColorEngine(limited(0.3)).analyze(frame);
      // Green and blue (red is green's, restored): the darkest water was
      // the black point, over half of the median; now 0.3 of it.
      for (final (c, was, now) in [
        (1, before.bp.$2, after.bp.$2),
        (2, before.bp.$3, after.bp.$3),
      ]) {
        final m = median(frame, c);
        expect(was, greaterThan(0.5 * m), reason: 'channel $c');
        expect(now, closeTo(0.3 * m, 1e-12), reason: 'channel $c');
      }
      // The picture: the corner is not as far under the centre.
      final old = engine.correct(frame.rgb, before.filter);
      final fixed = engine.correct(frame.rgb, after.filter);
      final shot = luma(frame.rgb, 44, 28) - luma(frame.rgb, 0, 0);
      final stretched = luma(old, 44, 28) - luma(old, 0, 0);
      final held = luma(fixed, 44, 28) - luma(fixed, 0, 0);
      expect(stretched, greaterThan(2 * shot));
      expect(held, lessThan(0.75 * stretched));
      expect(luma(fixed, 0, 0), greaterThan(luma(old, 0, 0) + 10));
      // A lower limit holds it further, a limit above the black point
      // changes nothing.
      final lower = ColorEngine(limited(0.15)).analyze(frame);
      expect(lower.bp.$2, lessThan(after.bp.$2));
      expect(ColorEngine(limited(0.9)).analyze(frame).filter, before.filter);
    });

    test('a frame with real darks is corrected as before', () {
      final frame = water(dark: true);
      final before = ColorEngine(const ColorProfile()).analyze(frame);
      expect(before.bp.$2, lessThan(0.05 * median(frame, 1)));
      expect(ColorEngine(limited(0.3)).analyze(frame).filter, before.filter);
    });

    test('kept with the profile, and set in the bundled ones', () {
      expect(
        ColorProfile.fromMap(const ColorProfile(blackPointMax: 0.3).toMap())
            .blackPointMax,
        0.3,
      );
      final text = File('assets/color.yaml').readAsStringSync();
      final bundled = mergedColorProfiles(text, null);
      for (final name in ['default', 'vivid', 'punchy']) {
        expect(bundled[name]!['black_point_max'], 0.3, reason: name);
      }
    });

    test('a user profile saved before it takes the bundled default\'s; one '
        'with a value of its own keeps it', () {
      const bundled = 'default:\n  black_point_max: 0.3\n  darkness: -0.26\n';
      final merged = mergedColorProfiles(
        bundled,
        'mine:\n  darkness: 0.1\n'
        'off:\n  black_point_max: 0.0\n'
        'empty:\n',
      );
      expect(merged['mine'], {'black_point_max': 0.3, 'darkness': 0.1});
      expect(merged['off'], {'black_point_max': 0.0});
      expect(merged['empty'], {'black_point_max': 0.3});
      // Bundled profiles without it (a build before this): nothing added.
      expect(mergedColorProfiles('default:\n  darkness: 0.0\n', 'mine:\n'), {
        'default': {'darkness': 0.0},
        'mine': <String, Object?>{},
      });
    });
  });

  group("a clip's analyses held steady (spec §10.166)", () {
    Float32List f(double v) => Float32List.fromList(List.filled(11, v));
    List<double> firsts(List<Float32List> filters) => [
      for (final filter in filters) filter[0],
    ];

    test('one analysis, or none, is left as it is', () {
      expect(steadyFilters([]), isEmpty);
      final one = [f(0.4)];
      expect(identical(steadyFilters(one), one), isTrue);
    });

    test('a clip that does not change is not changed', () {
      final held = steadyFilters([for (var i = 0; i < 6; i++) f(0.8)]);
      for (final v in firsts(held)) {
        expect(v, closeTo(0.8, 1e-6));
      }
    });

    test('one odd analysis has no say', () {
      // A school of fish in one frame of open water.
      final held = steadyFilters([
        f(0.9), f(0.9), f(0.9), f(0.4), f(0.9), f(0.9), f(0.9), //
      ]);
      for (final v in firsts(held)) {
        expect(v, closeTo(0.9, 1e-6));
      }
    });

    test('a real change is crossed in steps, three tenths of the way '
        'each', () {
      final held = firsts(
        steadyFilters([
          for (var i = 0; i < 4; i++) f(0.2),
          for (var i = 0; i < 6; i++) f(1.0),
        ]),
      );
      // The median of five turns where three of the five are the new
      // cast: at the first analysis of it (two before, itself and two
      // after are 0.2, 0.2, 1, 1, 1).
      for (var i = 0; i < 4; i++) {
        expect(held[i], closeTo(0.2, 1e-6));
      }
      expect(held[4], closeTo(0.2 + 0.8 * 0.3, 1e-6));
      expect(held[5], closeTo(held[4] + (1.0 - held[4]) * 0.3, 1e-6));
      for (var i = 4; i < held.length; i++) {
        expect(held[i], greaterThan(held[i - 1]));
        expect(held[i], lessThan(1.0));
      }
      expect(held.last, greaterThan(0.85));
    });

    test('each number by itself', () {
      final a = Float32List.fromList([0.1, 0.9]);
      final b = Float32List.fromList([0.9, 0.9]);
      final held = steadyFilters([a, a, a, b, a, a]);
      expect(held[3][0], closeTo(0.1, 1e-6));
      expect(held[3][1], closeTo(0.9, 1e-6));
    });
  });
}
