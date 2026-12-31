// The styles of a photo (spec §10.261): fixed colour tables laid over the
// correction.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/color_styles.dart';

// A table that gives every colour back as it is.
ColorStyle _identity() {
  const n = colorStyleSize;
  final table = Uint8List(n * n * n * 3);
  var o = 0;
  for (var b = 0; b < n; b++) {
    for (var g = 0; g < n; g++) {
      for (var r = 0; r < n; r++) {
        table[o++] = (r * 255 / (n - 1)).round();
        table[o++] = (g * 255 / (n - 1)).round();
        table[o++] = (b * 255 / (n - 1)).round();
      }
    }
  }
  return ColorStyle('same', table);
}

// Every 7th level of each channel, as pixels.
Uint8List _colours() {
  final out = <int>[];
  for (var r = 0; r < 256; r += 7) {
    for (var g = 0; g < 256; g += 7) {
      for (var b = 0; b < 256; b += 7) {
        out.addAll([r, g, b]);
      }
    }
  }
  return Uint8List.fromList(out);
}

void main() {
  test('the bundled styles, and none', () {
    expect(colorStyleNames, [
      'Golden',
      'Tropical',
      'Deep blue',
      'Soft',
      'Film',
      'Black & white',
    ]);
    for (final name in colorStyleNames) {
      final style = colorStyleNamed(name)!;
      expect(style.name, name);
      expect(
        style.table.length,
        colorStyleSize * colorStyleSize * colorStyleSize * 3,
      );
      // Made once.
      expect(identical(colorStyleNamed(name), style), isTrue);
    }
    expect(colorStyleNamed(colorStyleNone), isNull);
    expect(colorStyleNamed(null), isNull);
    expect(colorStyleNamed('Sepia'), isNull);
  });

  test('a table looked up between its points', () {
    final pixels = _colours();
    final same = applyColorStyle(pixels, _identity());
    var worst = 0;
    for (var i = 0; i < pixels.length; i++) {
      final d = (same[i] - pixels[i]).abs();
      if (d > worst) worst = d;
    }
    // The table's bytes are rounded: within a level.
    expect(worst, lessThanOrEqualTo(1));
  });

  test('the strength mixes the style with the picture as it was', () {
    final pixels = _colours();
    final style = colorStyleNamed('Black & white')!;
    expect(applyColorStyle(pixels, style, strength: 0), pixels);
    final whole = applyColorStyle(pixels, style);
    final half = applyColorStyle(pixels, style, strength: 0.5);
    for (var i = 0; i < pixels.length; i++) {
      expect(
        (half[i] - (pixels[i] + whole[i]) / 2).abs(),
        lessThanOrEqualTo(1),
      );
    }
    // The input is not changed.
    expect(pixels, _colours());
  });

  test('what each style does to a picture', () {
    double mean(Uint8List px, int c) {
      var sum = 0;
      for (var i = c; i < px.length; i += 3) {
        sum += px[i];
      }
      return sum / (px.length / 3);
    }

    final pixels = _colours();
    final grey = Uint8List.fromList([for (var i = 0; i < 3 * 64; i++) 128]);
    // Warm: red over blue on a grey; Deep blue the other way.
    final warm = applyColorStyle(grey, colorStyleNamed('Golden')!);
    expect(warm[0], greaterThan(warm[2] + 10));
    final deep = applyColorStyle(grey, colorStyleNamed('Deep blue')!);
    expect(deep[2], greaterThan(deep[0] + 5));
    // Black & white: no colour left.
    final bw = applyColorStyle(pixels, colorStyleNamed('Black & white')!);
    for (var i = 0; i < bw.length; i += 3) {
      expect((bw[i] - bw[i + 1]).abs(), lessThanOrEqualTo(1));
      expect((bw[i + 1] - bw[i + 2]).abs(), lessThanOrEqualTo(1));
    }
    // Soft: black lifted, white lowered.
    final soft = applyColorStyle(
      Uint8List.fromList([0, 0, 0, 255, 255, 255]),
      colorStyleNamed('Soft')!,
    );
    expect(soft[0], greaterThan(5));
    expect(soft[3], lessThan(250));
    // Every style changes the picture.
    for (final name in colorStyleNames) {
      final styled = applyColorStyle(pixels, colorStyleNamed(name)!);
      var changed = 0;
      for (var c = 0; c < 3; c++) {
        changed += (mean(styled, c) - mean(pixels, c)).abs().round();
      }
      var moved = 0;
      for (var i = 0; i < pixels.length; i++) {
        moved += (styled[i] - pixels[i]).abs();
      }
      expect(moved / pixels.length, greaterThan(2), reason: '$name $changed');
    }
  });

  test('four bytes a pixel: the fourth kept', () {
    final rgba = Uint8List.fromList([200, 100, 50, 7, 10, 20, 30, 200]);
    final out = applyColorStyle(
      rgba,
      colorStyleNamed('Black & white')!,
      stride: 4,
    );
    expect(out[3], 7);
    expect(out[7], 200);
    expect(out[0], out[1]);
  });

  test('the table as a picture for the shader', () {
    final style = colorStyleNamed('Golden')!;
    final strip = style.rgbaStrip;
    const n = colorStyleSize;
    expect(strip.length, n * n * n * 4);
    // The point (r 3, g 5, b 7) at x = 3 + 7n, y = 5.
    final from = ((7 * n + 5) * n + 3) * 3;
    final to = (5 * n * n + 7 * n + 3) * 4;
    expect(strip.sublist(to, to + 3), style.table.sublist(from, from + 3));
    expect(strip[to + 3], 255);
  });
}
