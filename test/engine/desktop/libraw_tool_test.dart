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
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uwmedia_libraw_');
    libRawGainsForget();
  });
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

  testWidgets('for a preview: developed at half the size, once where no '
      'gains are set (owner on Windows, 2026-12-18; spec §10.221)', (
    tester,
  ) async {
    await tester.runAsync(() async {
      // A grey picture, which the engine's balance leaves as it is.
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
          .drawColor(const ui.Color(0xFF808080), ui.BlendMode.src);
      final image = await recorder.endRecording().toImage(4, 4);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      final grey = File(p.join(tmp.path, 'grey.png'))
        ..writeAsBytesSync(png.buffer.asUint8List());
      // A tool that writes down what it is asked, and gives the grey
      // picture.
      final log = File(p.join(tmp.path, 'asked.txt'));
      final fake = File(p.join(tmp.path, 'uwraw'))
        ..writeAsStringSync(
          '#!/bin/sh\necho "\$@" >> "${log.path}"\n'
          'for last; do :; done\n'
          'cp "${grey.path}" "\$last"\n',
        );
      Process.runSync('chmod', ['+x', fake.path]);
      Directory work() =>
          Directory(p.join(tmp.path, 'work'))..createSync(recursive: true);
      final raw = File(p.join(tmp.path, 'a.ARW'))..writeAsStringSync('raw');
      List<String> asked() {
        final lines = log.readAsLinesSync();
        log.deleteSync();
        return [for (final line in lines) line.split(' ').first];
      }

      final small = libRawDeveloper(fake.path, workDir: work, small: true);
      // The camera's balance: the half-size picture alone.
      rawBalance = false;
      expect(await small(raw.path), isNotNull);
      expect(asked(), ['--half']);
      // The engine's balance of a grey picture sets no gains: the
      // half-size one looked at is the preview's.
      rawBalance = true;
      expect(await small(raw.path), isNotNull);
      expect(asked(), ['--half']);
      // A run's: the whole size.
      rawBalance = false;
      expect(
        await libRawDeveloper(fake.path, workDir: work)(raw.path),
        isNotNull,
      );
      expect(asked(), [raw.path]);
      // The balance looked at above is kept for the file: the whole
      // size is one development, not a look and then it (spec §10.282).
      rawBalance = true;
      expect(
        await libRawDeveloper(fake.path, workDir: work)(raw.path),
        isNotNull,
      );
      expect(asked(), [raw.path]);
      // A file changed is looked at again.
      raw.writeAsStringSync('another raw file');
      expect(
        await libRawDeveloper(fake.path, workDir: work)(raw.path),
        isNotNull,
      );
      expect(asked(), ['--half', raw.path]);
    });
  }, skip: Platform.isWindows);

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
        // For a preview: half the size, still wider than the preview.
        rawBalance = true;
        final small = (await libRawDeveloper(
          tool.path,
          workDir: work,
          small: true,
        )(raws.first))!;
        final codec = await ui.instantiateImageCodec(small);
        final picture = (await codec.getNextFrame()).image;
        codec.dispose();
        expect((picture.width, picture.height), (3096, 2064));
        picture.dispose();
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
