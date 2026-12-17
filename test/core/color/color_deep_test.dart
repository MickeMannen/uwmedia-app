// The colour correction on a picture of more than 8 bits (a RAW file
// developed, spec §10.174): the same correction as on bytes, from finer
// steps.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/auto_color.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';

ColorProfile _profile(String name) => ColorProfile.fromMap(
  mergedColorProfiles(
    File('assets/color.yaml').readAsStringSync(),
    null,
  )[name]!.cast<String, dynamic>(),
);

void main() {
  // An under-water picture in small: blue-green water above, sand below,
  // little red anywhere.
  const w = 64, h = 48;
  final bytes = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 3;
      bytes[i] = 8 + (x * 30 ~/ w) + (y > h ~/ 2 ? 20 : 0);
      bytes[i + 1] = 70 + (y * 90 ~/ h) + x ~/ 4;
      bytes[i + 2] = 110 + (x * 60 ~/ w) - (y > h ~/ 2 ? 30 : 0);
    }
  }
  final image = RgbImage(w, h, bytes);
  // The same picture at 16 bits: each byte's level exactly.
  final same = Uint16List.fromList([for (final b in bytes) b * 257]);

  test('the same picture at 16 bits is corrected as its bytes are', () {
    final engine = ColorEngine(_profile('default'));
    final filter = engine.analyze(image).filter;
    final plain = engine.correct(bytes, filter);
    final deep = engine.correctDeep(same, filter);
    expect(deep, hasLength(plain.length));
    var worst = 0;
    for (var i = 0; i < plain.length; i++) {
      final apart = (plain[i] - deep[i]).abs();
      if (apart > worst) {
        worst = apart;
      }
    }
    // A byte's level lies between two of the finer steps, and the
    // correction stretches that: a few levels at most.
    expect(worst, lessThanOrEqualTo(4));
  });

  test('finer steps in: more levels out where the correction stretches', () {
    final engine = ColorEngine(_profile('default'));
    final filter = engine.analyze(image).filter;
    // A ramp from dark to less dark in every channel, 256 steps across
    // what eight byte levels hold.
    const n = 256;
    final deep = Uint16List(n * 3);
    final plain = Uint8List(n * 3);
    for (var i = 0; i < n; i++) {
      for (final (c, base) in [30, 60, 80].indexed) {
        final level = base * 257 + i * 8;
        deep[i * 3 + c] = level;
        plain[i * 3 + c] = level ~/ 257;
      }
    }
    Set<int> colours(Uint8List out) => {
      for (var i = 0; i < n; i++)
        out[i * 3] << 16 | out[i * 3 + 1] << 8 | out[i * 3 + 2],
    };
    final fromBytes = colours(engine.correct(plain, filter));
    final fromDeep = colours(engine.correctDeep(deep, filter));
    expect(fromBytes.length, lessThanOrEqualTo(9));
    expect(
      fromDeep.length,
      greaterThan(fromBytes.length),
      reason:
          '${fromBytes.length} colours from bytes, ${fromDeep.length} '
          'from the finer steps',
    );
  });

  test('Auto corrects from the finer steps too, looking at the bytes', () {
    final choice = autoColorFor(image, _profile('default'));
    final plain = choice.correctUnsharpened(image);
    final deep = choice.correctUnsharpened(image, deep: same);
    var worst = 0;
    for (var i = 0; i < plain.length; i++) {
      final apart = (plain[i] - deep[i]).abs();
      if (apart > worst) {
        worst = apart;
      }
    }
    expect(worst, lessThanOrEqualTo(5));
    expect(choice.correct(image, deep: same).rgb, hasLength(bytes.length));
  });
}
