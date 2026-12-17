// Cameras' RAW files developed by LibRaw through the tool `uwraw` (spec
// §10.183): what the tool is asked, where it is looked for, and, where
// the tool is built here (`tool/libraw/build.sh`) and the owner's RAW
// files are, a real development.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart' show EngineOs;
import 'package:uwmedia_app/engine/desktop/libraw_tool.dart';
import 'package:uwmedia_app/engine/raw_photo.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('uwmedia_libraw_'));
  tearDown(() {
    rawBalance = true;
    tmp.deleteSync(recursive: true);
  });

  test('what the tool is asked', () {
    expect(libRawArgs('in.ARW', 'out.bmp'), ['in.ARW', 'out.bmp']);
    expect(libRawArgs('in.ARW', 'out.bmp', half: true), [
      '--half',
      'in.ARW',
      'out.bmp',
    ]);
    expect(libRawArgs('in.ARW', 'out.bmp', gains: [0.8, 1, 1.4]), [
      '--gains',
      '0.80000',
      '1.00000',
      '1.40000',
      'in.ARW',
      'out.bmp',
    ]);
  });

  test('the tool is looked for beside the other tools', () {
    expect(libRawToolName(EngineOs.windows), 'uwraw.exe');
    expect(libRawToolName(EngineOs.linux), 'uwraw');
    expect(libRawToolIn(null, EngineOs.linux), isNull);
    expect(libRawToolIn(tmp.path, EngineOs.linux), isNull);
    File(p.join(tmp.path, 'uwraw')).writeAsStringSync('');
    expect(libRawToolIn(tmp.path, EngineOs.linux), p.join(tmp.path, 'uwraw'));
    expect(libRawToolIn(tmp.path, EngineOs.windows), isNull);
  });

  test(
    'a tool that is not there, or fails: no picture, nothing left',
    () async {
      Directory work() => Directory(p.join(tmp.path, 'work'))..createSync();
      final raw = File(p.join(tmp.path, 'a.ARW'))..writeAsStringSync('raw');
      expect(
        await libRawDeveloper(p.join(tmp.path, 'none'), workDir: work)(
          raw.path,
        ),
        isNull,
      );
      expect(Directory(p.join(tmp.path, 'work')).existsSync(), isFalse);
      if (!Platform.isWindows) {
        // A tool that ends with an error (the file is no RAW file).
        final failing = File(p.join(tmp.path, 'uwraw'))
          ..writeAsStringSync('#!/bin/sh\necho "uwraw: no" >&2\nexit 1\n');
        Process.runSync('chmod', ['+x', failing.path]);
        expect(
          await libRawDeveloper(failing.path, workDir: work)(raw.path),
          isNull,
        );
        expect(Directory(p.join(tmp.path, 'work')).existsSync(), isFalse);
      }
    },
  );

  final tool = File(
    p.join('build', 'libraw', Platform.isWindows ? 'uwraw.exe' : 'uwraw'),
  );
  final raws = Directory('test_data/raw_study').existsSync()
      ? [
          for (final file in Directory('test_data/raw_study').listSync())
            if (file.path.toLowerCase().endsWith('.arw')) file.path,
        ]
      : <String>[];
  raws.sort();

  testWidgets(
    'one of the owner\'s RAW files developed: the camera\'s frame, and the '
    'app\'s balance changes the picture',
    (tester) async {
      await tester.runAsync(() async {
        Directory work() =>
            Directory(p.join(tmp.path, 'work'))..createSync(recursive: true);
        final develop = libRawDeveloper(tool.path, workDir: work);
        Future<(int, int, List<double>)> seen(bool balance) async {
          rawBalance = balance;
          final bytes = (await develop(raws.first))!;
          final codec = await ui.instantiateImageCodec(bytes);
          final image = (await codec.getNextFrame()).image;
          codec.dispose();
          final rgba = (await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          ))!.buffer.asUint8List();
          final sums = [0.0, 0.0, 0.0];
          for (var i = 0; i < rgba.length; i += 4 * 97) {
            sums[0] += rgba[i];
            sums[1] += rgba[i + 1];
            sums[2] += rgba[i + 2];
          }
          final size = (image.width, image.height);
          image.dispose();
          return (size.$1, size.$2, sums);
        }

        final camera = await seen(false);
        // The frame the camera's own JPEG has (a Sony ILCE-6700).
        expect((camera.$1, camera.$2), (6192, 4128));
        final own = await seen(true);
        expect((own.$1, own.$2), (6192, 4128));
        // The engine's balance is not the camera's under water: less
        // red against green, or more blue.
        double share(List<double> sums, int c) => sums[c] / sums[1];
        expect(
          (share(own.$3, 0) - share(camera.$3, 0)).abs() +
              (share(own.$3, 2) - share(camera.$3, 2)).abs(),
          greaterThan(0.02),
        );
        expect(Directory(p.join(tmp.path, 'work')).existsSync(), isFalse);
      });
    },
    // Where the tool is built here (tool/libraw/build.sh) and the owner's
    // RAW files are.
    skip: !tool.existsSync() || raws.isEmpty,
  );
}
