import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/video_sharpness.dart';
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart';

void main() {
  test('three levels, none stronger than the photos\' (owner, 2026-12-26; '
      'spec §10.273)', () {
    expect(
      [for (final level in VideoSharpness.values) (level.label, level.amount)],
      [('Normal', 0.0), ('Crisp', 0.25), ('Sharp', 0.47)],
    );
    expect(videoSharpnessIn({}), VideoSharpness.normal);
    expect(
      videoSharpnessIn({videoSharpnessKey: 'sharp'}),
      VideoSharpness.sharp,
    );
    expect(
      videoSharpnessIn({videoSharpnessKey: 'strong'}),
      VideoSharpness.normal,
    );
  });

  test('kept on the profile a run is given', () {
    expect(const ColorProfile().videoSharpness, 0.0);
    final profile = ColorProfile.fromMap({'video_sharpness': 0.25});
    expect(profile.videoSharpness, 0.25);
    expect(profile.toMap()['video_sharpness'], 0.25);
  });

  test('ffmpeg: the brightness sharpened after the colour, nothing for '
      'none', () {
    expect(videoSharpenFilter(0.0), '');
    expect(videoSharpenFilter(0.25), ',unsharp=5:5:0.25:5:5:0');
    expect(videoSharpenFilter(0.47), ',unsharp=5:5:0.47:5:5:0');
    Float32List filter(double v) =>
        Float32List.fromList([1, 1, 1, 0, 0, 0, 1, 1, v, 1, 0]);
    // One LUT.
    final one = lut3dFilter(
      frameIndices: [0],
      filters: [filter(1)],
      fps: 25,
      lutDir: '/l',
      sharpen: 0.25,
    );
    expect(one.vf, endsWith('interp=trilinear,unsharp=5:5:0.25:5:5:0'));
    // Several: after the table is put on the picture.
    final several = lut3dFilter(
      frameIndices: [0, 50, 100],
      filters: [filter(1), filter(1.5), filter(2)],
      fps: 25,
      lutDir: '/l',
      sharpen: 0.47,
    );
    expect(several.tables, isNotNull);
    expect(
      several.vf,
      endsWith('haldclut=interp=trilinear:shortest=1,unsharp=5:5:0.47:5:5:0'),
    );
    // None: as before.
    expect(
      lut3dFilter(
        frameIndices: [0],
        filters: [filter(1)],
        fps: 25,
        lutDir: '/l',
      ).vf,
      isNot(contains('unsharp')),
    );
  });
}
