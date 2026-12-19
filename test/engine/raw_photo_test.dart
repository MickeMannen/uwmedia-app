// A RAW photo read for the app (spec §10.172): developed by the system
// where it can, else the camera's JPEG inside the file; and a real Color
// run on one of the owner's RAW files (`test_data/raw_study/`, private
// and not in git: the run skips itself without them or without exiftool).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/hud/hud_fonts.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/metadata/jpeg_exif.dart';
import 'package:uwmedia_app/core/metadata/media_dates.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/desktop/exiftool.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';
import 'package:uwmedia_app/engine/media_file_dates.dart';
import 'package:uwmedia_app/engine/native_tools.dart';
import 'package:uwmedia_app/engine/photo_run.dart';
import 'package:uwmedia_app/engine/raw_photo.dart';
import 'package:uwmedia_app/hud/hud_painter.dart';

import '../core/metadata/raw_dates_test.dart' show tiff;
import '../helpers/tools.dart';
import 'desktop/color_batch_test.dart' show Heard;

// A RAW file built as TIFF is, with a JPEG of [length] bytes in it.
Uint8List _raw(int length) {
  final data = ByteData(200 + length);
  data
    ..setUint8(0, 0x49)
    ..setUint8(1, 0x49)
    ..setUint16(2, 42, Endian.little)
    ..setUint32(4, 8, Endian.little)
    ..setUint16(8, 2, Endian.little);
  void entry(int n, int tag, int value) {
    final at = 10 + n * 12;
    data
      ..setUint16(at, tag, Endian.little)
      ..setUint16(at + 2, 4, Endian.little)
      ..setUint32(at + 4, 1, Endian.little)
      ..setUint32(at + 8, value, Endian.little);
  }

  entry(0, 0x0201, 200);
  entry(1, 0x0202, length);
  return data.buffer.asUint8List()
    ..[200] = 0xFF
    ..[201] = 0xD8;
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('uwmedia_raw_'));
  tearDown(() {
    rawDeveloper = null;
    rawDeepDeveloper = null;
    tmp.deleteSync(recursive: true);
  });

  test('a preview may develop a RAW file smaller; a run never does (spec '
      '§10.221)', () async {
    final file = File(p.join(tmp.path, 'DSC2.ARW'))..writeAsBytesSync(_raw(50));
    addTearDown(() => rawPreviewDeveloper = null);
    rawDeveloper = (path) async => Uint8List.fromList([1]);
    rawPreviewDeveloper = (path) async => Uint8List.fromList([2]);
    expect(await photoBytes(file.path, preview: true), [2]);
    expect(await photoBytes(file.path), [1]);
    // None for previews: the whole one.
    rawPreviewDeveloper = null;
    expect(await photoBytes(file.path, preview: true), [1]);
  });

  test('a photo that is no RAW file is read as it is', () async {
    final jpg = File(p.join(tmp.path, 'a.jpg'))..writeAsBytesSync([1, 2, 3]);
    rawDeveloper = (path) async => fail('not asked for a JPEG');
    final (bytes, raw) = await readPhoto(jpg.path);
    expect(bytes, [1, 2, 3]);
    expect(raw, isNull);
  });

  test(
    "a RAW file: the system's developer first, the camera's JPEG else",
    () async {
      final file = File(p.join(tmp.path, 'DSC1.ARW'))
        ..writeAsBytesSync(_raw(50));
      final asked = <String>[];
      rawDeveloper = (path) async {
        asked.add(path);
        return Uint8List.fromList([9, 9]);
      };
      var (bytes, raw) = await readPhoto(file.path);
      expect(bytes, [9, 9]);
      expect(raw, RawSource.developed);
      expect(asked, [file.path]);

      // A camera the system does not know: the JPEG in the file.
      rawDeveloper = (path) async => null;
      (bytes, raw) = await readPhoto(file.path);
      expect((bytes.length, raw), (50, RawSource.cameraJpeg));
      // No developer at all (Android, Linux, Windows): the same.
      rawDeveloper = null;
      expect((await readPhoto(file.path)).$2, RawSource.cameraJpeg);
      expect(await photoBytes(file.path), hasLength(50));
      expect(
        cameraJpegMessage('DSC1.ARW'),
        startsWith("DSC1.ARW: the camera's JPEG"),
      );
    },
  );

  test('a RAW file with nothing to read is said, by its name', () async {
    final file = File(p.join(tmp.path, 'IMG_1.CR3'))
      ..writeAsBytesSync(utf8.encode('....ftypcrx and nothing built as TIFF'));
    await expectLater(
      readPhoto(file.path),
      throwsA(
        isA<EngineException>().having(
          (e) => e.message,
          'message',
          contains('IMG_1.CR3'),
        ),
      ),
    );
  });

  test("a RAW file's dates are read, and one not built as TIFF has none", () {
    final none = File(p.join(tmp.path, 'a.raf'))
      ..writeAsBytesSync([1, 2, 3, 4]);
    expect(readFileDates(none.path), isEmpty);
    expect(hasMediaDates('a.arw'), isFalse, reason: 'read only, never written');
  });

  test('without exiftool (the store build, a phone): a RAW file\'s date '
      'and camera are read as a JPEG\'s are, and it is never written '
      '(spec §10.192)', () async {
    final raw = File(p.join(tmp.path, 'DSC00001.ARW'))
      ..writeAsBytesSync(tiff(offset: '+08:00'));
    final before = raw.readAsBytesSync();
    final own = NativeExiftool();
    final meta = await own.metadata(raw.path);
    expect(meta?['EXIF:Model'], 'ILCE-6700');
    // The date a dive is found by, as a JPEG's.
    expect(localCreationDate(meta), naive(2026, 12, 9, 8, 56, 15));
    // Asked to write a date into it: nothing is written.
    await own.setTags(raw.path, {
      'EXIF:DateTimeOriginal': '2020:01:01 00:00:00',
    });
    expect(raw.readAsBytesSync(), before);
    expect(hasMediaDates(raw.path), isFalse);
    // With exiftool the same is refused before the tool is run.
    await expectLater(
      Exiftool(p.join(tmp.path, 'no-exiftool'))
          .setTags(raw.path, {'EXIF:DateTimeOriginal': '2020:01:01 00:00:00'}),
      throwsA(
        isA<EngineException>().having(
          (e) => e.message,
          'message',
          rawNeverWrittenMessage,
        ),
      ),
    );
    expect(raw.readAsBytesSync(), before);
  });

  test(
    'without exiftool the result of a RAW photo, and of a JPEG, carries '
    'the camera, the lens and the exposure with the dates (spec §10.195)',
    () async {
      final raw = File(p.join(tmp.path, 'DSC00002.ARW'))
        ..writeAsBytesSync(
          writeTiffCamera(tiff(offset: '+08:00'), [
            (ifd: 1, tag: 0x829D, type: 5, numbers: [63, 10]),
            (
              ifd: 1,
              tag: 0xA434,
              type: 2,
              numbers: [...'E 16-50'.codeUnits, 0],
            ),
          ]),
        );
      final before = raw.readAsBytesSync();
      for (final source in [raw.path, null]) {
        final result = File(p.join(tmp.path, 'result.jpg'))
          ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
        // The second time from a JPEG: the first result is the source.
        final from =
            source ??
            (File(p.join(tmp.path, 'shot.jpg'))..writeAsBytesSync(
                  withJpegCamera(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]), [
                    (
                      ifd: 0,
                      tag: 0x0110,
                      type: 2,
                      numbers: [...'ILCE-6700'.codeUnits, 0],
                    ),
                    (ifd: 1, tag: 0x829D, type: 5, numbers: [63, 10]),
                    (
                      ifd: 1,
                      tag: 0xA434,
                      type: 2,
                      numbers: [...'E 16-50'.codeUnits, 0],
                    ),
                  ]),
                ))
                .path;
        expect(await NativeExiftool().copyAll(from, result.path), isEmpty);
        final camera = readFileCamera(result.path);
        String textOf(int tag) =>
            String.fromCharCodes(camera.firstWhere((v) => v.tag == tag).numbers)
                .replaceAll('\x00', '');
        expect(textOf(0x0110), 'ILCE-6700');
        expect(textOf(0xA434), 'E 16-50');
        expect(camera.firstWhere((v) => v.tag == 0x829D).numbers, [63, 10]);
        if (source != null) {
          expect(
            readFileDates(result.path)['EXIF:DateTimeOriginal'],
            '2026:12:09 08:56:15',
          );
        }
      }
      expect(raw.readAsBytesSync(), before);
    },
  );

  testWidgets('a RAW file developed at more than 8 bits: the correction '
      'starts from those (spec §10.174)', (tester) async {
    await tester.runAsync(() async {
      final fonts = TtfFonts(
        (file) => File('assets/fonts/$file').readAsBytesSync(),
        inkTables: InkTables.parse(
          File('assets/fonts/ink_tables.bin').readAsBytesSync(),
        ),
      );
      final run = PhotoRun(
        renderer: HudRenderer(
          fonts,
          HudRules(
            jsonDecode(File('assets/hud_rules.json').readAsStringSync())
                as Map<String, dynamic>,
          ),
        ),
        painter: HudPainter(fonts),
        engine: ColorEngine(
          ColorProfile.fromMap(
            mergedColorProfiles(
              File('assets/color.yaml').readAsStringSync(),
              null,
            )['default']!.cast<String, dynamic>(),
          ),
        ),
      );
      // Water above, sand below, 96 by 64, at 16 bits.
      const w = 96, h = 64;
      final rgb = Uint16List(w * h * 3);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final i = (y * w + x) * 3;
          rgb[i] = (10 + x ~/ 4 + (y > h ~/ 2 ? 20 : 0)) * 257 + x;
          rgb[i + 1] = (70 + y) * 257 + x;
          rgb[i + 2] = (120 + x ~/ 2 - (y > h ~/ 2 ? 30 : 0)) * 257;
        }
      }
      final deep = DeepImage(w, h, rgb);
      expect(deep.bytes[1], 70);
      expect(deep.cropped(10, 4, 20, 8).rgb, hasLength(20 * 8 * 3));

      final file = File(p.join(tmp.path, 'DSC1.ARW'))
        ..writeAsBytesSync(_raw(50));
      final asked = <String>[];
      rawDeepDeveloper = (path) async {
        asked.add(path);
        return deep;
      };
      rawDeveloper = (path) async => fail('the 8-bit developer is not asked');
      final target = p.join(tmp.path, 'DSC1.jpg');
      final lines = await run.processFile(file.path, target);
      expect(lines, isEmpty);
      expect(asked, [file.path]);
      final written = File(target).readAsBytesSync();
      expect(written.sublist(0, 2), [0xFF, 0xD8]);
      final codec = await ui.instantiateImageCodec(written);
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (w, h));
      // Corrected: the red the water lacked is back in the sand.
      final pixels = (await image.toByteData())!;
      final sand = ((h - 4) * w + w ~/ 2) * 4;
      expect(
        pixels.getUint8(sand),
        greaterThan(deep.bytes[((h - 4) * w + w ~/ 2) * 3]),
      );

      // With a window: only it is written.
      final cut = p.join(tmp.path, 'cut.jpg');
      await run.processFile(
        file.path,
        cut,
        cut: const PictureCut(shape: ShareShape.squareCropped),
      );
      final cutImage = (await (await ui.instantiateImageCodec(
        File(cut).readAsBytesSync(),
      )).getNextFrame()).image;
      expect((cutImage.width, cutImage.height), (h, h));

      // Without the colour correction there is nothing to gain: the
      // picture is read at 8 bits.
      asked.clear();
      rawDeveloper = null;
      rawDeepDeveloper = (path) async => fail('not asked without colour');
      // (The made-up file's own JPEG is no picture, which is what is
      // said: the 16-bit developer was not asked.)
      await expectLater(
        run.processFile(
          file.path,
          p.join(tmp.path, 'plain.jpg'),
          colorCorrect: false,
        ),
        throwsA(isA<EngineException>()),
      );
      rawDeepDeveloper = null;
    });
  });

  test("the gains asked of the RAW development: the engine's balance, "
      'against green', () {
    // The engine's grey-world factors, as its analysis gives them.
    final gains = balanceGainsOf((0.867, 0.881, 1.0))!;
    expect(gains[1], 1.0);
    expect(gains[0], closeTo(0.984, 0.001));
    expect(gains[2], closeTo(1.135, 0.001));
    // The camera's balance is the engine's already: left as it is.
    expect(balanceGainsOf((1.0, 1.0, 1.0)), isNull);
    expect(balanceGainsOf((0.9, 0.9, 0.905)), isNull);
    expect(rawBalanceLeast, 0.01);
    // No number to go by.
    expect(balanceGainsOf((0.0, 1.0, 1.0)), isNull);
    expect(balanceGainsOf((double.nan, 1.0, 1.0)), isNull);
    expect(balanceGainsOf((1.0, double.infinity, 1.0)), isNull);
  });

  testWidgets('the white balance of a RAW file: asked of the decoder as '
      'gains, or not at all with it off', (tester) async {
    final calls = <MethodCall>[];
    const channel = MethodChannel('uwmedia/media_engine');
    // A small grey-blue picture as the small development: more blue
    // than red.
    late Uint8List small;
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..drawRect(
          const ui.Rect.fromLTWH(0, 0, 64, 48),
          ui.Paint()..color = const ui.Color(0xFF305070),
        )
        ..drawRect(
          const ui.Rect.fromLTWH(0, 24, 64, 24),
          ui.Paint()..color = const ui.Color(0xFF8090A0),
        );
      final image = await recorder.endRecording().toImage(64, 48);
      small = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
          .asUint8List();
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return small;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.runAsync(() async {
      rawBalance = true;
      final gains = await rawBalanceGains('/photos/a.ARW');
      // The small development first, with the camera's balance.
      expect(calls.single.method, 'rawDevelop');
      expect((calls.single.arguments as Map)['scale'], 0.125);
      expect((calls.single.arguments as Map).containsKey('gains'), isFalse);
      calls.clear();
      final developed = await systemRawDeveloper('/photos/a.ARW');
      expect(developed, small);
      // Small, then whole with what the engine's balance asks.
      expect(calls, hasLength(2));
      final whole = calls.last.arguments as Map;
      expect(whole['path'], '/photos/a.ARW');
      expect(whole.containsKey('scale'), isFalse);
      if (gains == null) {
        expect(whole.containsKey('gains'), isFalse);
      } else {
        expect(whole['gains'], gains);
        expect(gains[1], 1.0);
      }

      // Off: one development, as the camera had it.
      calls.clear();
      rawBalance = false;
      expect(await rawBalanceGains('/photos/a.ARW'), isNull);
      await systemRawDeveloper('/photos/a.ARW');
      expect(calls, hasLength(1));
      expect((calls.single.arguments as Map).containsKey('gains'), isFalse);
      rawBalance = true;
    });
  });

  final owners = Directory('test_data/raw_study');
  final sample = owners.existsSync()
      ? owners
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.arw'))
            .map((f) => f.path)
            .fold<String?>(
              null,
              (a, b) => a == null || b.compareTo(a) < 0 ? b : a,
            )
      : null;
  final skip = sample == null
      ? "needs the owner's RAW files in test_data/raw_study"
      : hasTool('exiftool') && hasTool('ffmpeg')
      ? null
      : 'needs exiftool and ffmpeg on the PATH';

  testWidgets(
    "a Color run on a camera's RAW file: a JPEG, its dates kept",
    (tester) async {
      await tester.runAsync(() async {
        for (final family in fontRegistry.values) {
          for (final file in family.values) {
            final loader = FontLoader(fontFamilyOf(file))
              ..addFont(
                Future.value(
                  ByteData.sublistView(
                    File('assets/fonts/$file').readAsBytesSync(),
                  ),
                ),
              );
            await loader.load();
          }
        }
        final fonts = TtfFonts(
          (file) => File('assets/fonts/$file').readAsBytesSync(),
          inkTables: InkTables.parse(
            File('assets/fonts/ink_tables.bin').readAsBytesSync(),
          ),
        );
        final found = await ToolFinder.forThisMachine().findAll(const {});
        final tools = (
          ffmpeg: FfmpegTools(
            ffmpeg: found[toolFfmpeg]!,
            ffprobe: found[toolFfprobe],
            os: currentEngineOs(),
          ),
          exiftool: Exiftool(found[toolExiftool]!),
        );
        final work = Directory(p.join(tmp.path, 'work'))..createSync();
        final out = Directory(p.join(tmp.path, 'out'))..createSync();
        final batch = ColorBatch(
          tools: tools,
          renderer: HudRenderer(
            fonts,
            HudRules(
              jsonDecode(File('assets/hud_rules.json').readAsStringSync())
                  as Map<String, dynamic>,
            ),
          ),
          painter: HudPainter(fonts),
          tempDir: (prefix) => work.createTempSync(prefix),
        );
        final before = File(sample!).readAsBytesSync();
        final heard = Heard();
        // No developer here (the test runner is no Apple app): the
        // camera's JPEG inside the file, and the run says so.
        rawDeveloper = null;
        final results = await batch.run(
          ColorBatchSettings(
            source: sample,
            output: out.path,
            sourceFiles: [sample],
            colorProfileName: 'default',
            colorProfile: ColorProfile.fromMap(
              mergedColorProfiles(
                File('assets/color.yaml').readAsStringSync(),
                null,
              )['default']!.cast<String, dynamic>(),
            ),
          ),
          heard,
        );
        expect(
          results.map((r) => r.status),
          everyElement(FileStatus.done),
          reason: '$results ${heard.messages}',
        );
        final written = out.listSync().whereType<File>().single;
        expect(p.extension(written.path), '.jpg');
        expect(
          p.basenameWithoutExtension(written.path),
          p.basenameWithoutExtension(sample),
        );
        final bytes = written.readAsBytesSync();
        expect(bytes.sublist(0, 2), [0xFF, 0xD8]);
        expect(heard.messages.join('\n'), contains("the camera's JPEG"));
        // The picture's own time and camera, from the RAW file.
        final was = await tools.exiftool.tags(sample, [
          'DateTimeOriginal',
          'Model',
        ]);
        final has = await tools.exiftool.tags(written.path, [
          'DateTimeOriginal',
          'Model',
          'ImageWidth',
          'ImageHeight',
          'Orientation',
        ]);
        expect(has['DateTimeOriginal'], was['DateTimeOriginal']);
        expect(has['Model'], was['Model']);
        expect(int.parse(has['ImageWidth']!), greaterThan(3000));
        expect(const ['', '1'], contains(has['Orientation'] ?? ''));
        // The app's own reader reads the RAW file's time too.
        expect(readFileDates(sample)['EXIF:DateTimeOriginal'], isNotNull);
        // The RAW file is as it was.
        expect(File(sample).readAsBytesSync(), before);
      });
    },
    skip: skip != null,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('what a page says of the pairs among its files (spec §10.200)', () {
    expect(pairsTakenText(const []), '');
    // A run's line for the file left out (owner, 2026-12-18).
    expect(
      pairLeftMessage(('/m/DSC09702.jpeg', '/m/DSC09702.arw')),
      'DSC09702.jpeg: not used, DSC09702.arw used',
    );
    expect(
      pairsTakenText(const [('/m/a.JPG', '/m/a.ARW')]),
      '. RAW + JPEG pair detected, RAW is used',
    );
    expect(
      pairsTakenText(const [
        ('/m/a.JPG', '/m/a.ARW'),
        ('/m/b.JPG', '/m/b.ARW'),
      ]),
      '. 2 RAW + JPEG pairs detected, RAW is used',
    );
    // Where the RAW data is not developed the JPEG is the one taken.
    expect(
      pairsTakenText(const [('/m/a.ARW', '/m/a.JPG')]),
      '. RAW + JPEG pair detected, JPEG is used',
    );
  });
}
