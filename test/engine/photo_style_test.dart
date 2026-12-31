// A photo's style in the run (spec §10.261): laid over the correction,
// by its strength; a photo of its own colour in a run of several.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';
import 'package:uwmedia_app/core/color/color_styles.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/image/jpeg_encoder.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/photo_run.dart';
import 'package:uwmedia_app/hud/hud_painter.dart';

void main() {
  final profiles = mergedColorProfiles(
    File('assets/color.yaml').readAsStringSync(),
    null,
  );
  final punchy = ColorProfile.fromMap(
    profiles['punchy']!.cast<String, dynamic>(),
  );

  testWidgets('a photo written with a style: the correction, then the '
      'style by its strength', (tester) async {
    await tester.runAsync(() async {
      final fonts = TtfFonts(
        (file) => File('assets/fonts/$file').readAsBytesSync(),
      );
      PhotoRun run({ColorStyle? style, double strength = 1.0}) => PhotoRun(
        renderer: HudRenderer(
          fonts,
          HudRules(
            jsonDecode(File('assets/hud_rules.json').readAsStringSync())
                as Map<String, dynamic>,
          ),
        ),
        painter: HudPainter(fonts),
        engine: ColorEngine(punchy),
        style: style,
        styleStrength: strength,
      );
      const width = 80;
      const height = 60;
      final rgb = Uint8List(width * height * 3);
      for (var i = 0; i < rgb.length; i += 3) {
        final x = (i ~/ 3) % width;
        final y = (i ~/ 3) ~/ width;
        rgb[i] = 20 + x ~/ 3;
        rgb[i + 1] = 80 + y;
        rgb[i + 2] = 110 + x;
      }
      final jpeg = encodeJpeg(
        rgb,
        width,
        height,
        quantTables: jpegFinestTables,
      );
      Future<Uint8List> pixels(Uint8List png) async {
        final codec = await ui.instantiateImageCodec(png);
        final image = (await codec.getNextFrame()).image;
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        ))!.buffer.asUint8List();
        image.dispose();
        return data;
      }

      final plain = await pixels(
        await run().process(jpeg, format: PhotoFormat.png),
      );
      final style = colorStyleNamed('Film')!;
      for (final strength in [1.0, 0.4]) {
        final styled = await pixels(
          await run(
            style: style,
            strength: strength,
          ).process(jpeg, format: PhotoFormat.png),
        );
        final want = applyColorStyle(
          plain,
          style,
          strength: strength,
          stride: 4,
        );
        var moved = 0;
        for (var i = 0; i < want.length; i++) {
          expect(styled[i], want[i], reason: 'byte $i at $strength');
          moved += (styled[i] - plain[i]).abs();
        }
        expect(moved / plain.length, greaterThan(1));
      }
    });
  });

  test('the run\'s settings for a photo of its own colour', () {
    const run = ColorBatchSettings(
      source: '',
      output: '/out',
      sourceFiles: ['/a/One.jpg', '/a/Two.jpg'],
      colorProfileName: 'punchy',
      colorStyle: 'Golden',
      colorStyleStrength: 0.7,
      photoColors: {
        '/a/Two.jpg': PhotoColor(
          profileName: 'Auto',
          profile: ColorProfile(),
          auto: true,
          style: 'Soft',
          styleStrength: 0.3,
        ),
      },
    );
    // Without a profile there is no correction, and no style.
    expect(run.colorCorrect, isFalse);
    expect(run.photoStyle, isNull);
    expect(identical(run.forFile('/a/One.jpg'), run), isTrue);
    final two = run.forFile('/a/Two.jpg');
    expect(two.colorCorrect, isTrue);
    expect(two.autoColor, isTrue);
    expect(two.colorProfileName, 'Auto');
    expect(two.photoStyle?.name, 'Soft');
    expect(two.colorStyleStrength, 0.3);
    expect(two.output, '/out');
    expect(two.sourceFiles, run.sourceFiles);
    // The name of the file written follows its own profile.
    expect(two.naming.color, 'Auto');
    // Off for a photo: neither correction nor style.
    const off = ColorBatchSettings(
      source: '/a/One.jpg',
      output: '/out',
      photoColors: {
        '/a/One.jpg': PhotoColor(profileName: 'Off', profile: null),
      },
    );
    expect(off.forFile('/a/One.jpg').colorCorrect, isFalse);
    expect(off.forFile('/a/One.jpg').naming.color, isNull);
  });

  test('the run\'s settings for a photo with a part kept of its own (spec '
      '§10.281)', () {
    const zoomed = PictureCut(size: 0.5, at: 0.2);
    const run = ColorBatchSettings(
      source: '',
      output: '/out',
      sourceFiles: ['/a/One.jpg', '/a/Two.jpg', '/a/Three.jpg'],
      photoColors: {
        '/a/Two.jpg': PhotoColor(profileName: 'punchy', profile: null),
      },
      photoCuts: {
        '/a/Two.jpg': zoomed,
        // The whole photo is no part.
        '/a/Three.jpg': PictureCut(),
      },
    );
    expect(run.photoCutOf('/a/One.jpg'), isNull);
    expect(run.photoCutOf('/a/Two.jpg'), zoomed);
    expect(run.photoCutOf('/a/Three.jpg'), isNull);
    // The same with the photo's own colour.
    expect(run.forFile('/a/Two.jpg').photoCutOf('/a/Two.jpg'), zoomed);
    // The run's own cut (one photo, the Color page's) where a photo has
    // none of its own.
    const square = PictureCut(shape: ShareShape.squareCropped);
    const one = ColorBatchSettings(
      source: '/a/One.jpg',
      output: '/out',
      outputSize: OutputSize.original(square),
      photoCuts: {'/a/Two.jpg': zoomed},
    );
    expect(one.photoCutOf('/a/One.jpg'), square);
    expect(one.photoCutOf('/a/Two.jpg'), zoomed);
  });
}
