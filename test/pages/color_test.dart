// The Color page (lib/pages/color/) on a made-up engine, the bundled
// template tree and a temporary folder: the fields it keeps under the
// Python app's names, the source count, the preview of a clip with the
// invented FIT dive of the FIT edit fixture matched to it, the clock offset
// and "Set" from a dive time, adding an overlay from the picker and moving
// and resizing it on the preview, and the settings a run is started with,
// with its progress and the batch gate; then the page on screen.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/hud_kit.dart';
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/color/auto_color.dart';
import 'package:uwmedia_app/core/color/color_adjust.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';
import 'package:uwmedia_app/core/color/color_styles.dart';
import 'package:uwmedia_app/core/color/video_sharpness.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/crop/crop_track.dart'
    show CropKeyframe, CropTrack;
import 'package:uwmedia_app/core/crop/subject_follow.dart'
    show TrackedBox, followedKeyframes;
import 'package:uwmedia_app/core/engine/compare.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/engine/video_parts.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';
import 'package:uwmedia_app/core/image/jpeg_encoder.dart';
import 'package:uwmedia_app/core/metadata/media_dates.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/pages/dive_matches.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/core/util/py_strftime.dart';
import 'package:uwmedia_app/core/watermark/watermark.dart';
import 'package:uwmedia_app/engine/app_window.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart'
    show EngineException;
import 'package:uwmedia_app/engine/garmin_client.dart';
import 'package:uwmedia_app/engine/garmin_fetch.dart' show garminKeySecret;
import 'package:uwmedia_app/engine/mobile_engine.dart' show SubjectTracker;
import 'package:uwmedia_app/engine/raw_photo.dart' show rawDeveloper;
import 'package:uwmedia_app/engine/result_folder.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/engine/watermark_store.dart';
import 'package:uwmedia_app/hud/hud_layer_stream.dart';
import 'package:uwmedia_app/pages/color/color_controller.dart';
import 'package:uwmedia_app/pages/color/color_page.dart';
import 'package:uwmedia_app/pages/color/photo_choices.dart';
import 'package:uwmedia_app/pages/color/review_page.dart';
import 'package:uwmedia_app/pages/color/subject_stage.dart'
    show grabbedFrames, playedOrGrabbed, subjectSmoothness, switchingFrames;
import 'package:uwmedia_app/pages/color/subject_stage_page.dart'
    show SubjectStagePage;
import 'package:uwmedia_app/pages/color/video_page.dart';
import 'package:uwmedia_app/pages/shared/garmin_offer.dart' show garminNoneText;
import 'package:uwmedia_app/pages/shared/loading_icon.dart' show AppIconMark;
import 'package:uwmedia_app/pages/shared/logs_folder.dart';
import 'package:uwmedia_app/pages/shared/phone_files.dart';
import 'package:uwmedia_app/pages/shared/place_menu.dart';
import 'package:uwmedia_app/pages/shared/save_to.dart';
import 'package:uwmedia_app/widgets/run_progress.dart';
import 'package:uwmedia_app/widgets/section_card.dart';
import 'package:uwmedia_app/widgets/video_timeline.dart';

import '../helpers/menus.dart';
import 'photos_test.dart' show FakePhotos;

/// Answers from a script: the clip's tags, size and frames; draws nothing;
/// a run hands its settings over and plays back [script].
class FakeEngine implements ColorPageEngine, QuickFrames {
  MediaTags? tags;
  final frames = <double>[];

  /// The quick frames asked for, and whether the engine has them.
  final quick = <double>[];
  @override
  bool quickFrames = false;

  @override
  Future<RgbImage?> quickFrameAt(
    String path,
    double seconds,
    int width,
    int height,
  ) async {
    quick.add(seconds);
    return RgbImage(width, height, Uint8List(width * height * 3));
  }

  final drawn = <List<HudLayerSource>>[];
  final waypoints = <Waypoint?>[];
  ColorBatchSettings? ran;
  void Function(ColorBatchListener listener)? script;
  List<FileResult> results = const [];
  bool stopped = false;

  /// A run ends only when this does.
  Future<void>? hold;

  /// A file's own tags, by its name; the others have [tags].
  final tagsOf = <String, MediaTags?>{};

  /// The files whose tags were asked for.
  final read = <String>[];

  /// A file's tags are given only when this ends.
  Future<void>? holdTags;

  @override
  Future<MediaTags?> metadata(String path) async {
    read.add(p.basename(path));
    if (holdTags != null) {
      await holdTags;
    }
    return tagsOf.containsKey(p.basename(path))
        ? tagsOf[p.basename(path)]
        : tags;
  }

  /// The frames of the video the engine says it has: ten seconds.
  int videoFrames = 250;

  @override
  Future<({double fps, int frames})> videoFacts(String path) async =>
      (fps: 25.0, frames: videoFrames);

  @override
  Future<(int, int)> dimensions(String path) async => (1280, 720);

  /// Whether a frame's red goes from none at its left edge to all at its
  /// right one: what is cut out of it says where it was cut.
  bool ramp = false;

  @override
  Future<RgbImage?> frameAt(
    String path,
    double seconds,
    int width,
    int height,
  ) async {
    frames.add(seconds);
    final rgb = Uint8List(width * height * 3);
    if (ramp) {
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          rgb[(y * width + x) * 3] = (x * 255 / (width - 1)).round();
        }
      }
    }
    return RgbImage(width, height, rgb);
  }

  @override
  Future<ui.Image> overlaid(
    ui.Image base,
    List<HudLayerSource> layers,
    Waypoint? waypoint,
    List<Waypoint>? waypoints,
  ) async {
    drawn.add(layers);
    this.waypoints.add(waypoint);
    return base.clone();
  }

  @override
  Future<List<FileResult>> run(
    ColorBatchSettings settings,
    ColorBatchListener listener,
  ) async {
    ran = settings;
    script?.call(listener);
    await hold;
    return results;
  }

  @override
  Future<void> stop() async => stopped = true;
}

/// A tracker that waits for [hold] and then gives [boxes], or fails
/// when it has none.
class _HeldTracker implements SubjectTracker {
  Completer<void> hold = Completer();
  List<TrackedBox>? boxes;
  int stops = 0;

  @override
  Future<({List<TrackedBox> boxes, double? lost, bool stopped})> track(
    String path, {
    required double start,
    required ({double x, double y, double width, double height}) box,
    double? end,
    bool backward = false,
    void Function(double fraction)? onProgress,
  }) async {
    await hold.future;
    final boxes = this.boxes;
    if (boxes == null) {
      throw const EngineException('The subject could not be followed');
    }
    return (
      boxes: backward ? const <TrackedBox>[] : boxes,
      lost: null,
      stopped: false,
    );
  }

  @override
  Future<void> stopTracking() async {
    stops++;
    if (!hold.isCompleted) {
      hold.complete();
    }
  }
}

/// A subject going right, with a jump on the way: followed with two
/// stretches to doubt.
class _JumpTracker implements SubjectTracker {
  @override
  Future<({List<TrackedBox> boxes, double? lost, bool stopped})> track(
    String path, {
    required double start,
    required ({double x, double y, double width, double height}) box,
    double? end,
    bool backward = false,
    void Function(double fraction)? onProgress,
  }) async => (
    boxes: backward
        ? const <TrackedBox>[]
        : [
            for (var i = 0; i <= 300; i++)
              TrackedBox(
                start + i / 50,
                0.2 +
                    0.2 * i / 300 +
                    (i >= 100 ? 0.15 : 0) +
                    (i >= 200 ? 0.15 : 0),
                0.4,
                0.1,
                0.2,
                confidence: 0.9,
              ),
          ],
    lost: null,
    stopped: false,
  );

  @override
  Future<void> stopTracking() async {}
}

/// Where the picture [image] was cut out of a frame of [FakeEngine.ramp]:
/// its left edge, as a share of the frame's width.
Future<double> _leftOf(ui.Image image) async {
  final data = (await image.toByteData())!;
  return data.getUint8(0) / 255;
}

/// Waits until [done] (at most five seconds). The preview is reshaped
/// through `dart:ui`'s pixel decoding, which answers from the engine and
/// not the event queue, so `pumpEventQueue` alone can return before it,
/// as it did under the whole suite's load.
Future<void> _settled(bool Function() done) async {
  final until = DateTime.timestamp().add(const Duration(seconds: 5));
  while (!done() && DateTime.timestamp().isBefore(until)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

// The page's work on real files takes real time, which the test's clock
// does not pass: while a frame is still asked for (a spinner turning),
// wait in real time, then settle. With the whole suite running, a fixed
// 300 ms was not always enough and pumpAndSettle timed out on the spinner.
Future<void> _settleReal(WidgetTester tester) async {
  for (var i = 0; i < 100 && tester.binding.hasScheduledFrame; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  final fixture = jsonDecode(
    utf8.decode(
      gzip.decode(
        File('test/fixtures/python_reference/dives/fit_edit_cases.json.gz')
            .readAsBytesSync(),
      ),
    ),
  ) as Map<String, dynamic>;
  final fit = base64.decode(
    (fixture['sources'] as Map<String, dynamic>)['air'] as String,
  );
  final dive = parseLogFile('/x/dive.fit', fit)!.single;
  final profiles = mergedColorProfiles(
    File('assets/color.yaml').readAsStringSync(),
    null,
  );

  late Directory tmp;
  late ConfigStore config;
  late BatchGate gate;
  late RunningJobs jobs;
  late FakeEngine engine;
  late String media;
  late String logs;
  late String clip;

  ColorController controller({
    Future<RgbImage> Function((ColorProfile, RgbImage) job)? correct,
    WatermarkStore? watermarks,
    bool compareOffered = false,
    bool partsJoined = false,
    bool dehazeOffered = false,
    Future<int?> Function(String dir)? freeSpace,
    SubjectTracker? tracker,
    String? firstProfile,
    Future<RgbImage?> Function(String path)? readSmall,
  }) => ColorController(
    dehazeOffered: dehazeOffered,
    readSmall: readSmall,
    subjectTracker: tracker,
    firstProfile: firstProfile,
    partsJoined: partsJoined,
    compareOffered: compareOffered,
    freeSpace: freeSpace,
    correct: correct,
    watermarkStore: watermarks,
    config: config,
    gate: gate,
    home: '/Users/diver',
    engine: () async => engine,
    profiles: profiles,
    templates: TemplateTree(
      bundled: DiskTemplateFolder('assets/overlays/templates'),
    ),
    tempDir: (prefix) => (Directory(
      p.join(tmp.path, 'work'),
    )..createSync()).createTempSync(prefix),
    templateBytes: (path) async => File(path).readAsBytesSync(),
    clock: () => 0,
    now: () => naive(2026, 1, 1),
  );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uwmedia_color_page_');
    config = ConfigStore(() => Directory(p.join(tmp.path, 'config')));
    gate = BatchGate(jobs: jobs = RunningJobs());
    engine = FakeEngine();
    media = (Directory(p.join(tmp.path, 'media'))..createSync()).path;
    logs = (Directory(p.join(tmp.path, 'logs'))..createSync()).path;
    File(p.join(logs, 'dive.fit')).writeAsBytesSync(fit);
    // First by name: the clip the preview shows.
    clip = p.join(media, 'Abyss.MP4');
    File(clip).writeAsStringSync('not decoded here');
    File(p.join(media, 'Fish.jpg')).writeAsStringSync('x');
    File(p.join(media, 'Crab.JPG')).writeAsStringSync('x');
    File(p.join(media, '.hidden')).writeAsStringSync('x');
    // The clip begins two minutes into the dive, on the camera's clock.
    final start = dive.startTime.add(const Duration(minutes: 2));
    engine.tags = {
      'QuickTime:CreationDate':
          '${pyStrftime(start, '%Y:%m:%d %H:%M:%S')}+00:00',
    };
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('a RAW + JPEG pair in the source: the page says which is taken', () {
    final folder = Directory.systemTemp.createTempSync('uwmedia_pair_');
    addTearDown(() => folder.deleteSync(recursive: true));
    File('${folder.path}/DSC1.ARW').writeAsBytesSync([0]);
    File('${folder.path}/DSC1.JPG').writeAsBytesSync([0]);
    File('${folder.path}/DSC2.JPG').writeAsBytesSync([0]);
    config.updateSettings({
      'fields': {sourceField: folder.path},
    });
    final before = rawDeveloper;
    addTearDown(() => rawDeveloper = before);
    rawDeveloper = (path) async => null;
    expect(
      controller().sourceCountText,
      '2 photos (1 RAW) found. RAW + JPEG pair detected, RAW is used',
    );
    // RAW files alone are named so.
    File('${folder.path}/DSC2.JPG').deleteSync();
    File('${folder.path}/DSC1.JPG').deleteSync();
    expect(controller().sourceCountText, '1 RAW photo found');
    File('${folder.path}/DSC1.JPG').writeAsBytesSync([0]);
    File('${folder.path}/DSC2.JPG').writeAsBytesSync([0]);
    rawDeveloper = null;
    expect(
      controller().sourceCountText,
      '2 photos found. RAW + JPEG pair detected, JPEG is used',
    );
  });

  test('a RAW photo is developed while its date is read', () async {
    final folder = Directory.systemTemp.createTempSync('uwmedia_raw_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = '${folder.path}/DSC1.ARW';
    File(file).writeAsBytesSync([0]);
    final before = rawDeveloper;
    addTearDown(() => rawDeveloper = before);
    final asked = Completer<void>();
    rawDeveloper = (path) async {
      if (!asked.isCompleted) {
        asked.complete();
      }
      return null;
    };
    // The date is not there before the photo is being developed: read one
    // after the other, this would never end.
    engine.holdTags = asked.future;
    final c = controller();
    await c.setSourceFiles([file]).timeout(const Duration(seconds: 20));
    await c.refreshPreview().timeout(const Duration(seconds: 20));
    expect(asked.isCompleted, isTrue);
    expect(engine.read, contains('DSC1.ARW'));
  });

  test('the fields: kept under the Python names, restored, legacy', () {
    config.updateSettings({
      'fields': {
        sourceField: media,
        outputField: '/out',
        colorSwitchField: false,
        noOverwriteField: true,
        colorProfileField: 'vivid',
        offsetHoursField: 2,
        offsetSecondsField: -12.5,
        filenameFormatField: 'Date taken',
        overlaysField: [
          {'layout_path': '/gone.json', 'label': 'gone'},
        ],
      },
    });
    final c = controller();
    expect(c.sourceText, media);
    expect(c.outputText, '/out');
    expect(c.colorChecked, isFalse);
    expect(c.hwAccel, isTrue);
    expect(c.skipExisting, isTrue);
    expect(c.colorProfile, 'vivid');
    expect(c.offsetHours, 2);
    expect(c.offsetSeconds, -12.5);
    expect(c.filenameFormat, 'Date + time (20260905_143000)');
    expect(c.overlays, isEmpty);
    expect(c.sourceCountText, '1 video, 2 photos found');
    expect(
      c.offsetText,
      "+1 h 59 min 48 s added to every file's time before it is matched to "
      'the log',
    );

    c
      ..colorChecked = true
      ..skipExisting = false
      ..filenameFormat = c.filenameFormatList[1];
    expect(config.fields()[colorSwitchField], isTrue);
    expect(config.fields()[noOverwriteField], isFalse);
    expect(config.fields()[filenameFormatField], c.filenameFormatList[1]);
    c.dispose();
  });

  testWidgets('the preview shows the colour correction', (tester) async {
    await tester.runAsync(() async {
      Future<List<int>> firstPixel(ui.Image image) async {
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        return data!.buffer.asUint8List(0, 3);
      }

      final asked = <String>[];
      final c = controller(
        correct: (job) async {
          final (profile, image) = job;
          asked.add('${image.width}x${image.height}');
          return RgbImage(
            image.width,
            image.height,
            Uint8List.fromList([
              for (var i = 0; i < image.width * image.height; i++) ...[
                10,
                200,
                30,
              ],
            ]),
          );
        },
      );
      await c.setSource(media);
      expect(c.colorChecked, isTrue);
      expect(await firstPixel(c.previewImage!), [10, 200, 30]);
      final original = await firstPixel(c.originalImage!);
      expect(original, isNot([10, 200, 30]));

      // The same frame and profile: corrected once, however often drawn.
      final corrections = asked.length;
      await c.nudgeOffset(60);
      expect(asked, hasLength(corrections));

      // Switched off: the frame as it is.
      c.colorChecked = false;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await firstPixel(c.previewImage!), original);
      c.dispose();
    });
  });

  test('a pick from Photos is not kept, and forgets the source of before '
      '(owner on the Mac, 2026-12-19; spec §10.240)', () async {
    final c = controller(correct: (job) async => job.$2);
    await c.setSource(media);
    expect(config.fields()[sourceField], media);
    // The working folder of a Photos pick: for this session only, and the
    // next start opens with nothing chosen, not with the earlier source.
    final picked = Directory(p.join(tmp.path, 'uwmedia_picked_x'))
      ..createSync();
    await c.setSource(picked.path, remember: false);
    expect(c.sourceText, picked.path);
    expect(config.fields()[sourceField], '');
    expect(config.fields()[sourceFilesField], isEmpty);
    c.dispose();
  });

  test('the dives of all the files, and those with none', () async {
    // The matches only: the preview's colour correction (seconds a frame,
    // past the time limit on the Windows runner) left out.
    final c = controller(correct: (job) async => job.$2);
    await c.setSource(media);
    // No log read: nothing to say of the files, and only the preview's
    // is read.
    await pumpEventQueue();
    expect(c.diveMatches, isNull);
    expect(engine.read, ['Abyss.MP4']);
    expect(c.divesLoading, isFalse);

    // While the logs are read the page says so, and the matches wait
    // (spec §10.89: a phone shows the page before its kept logs are read).
    final reading = c.setLogs(logs);
    expect(c.divesLoading, isTrue);
    expect(c.diveMatchesPending, isTrue);
    await reading;
    expect(c.divesLoading, isFalse);
    await pumpEventQueue();
    // The matches name the dives without their samples (spec §10.132);
    // the previewed file's dive is read in full.
    expect(
      [for (final dive in c.diveMatches!.dives) (dive.path, dive.start)],
      [(c.matchedDive!.logPath, c.matchedDive!.startTime)],
    );
    expect((c.diveMatches!.files, c.diveMatches!.unmatched), (3, 0));
    expect(
      diveMatchText(c.diveMatches!),
      'Dive log: ${pyStrftime(dive.startTime, '%Y-%m-%d %H:%M')} (dive.fit)',
    );

    // A photo of the day before, and one with no date to be had: neither
    // has a dive. Only the files not read before are read.
    final before = dive.startTime.subtract(const Duration(days: 1));
    engine.tagsOf['Old.jpg'] = {
      'EXIF:DateTimeOriginal': pyStrftime(before, '%Y:%m:%d %H:%M:%S'),
    };
    engine.tagsOf['Blank.jpg'] = null;
    final picked = [clip, p.join(media, 'Old.jpg'), p.join(media, 'Blank.jpg')];
    for (final file in picked.skip(1)) {
      File(file).writeAsStringSync('x');
    }
    await c.setSourceFiles(picked);
    await pumpEventQueue();
    final matches = c.diveMatches!;
    expect((matches.files, matches.unmatched), (3, 2));
    expect(
      diveMatchText(matches),
      endsWith('(dive.fit). 2 of 3 files match no dive log.'),
    );

    // The clock offset moves every file: a day on, the old photo is in
    // the dive and the clip is not.
    await c.setOffsetHours(24);
    expect(c.diveMatches!.unmatched, 2);
    expect(c.matchedDive, isNull);
    c.dispose();
  });

  test('several photos: the arrows step through them, as for videos (owner, '
      '2026-12-19: in place of the slider; spec §10.229)', () async {
    final c = controller(correct: (job) async => job.$2);
    await c.setLogs(logs);
    final inDive = dive.startTime.add(const Duration(minutes: 2));
    final before = dive.startTime.subtract(const Duration(days: 1));
    engine.tagsOf['One.jpg'] = {
      'EXIF:DateTimeOriginal': pyStrftime(before, '%Y:%m:%d %H:%M:%S'),
    };
    engine.tagsOf['Two.jpg'] = {
      'EXIF:DateTimeOriginal': pyStrftime(inDive, '%Y:%m:%d %H:%M:%S'),
    };
    final photos = [p.join(media, 'One.jpg'), p.join(media, 'Two.jpg')];
    for (final file in photos) {
      File(file).writeAsStringSync('x');
    }
    await c.setSourceFiles(photos);
    await pumpEventQueue();
    // No slider: a photo has none.
    expect(c.scrubEnabled, isFalse);
    expect(c.stepsFiles, isTrue);
    expect(c.fileStepText, 'One.jpg · 1 of 2');
    expect(c.matchedDive, isNull);

    // The second photo: its own date, and so its dive.
    await c.stepFile(1);
    expect(c.fileStepText, 'Two.jpg · 2 of 2');
    expect(c.matchedDive, isNotNull);
    expect(c.matchTime, inDive);

    // It stays the one shown when the preview is read again.
    await c.refreshPreview();
    expect(c.fileStepText, 'Two.jpg · 2 of 2');

    // A video among them: it is stepped to as well, with its slider.
    await c.setSourceFiles([clip, ...photos]);
    await pumpEventQueue();
    expect(c.fileStepText, 'Two.jpg · 3 of 3');
    await c.stepFile(-2);
    expect(c.fileStepText, 'Abyss.MP4 · 1 of 3');
    expect(c.showsVideo, isTrue);
    expect(c.scrubEnabled, isTrue);
    c.dispose();
  });

  test('the profiles read again after Color Tuning: one deleted leaves the '
      'list, the choice going to the first (owner, 2026-12-18; spec '
      '§10.228)', () {
    final c = controller();
    final mine = {
      ...profiles,
      'reef': <String, Object?>{'cifval': 0.5},
    };
    c.profilesChanged(mine);
    expect(c.colorProfileList, contains('reef'));
    c.colorProfile = 'reef';
    expect(config.fields()[colorProfileField], 'reef');
    c.profilesChanged(profiles);
    expect(c.colorProfileList, isNot(contains('reef')));
    expect(c.colorProfile, c.colorProfileList.first);
    expect(config.fields()[colorProfileField], c.colorProfile);
    // A choice still there stays.
    c
      ..colorProfile = 'vivid'
      ..profilesChanged(mine);
    expect(c.colorProfile, 'vivid');
    c.dispose();
  });

  test('several videos: the preview steps from file to file, each with '
      'its own slider and dive (owner, 2026-12-18; spec §10.229)', () async {
    final c = controller(correct: (job) async => job.$2);
    await c.setLogs(logs);
    final reef = p.join(media, 'Reef.MP4');
    File(reef).writeAsStringSync('x');
    engine.tagsOf['Reef.MP4'] = {
      'QuickTime:CreateDate': pyStrftime(
        dive.startTime.subtract(const Duration(days: 1)),
        '%Y:%m:%d %H:%M:%S',
      ),
    };
    // One file: no steps.
    await c.setSourceFiles([clip]);
    await pumpEventQueue();
    expect(c.stepsFiles, isFalse);
    expect(c.fileStepText, '');

    await c.setSourceFiles([clip, reef]);
    await pumpEventQueue();
    expect(c.stepsFiles, isTrue);
    expect(c.fileStepText, 'Abyss.MP4 · 1 of 2');
    expect((c.canStepFileBack, c.canStepFileOn), (false, true));
    expect(c.videoName, 'Abyss.MP4');
    expect(c.matchedDive, isNotNull);

    await c.stepFile(1);
    expect(c.fileStepText, 'Reef.MP4 · 2 of 2');
    expect((c.canStepFileBack, c.canStepFileOn), (true, false));
    // The player and the line are the second video's.
    expect(c.showsVideo, isTrue);
    expect(c.videoName, 'Reef.MP4');
    expect(c.scrubEnabled, isTrue);
    expect(c.matchedDive, isNull);
    // Past the end: nothing.
    await c.stepFile(1);
    expect(c.videoName, 'Reef.MP4');
    // It stays the one shown when the preview is read again.
    await c.refreshPreview();
    expect(c.videoName, 'Reef.MP4');

    await c.stepFile(-1);
    expect(c.videoName, 'Abyss.MP4');
    expect(c.matchedDive, isNotNull);

    // Several photos are stepped through the same way.
    final photos = [p.join(media, 'Fish.jpg'), p.join(media, 'Crab.JPG')];
    await c.setSourceFiles(photos);
    await pumpEventQueue();
    expect(c.stepsFiles, isTrue);
    c.dispose();
  });

  test('the room the results take, and too little of it', () async {
    int? free = 500000000000;
    final asked = <String>[];
    final c = controller(
      correct: (job) async => job.$2,
      freeSpace: (dir) async {
        asked.add(dir);
        return free;
      },
    );
    final photos = [p.join(media, 'One.jpg'), p.join(media, 'Two.jpg')];
    for (final file in photos) {
      File(file).writeAsBytesSync(Uint8List(3000000));
    }
    await c.setSourceFiles(photos);
    await pumpEventQueue();
    // No output yet: nothing to say.
    expect(c.spaceText, '');

    // An output that is not there yet: the disk of the folder above it.
    c.setOutput(p.join(tmp.path, 'results', 'today'));
    await pumpEventQueue();
    expect(asked.last, tmp.path);
    expect(c.spaceText, 'About 7 MB needed, 500.0 GB free');
    expect(c.spaceShort, isFalse);

    // Without the colour correction the photos are copied.
    c.colorChecked = false;
    expect(c.spaceText, 'About 6 MB needed, 500.0 GB free');
    c.colorChecked = true;

    // Too little room, then a disk that does not tell.
    free = 2000000;
    c.setOutput(p.join(tmp.path, 'elsewhere'));
    await pumpEventQueue();
    expect(c.spaceText, 'About 7 MB needed, only 2 MB free on this disk');
    expect(c.spaceShort, isTrue);
    free = null;
    c.setOutput(p.join(tmp.path, 'results'));
    await pumpEventQueue();
    expect(c.spaceText, 'About 7 MB needed');
    expect(c.spaceShort, isFalse);
    c.dispose();
  });

  testWidgets('the preview: a frame, the dive, the offset, Set', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final c = controller();
      await c.setLogs(logs);
      await c.setSource(media);
      expect(c.scrubEnabled, isTrue);
      expect(c.scrubValue, 10);
      expect(c.scrubMaximum, 249);
      expect(c.scrubTimeText, '0:00:00');
      expect(engine.frames.single, 10 / 25);
      expect(c.viewWidth, 1920);
      expect(c.viewHeight, 1080);
      expect(c.previewImage, isNotNull);
      expect(c.matchedDive?.startTime, dive.startTime);
      final at = c.matchedWaypoint!.timestamp;
      expect(
        at.difference(dive.startTime).inSeconds,
        inInclusiveRange(120, 150),
      );
      expect(c.canSync, isTrue);

      // A minute on: a later sample.
      await c.nudgeOffset(60);
      expect(c.matchedWaypoint!.timestamp.isAfter(at), isTrue);
      await c.resetOffset();

      // The computer in this frame shows 4:00: the clip is two minutes
      // ahead of the file's time (it began at 2:00 into the dive).
      expect(await c.syncToDiveTime('4:00'), isTrue);
      expect(c.offsetSeconds, closeTo(120 - 0.4, 1e-6));
      expect(c.statusText, startsWith('Synced: this frame is dive time 4:00'));
      expect(await c.syncToDiveTime('soon'), isFalse);
      expect(c.statusText, "Not a dive time: 'soon' (use mm:ss)");

      await c.scrubTo(100);
      expect(engine.frames.last, 4.0);
      expect(c.scrubTimeText, '0:00:04');

      // Far from any dive: no match, the overlays drawn for a made-up
      // sample.
      await c.setOffsetHours(-12);
      expect(c.matchedDive, isNull);
      c.dispose();
    });
  });

  test('an overlay shows as much of its picture as chosen, and keeps it '
      '(spec §10.260)', () async {
    double opacityOf(String path) =>
        ((jsonDecode(File(path).readAsStringSync())
                    as Map<String, dynamic>)['hud_skin']
                as Map<String, dynamic>)['opacity']
            as double;
    final c = controller();
    c.picker
      ..selectBrand('garmin')
      ..selectComputer('mk3i')
      ..selectPage('main');
    expect(await c.addPickedOverlay(), isTrue);
    final path = c.overlays.single.layoutPath;
    final full = opacityOf(path);
    await c.setOverlayBackground(0, 0.5);
    expect(c.overlays.single.background, 0.5);
    expect(opacityOf(path), closeTo(full / 2, 1e-9));
    await c.setOverlayBackground(0, 0);
    expect(opacityOf(path), 0);
    // While the slider moves: drawn, not yet kept.
    c.previewOverlayBackground(0, 0.75);
    expect(c.overlays.single.background, 0.75);
    expect(opacityOf(path), closeTo(full * 0.75, 1e-9));
    await c.setOverlayBackground(0, 0);
    // The same page added again starts at it, as in the Overlay Generator.
    await c.setOverlayBackground(0, 0.4);
    expect(await c.addPickedOverlay(), isTrue);
    expect(c.overlays.last.background, 0.4);
    expect(opacityOf(c.overlays.last.layoutPath), closeTo(full * 0.4, 1e-9));
    await c.removeOverlayAt(1);
    await c.setOverlayBackground(0, 0);
    c.dispose();

    // Kept with the overlay; a copy made again from its page is faded
    // once more.
    var next = controller();
    expect(next.overlays.single.background, 0);
    next.dispose();
    File(path).deleteSync();
    next = controller();
    await next.overlaysRestored;
    expect(next.overlays.single.background, 0);
    expect(opacityOf(next.overlays.single.layoutPath), 0);
    next.dispose();
  });

  test('the overlays are kept though their working copies are swept '
      '(spec §10.156)', () async {
    final c = controller();
    c.picker
      ..selectBrand('garmin')
      ..selectComputer('mk3i')
      ..selectPage('main');
    expect(await c.addPickedOverlay(), isTrue);
    c.picker.selectBrand('generic');
    expect(await c.addPickedOverlay(), isTrue);
    c.overlays.first
      ..x = 0.25
      ..y = 0.5
      ..scale = 1.75;
    // Kept as a removal keeps the list.
    expect(await c.addPickedOverlay(), isTrue);
    await c.removeOverlayAt(2);
    final labels = [for (final overlay in c.overlays) overlay.label];
    final paths = [for (final overlay in c.overlays) overlay.layoutPath];
    final second = (
      x: c.overlays[1].x,
      y: c.overlays[1].y,
      s: c.overlays[1].scale,
    );
    final copy = File(paths.first).readAsStringSync();
    c.dispose();

    // The copies still there: the same files, at once.
    var next = controller();
    expect([for (final overlay in next.overlays) overlay.layoutPath], paths);
    next.dispose();

    // Swept (a day after their last change): made again from the
    // template pages, in their order, placed and sized as they were.
    void sweep() =>
        Directory(p.join(tmp.path, 'work')).deleteSync(recursive: true);
    sweep();
    next = controller();
    await next.overlaysRestored;
    expect([for (final overlay in next.overlays) overlay.label], labels);
    expect(next.overlays.first.layoutPath, isNot(paths.first));
    expect(File(next.overlays.first.layoutPath).readAsStringSync(), copy);
    expect(
      p.basename(next.overlays.first.layoutPath),
      'garmin_mk3i_main_single_tank.json',
    );
    expect(next.overlays.first.x, 0.25);
    expect(next.overlays.first.y, 0.5);
    expect(next.overlays.first.scale, 1.75);
    expect(next.overlays[1].x, second.x);
    expect(next.overlays[1].y, second.y);
    expect(next.overlays[1].scale, second.s);
    // The new copies are the ones kept.
    final kept = config.fields()[overlaysField] as List;
    expect(
      [for (final entry in kept) (entry as Map)['layout_path']],
      [for (final overlay in next.overlays) overlay.layoutPath],
    );
    next.dispose();

    // A list as 0.2.5 kept it (the copy's path, no template page): read
    // as it is while the copies are there, and made again from what the
    // copy's name tells when they are swept; a copy of no known page is
    // passed over.
    final old = [
      for (final entry in kept)
        {...entry as Map<String, dynamic>}..remove('choice'),
      {
        'layout_path': p.join(
          tmp.path,
          'work',
          'uwmedia_qt_color_overlay_x',
          'no_such_page.json',
        ),
        'label': 'gone',
        'x': 0.0,
        'y': 0.0,
        'scale': 1.0,
      },
    ];
    config.setField(overlaysField, old);
    next = controller();
    expect(
      [for (final overlay in next.overlays) overlay.layoutPath],
      [for (final entry in old.take(2)) entry['layout_path']],
    );
    next.dispose();
    sweep();
    next = controller();
    await next.overlaysRestored;
    expect([for (final overlay in next.overlays) overlay.label], labels);
    expect(File(next.overlays.first.layoutPath).readAsStringSync(), copy);
    expect(next.overlays.first.scale, 1.75);
    expect(next.overlays.first.x, 0.25);
    next.dispose();
  });

  testWidgets('an overlay: picked, placed, moved, resized, kept', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final c = controller();
      await c.setSource(media);
      expect(c.picker.brandChoices, containsPair('Garmin', 'garmin'));
      c.picker.reset();
      expect(c.picker.selectedBrand, isNotNull);
      c.picker.selectBrand('garmin');
      // Two Garmin computers in the bundled tree: the picker asks which.
      expect(c.picker.computerVisible, isTrue);
      c.picker
        ..selectComputer('mk3i')
        ..selectPage('main');
      expect(c.picker.variantChoices.values, contains('single_tank'));
      expect(c.picker.selectedVariant, 'single_tank');
      expect(await c.addPickedOverlay(), isTrue);
      final overlay = c.overlays.single;
      expect(overlay.label, startsWith('Garmin'));
      expect(
        p.basename(overlay.layoutPath),
        'garmin_mk3i_main_single_tank.json',
      );
      expect(File(overlay.layoutPath).existsSync(), isTrue);
      // The skin travels with the copy.
      final copied = jsonDecode(
        File(overlay.layoutPath).readAsStringSync(),
      ) as Map<String, dynamic>;
      final skin =
          (copied['hud_skin'] as Map<String, dynamic>)['path'] as String;
      expect(
        File(p.join(p.dirname(overlay.layoutPath), skin)).existsSync(),
        isTrue,
      );
      // Bottom left.
      final (x0, y0, x1, y1) = c.boxOf(overlay)!;
      expect(x0, 0);
      expect(y1, closeTo(1080, 1));
      expect(engine.drawn.last, hasLength(1));

      // Click inside: selected and moved by a tenth of the frame.
      c.pressAt(x0 + 10.0, y0 + 10.0, 16);
      expect(c.selectedOverlay, same(overlay));
      final drawnBefore = engine.drawn.length;
      c.dragTo(x0 + 10.0 + 192, y0 + 10.0 - 108);
      expect(overlay.x, closeTo(0.1, 1e-9));
      expect(overlay.y, closeTo(y0 / 1080 - 0.1, 1e-9));
      // Drawn again while it is dragged, not only when let go: the box
      // and the overlay go together.
      await pumpEventQueue();
      expect(engine.drawn.length, greaterThan(drawnBefore));
      await c.release();

      // It started at the watch's own size beside the other computers
      // (spec §10.100): 62 mm where a Perdix's 81 mm are a quarter of the
      // frame, on a picture 692 wide drawn at the template's 0.5.
      final start = overlay.scale;
      expect(start, closeTo(62 * 0.25 / 81 * 1920 / (692 * 0.5), 1e-9));

      // The bottom-right handle: twice as far from the top left.
      final box = c.boxOf(overlay)!;
      c.pressAt(box.$3.toDouble(), box.$4.toDouble(), 16);
      c.dragTo(
        box.$1 + 2.0 * (box.$3 - box.$1),
        box.$2 + 2.0 * (box.$4 - box.$2),
      );
      expect(overlay.scale, closeTo(2 * start, 0.01));
      expect(overlay.x, closeTo(box.$1 / 1920, 1e-9));
      await c.release();

      // Kept and restored by the next page.
      final next = controller();
      expect(next.overlays.single.layoutPath, overlay.layoutPath);
      expect(next.overlays.single.scale, closeTo(2 * start, 0.01));

      // "Add Overlay" opens on the page added last, in the next page too
      // (spec §10.62); what is no longer there gives way to the first.
      final added = Map<String, String>.of(c.picker.choice);
      expect(added['brand'], 'garmin');
      c.picker.reset();
      c.openPicker();
      expect(c.picker.choice, added);
      next.openPicker();
      expect(next.picker.choice, added);
      next.picker.restore({...added, 'variant': 'gone'});
      expect(next.picker.selectedPage, added['page']);
      expect(next.picker.selectedVariant, 'single_tank');
      next.picker.restore({...added, 'brand': 'gone'});
      expect(next.picker.selectedBrand, next.picker.brandChoices.values.first);
      next.picker.restore('nothing kept');
      expect(next.picker.selectedBrand, next.picker.brandChoices.values.first);

      // A click outside every overlay clears the selection.
      c.pressAt(1900, 10, 16);
      expect(c.selectedOverlay, isNull);
      await c.removeOverlayAt(0);
      expect(c.overlays, isEmpty);
      c.dispose();
      next.dispose();
    });
  });

  testWidgets('a subject to follow: with one video, on a stage of its own', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final c = controller(correct: (job) async => job.$2);
      // Several files: no subject.
      await c.setSource(media);
      expect(c.canFollowSubject, isFalse);
      expect(await c.openSubjectStage(), isNull);

      await c.setSource(clip);
      expect(c.canFollowSubject, isTrue);
      expect(c.subjectBox, isNull);
      final stage = (await c.openSubjectStage())!;
      // The video's own shape and length. Nothing follows by itself
      // here, so the window is placed by hand from the first frame: the
      // stage opens at the start, not where the preview stands (owner,
      // 2026-12-17). With a tracker it opens where the preview does (the
      // test of the stage opened while the preview plays).
      expect((stage.width, stage.height), (1280, 720));
      expect(stage.fps, 25);
      expect(stage.seconds, 10);
      expect(c.scrubSeconds, 10 / 25);
      expect(stage.position, 0);
      // The fake engine has no player: a frame at a time.
      expect(stage.player, isNull);
      engine.frames.clear();
      await stage.seek(2);
      expect(engine.frames.single, 2);
      expect(stage.image, isNotNull);
      // Corrected as the page is set, and plain with the correction off.
      expect((stage.image!.width, stage.image!.height), (1280, 720));

      stage.setBox(const ui.Rect.fromLTRB(0.25, 0.25, 0.5, 0.75));
      c.closeSubjectStage(stage);
      expect(c.subjectBox, const ui.Rect.fromLTRB(0.25, 0.25, 0.5, 0.75));
      expect(c.subjectAt, 2);

      // Opened again: the box is there. Cleared: gone from the page too.
      final again = (await c.openSubjectStage())!;
      expect(again.box, c.subjectBox);
      expect(again.boxAt, 2);
      again.setBox(null);
      c.closeSubjectStage(again);
      expect(c.subjectBox, isNull);

      // A part cut, its end last: the preview stands at the part's end,
      // and the stage opens at its start (owner on the Mac, 2026-12-02:
      // nothing comes after the end to follow the subject through).
      c.setPart(3, 10);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      c.setPart(3, 8);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.scrubSeconds, closeTo(8, 0.05));
      final cut = (await c.openSubjectStage())!;
      expect(cut.position, 3);
      expect((cut.partStart, cut.partEnd), (3, 8));
      c.closeSubjectStage(cut, keep: false);
      // Inside the part too, placed by hand: at the part's start.
      await c.scrubToSeconds(5);
      final inside = (await c.openSubjectStage())!;
      expect(inside.position, 3);
      c.closeSubjectStage(inside, keep: false);
      c.clearPart();
      expect(c.subjectAt, isNull);

      // A window and keyframes set on the stage: the page takes the
      // window, and the run's output size carries its way (spec §10.122).
      expect(c.outputSizeChoice, isNull);
      final moved = (await c.openSubjectStage())!
        ..setShape(ShareShape.squareCropped);
      await moved.seek(1);
      moved
        ..addKeyframe()
        ..setSmoothness(0.25);
      await moved.seek(5);
      moved.moveWindow(0.2, 0);
      expect(moved.track.keyframes, hasLength(2));
      c.closeSubjectStage(moved);
      expect(c.pictureShape, ShareShape.squareCropped);
      expect(c.subjectTrack.keyframes, hasLength(2));
      final size = c.outputSizeChoice!;
      expect(size.track, c.subjectTrack);
      expect(size.smoothness, 0.25);
      final motion = size.motionFor(1280, 720)!;
      expect((motion.width, motion.height, motion.roomX), (720, 720, 560));
      expect(motion.cornerAt(0).$1, closeTo(280, 1));
      expect(motion.cornerAt(9).$1, greaterThan(400));

      // The run itself is handed the way (FIX1: it was asked for after
      // the run had begun, when no subject can be chosen, and the window
      // stood still in the video written).
      c.setOutput('/out');
      await c.startOrStop();
      expect(engine.ran!.outputSize!.track, c.subjectTrack);
      expect(engine.ran!.outputSize!.smoothness, 0.25);
      expect(engine.ran!.outputSize!.motionFor(1280, 720), isNotNull);

      // Keyframes all in one place, or cleared: a window that stands
      // still, as before.
      final cleared = (await c.openSubjectStage())!;
      expect(cleared.track.keyframes, hasLength(2));
      cleared.clearKeyframes();
      c.closeSubjectStage(cleared);
      expect(c.outputSizeChoice!.track, isNull);
      expect(c.outputSizeChoice!.motionFor(1280, 720), isNull);
      c.dispose();
    });
  });

  testWidgets('a subject followed: the preview has the window where its way '
      'has it at the frame shown (spec §10.122 (f))', (tester) async {
    await tester.runAsync(() async {
      engine.ramp = true;
      final c = controller(correct: (job) async => job.$2);
      await c.setSource(clip);
      // A square window, in the middle at one second and further right
      // at five.
      final stage = (await c.openSubjectStage())!
        ..setShape(ShareShape.squareCropped);
      await stage.seek(1);
      stage.addKeyframe();
      await stage.seek(5);
      stage.moveWindow(0.2, 0);
      c.closeSubjectStage(stage);
      expect(c.subjectTrack.moves, isTrue);

      // The left edge of what is shown, against the window's at
      // [seconds] of its way: the room it has (a square of 720 in 1280)
      // times its place then, as the run cuts it.
      double want(double seconds) {
        final (at, _) = c.subjectTrack.placeAt(
          seconds,
          smoothness: subjectSmoothness,
        )!;
        return (1 - 720 / 1280) * at;
      }

      Future<double> shown() async {
        final copy = c.previewImage!.clone();
        try {
          return await _leftOf(copy);
        } finally {
          copy.dispose();
        }
      }

      Future<void> shows(double wanted) async {
        var got = double.nan;
        for (var i = 0; i < 300; i++) {
          got = await shown();
          if ((got - wanted).abs() < 0.01) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(got, closeTo(wanted, 0.01));
      }

      expect(want(5) - want(1), closeTo(0.2, 0.001));
      // "Done" leaves the page where the stage stood: the window is
      // where the subject is there, not where it rests.
      await shows(want(5));
      expect(c.scrubSeconds, closeTo(5, 0.02));
      // The slider moved: the window moves along its way.
      await c.scrubToSeconds(1);
      await shows(want(1));
      await c.scrubToSeconds(3);
      expect(want(3), greaterThan(want(1) + 0.05));
      await shows(want(3));
      // What the run is given is the same way.
      expect(c.outputSizeChoice!.track, c.subjectTrack);

      // Played on the page: each frame cut where the window is at its
      // time. (Without the correction: a frame played is corrected by
      // its own analysis, which here would change the red that says
      // where it was cut.)
      c.colorChecked = false;
      await c.scrubToSeconds(1);
      final going = c.play();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(c.playing, isTrue);
      final at = c.scrubSeconds;
      final got = await shown();
      expect(at, greaterThan(1.5));
      expect(got, closeTo(want(at), 0.015));
      expect(got, greaterThan(want(1) + 0.005));
      await c.pausePlay();
      await going;
      await shows(want(c.scrubSeconds));

      // The zoom changed on the page: shown again, still on its way.
      await c.scrubToSeconds(5);
      await shows(want(5));

      // "Stop following": the whole picture again.
      c.stopFollowingSubject();
      await shows(0);
      c.dispose();
    });
  });

  testWidgets('one place set on the stage: the window stands there, as '
      'shown and as written (spec §10.155)', (tester) async {
    await tester.runAsync(() async {
      engine.ramp = true;
      final c = controller(correct: (job) async => job.$2);
      await c.setSource(clip);
      final stage = (await c.openSubjectStage())!
        ..setShape(ShareShape.squareCropped);
      await stage.seek(2);
      // Right of the middle, as a keyframe: the step that places the
      // window where nothing follows.
      stage.centreWindowOn(0.7, 0.5, keyframe: true);
      expect(stage.track.keyframes, hasLength(1));
      c.closeSubjectStage(stage);
      final place = c.subjectTrack.keyframes.single;
      expect(place.at, greaterThan(0.9));
      expect(c.subjectTrack.moves, isFalse);
      // Where the window rests is as it was.
      expect(c.cropAt, 0.5);

      // Written there: a window that stands still, in the keyframe's
      // place.
      final size = c.outputSizeChoice!;
      expect(size.track, isNull);
      expect(size.motionFor(1280, 720), isNull);
      expect(size.pictureCut.at, place.at);
      expect(size.pictureCut.cropOf(1280, 720)!.x, (560 * place.at).round());
      c.outputSize = whatsAppSizeLabel;
      expect(c.outputSizeChoice!.share!.cropAt, place.at);
      expect(c.outputSizeChoice!.track, isNull);

      // Shown there, wherever the video stands.
      final want = (1 - 720 / 1280) * place.at;
      Future<void> shows() async {
        var got = double.nan;
        for (var i = 0; i < 300; i++) {
          final copy = c.previewImage!.clone();
          got = await _leftOf(copy);
          copy.dispose();
          if ((got - want).abs() < 0.01) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(got, closeTo(want, 0.01));
      }

      await shows();
      await c.scrubToSeconds(8);
      await shows();
      c.dispose();
    });
  });

  testWidgets('a drag on the page while the window has a way: the whole '
      'way moves (spec §10.165)', (tester) async {
    await tester.runAsync(() async {
      final c = controller(
        correct: (job) async => job.$2,
        tracker: _JumpTracker(),
      );
      await c.setSource(clip);
      final stage = (await c.openSubjectStage())!
        ..setShape(ShareShape.squareCropped);
      await stage.seek(2);
      stage.setBox(const ui.Rect.fromLTRB(0.4, 0.4, 0.5, 0.6));
      await stage.follow();
      c.closeSubjectStage(stage);
      final made = c.subjectTrack;
      expect(made.keyframes, isNotEmpty);
      final rest = c.cropAt;

      // The middle of each keyframe's window, as a share of the width.
      List<double> middles(CropTrack track) {
        final crop = shapeCrop(ShareShape.squareCropped, 1280, 720)!;
        final w = crop.width / 1280;
        return [for (final k in track.keyframes) w / 2 + k.at * (1 - w)];
      }

      final before = middles(made);
      // The picture dragged a tenth of the preview to the right: the
      // window goes left by a tenth of its own width, at every place.
      c.panCrop(0.1, 0);
      final by = 0.1 * 720 / 1280;
      final after = middles(c.subjectTrack);
      expect(after, hasLength(before.length));
      for (var i = 0; i < before.length; i++) {
        expect(
          after[i],
          closeTo(math.max(before[i] - by, 720 / 1280 / 2), 1e-9),
        );
      }
      expect(after, isNot(before));
      // Where the window rests is not what was dragged.
      expect(c.cropAt, rest);
      // The run is given the way as moved, and so is the stage; taken
      // back from the stage it is the way itself.
      expect(c.outputSizeChoice!.track, c.subjectTrack);
      final again = (await c.openSubjectStage())!;
      expect(middles(again.track), after);
      c.closeSubjectStage(again);
      expect(middles(c.subjectTrack), after);
      // Dragged back: no further than it came.
      c.panCrop(-0.1, 0);
      expect(middles(c.subjectTrack), isNot(after));
    });
  });

  testWidgets('several parts of a video: added, split, removed, each with '
      'its own following (spec §10.167)', (tester) async {
    await tester.runAsync(() async {
      final c = controller(
        correct: (job) async => job.$2,
        tracker: _JumpTracker(),
        partsJoined: true,
      );
      await c.setSource(clip);
      expect(c.videoSeconds, 10);
      expect(c.partList, isEmpty);
      expect(c.partIndex, isNull);
      expect(c.partsText, 'The whole video, 0:10');
      expect(c.canSplitHere, isFalse);
      expect(c.canRemovePart, isFalse);

      // The first part, at the mark: five seconds from there.
      await c.scrubToSeconds(1);
      expect(c.canAddPartHere, isTrue);
      c.addPartHere();
      expect(c.partList, [(start: 1.0, end: 6.0)]);
      expect(c.partIndex, 0);
      expect(c.partsText, '1 part, 0:05 of 0:10');
      c.setPart(1, 3);
      await pumpEventQueue();

      // A subject followed in it, with a square window.
      final stage = (await c.openSubjectStage())!
        ..setShape(ShareShape.squareCropped);
      await stage.seek(2);
      stage.setBox(const ui.Rect.fromLTRB(0.4, 0.4, 0.5, 0.6));
      await stage.follow();
      c.closeSubjectStage(stage);
      await pumpEventQueue();
      final firstWay = c.subjectTrack;
      expect(firstWay.moves, isTrue);
      expect(c.partFollowed(0), isTrue);

      // On the Color page the mark stays in the part; on the Video page
      // it goes anywhere.
      await c.scrubToSeconds(8);
      expect(c.scrubSeconds, closeTo(3, 0.05));
      expect(c.canAddPartHere, isFalse, reason: 'the mark is in a part');
      c.markFree = true;
      await c.scrubToSeconds(8);
      expect(c.scrubSeconds, closeTo(8, 0.05));

      // A second part there: to the video's end, not followed, and the
      // one chosen.
      expect(c.canAddPartHere, isTrue);
      c.addPartHere();
      await pumpEventQueue();
      expect(c.partList, [(start: 1.0, end: 3.0), (start: 8.0, end: 10.0)]);
      expect(c.partIndex, 1);
      expect(c.partsText, '2 parts, 0:04 of 0:10');
      expect(c.subjectTrack.isEmpty, isTrue);
      expect(c.partFollowed(0), isTrue);
      expect(c.partFollowed(1), isFalse);
      // Its window rests where it is put, the first part's stays.
      c.setCrop(at: 0.9);
      await pumpEventQueue();

      // An end of a part does not go into its neighbour.
      c.setPart(2, 10);
      expect(c.part, (start: 3.0, end: 10.0));
      c.setPart(8, 10);
      expect(c.canNudgePart(start: true, seconds: -6), isTrue);
      c.nudgePart(start: true, seconds: -6);
      expect(c.part.start, 3.0);
      c.setPart(8, 10);
      await pumpEventQueue();

      // The mark taken into the first part chooses it, with its
      // following; back in the second, the second's window.
      await c.scrubToSeconds(2);
      expect(c.partIndex, 0);
      expect(c.subjectTrack.keyframes, firstWay.keyframes);
      await c.scrubToSeconds(9);
      expect(c.partIndex, 1);
      expect(c.subjectTrack.isEmpty, isTrue);
      expect(c.cropAt, 0.9);
      // Between the parts nothing changes.
      await c.scrubToSeconds(5);
      expect(c.partIndex, 1);

      // The run is given both, each with its own way: the first the way
      // followed, the second standing where its window rests.
      c.partJoin = PartJoin.fade;
      c.setOutput('/out');
      await c.startOrStop();
      final ran = engine.ran!.parts.values.single;
      expect(ran.join, PartJoin.fade);
      expect(
        [for (final part in ran.parts) part.clip],
        [(start: 1.0, end: 3.0), (start: 8.0, end: 10.0)],
      );
      expect(ran.parts[0].track!.keyframes, firstWay.keyframes);
      expect(ran.parts[1].track!.moves, isFalse);
      expect(ran.parts[1].track!.keyframes.single.at, 0.9);
      // Each part with the smoothness its own following was given.
      expect(ran.parts[0].smoothness, subjectSmoothness);
      await pumpEventQueue();

      // The window made smaller while the second part is the one chosen:
      // the shape and the size are the video's, so the first part's
      // followed places are made again for it too (spec §10.171).
      expect(c.partIndex, 1);
      c.setCrop(size: 0.6);
      await pumpEventQueue();
      await c.startOrStop();
      final resized = engine.ran!.parts.values.single;
      expect(resized.parts[0].track!.moves, isTrue);
      expect(
        resized.parts[0].track!.keyframes,
        isNot(firstWay.keyframes),
        reason: 'the first part still has the way made for the larger window',
      );
      await c.scrubToSeconds(2);
      expect(c.partIndex, 0);
      expect(c.subjectTrack.keyframes, resized.parts[0].track!.keyframes);
      await c.scrubToSeconds(9);
      await pumpEventQueue();

      // A split at the mark: two parts, the one from the mark on chosen.
      c.choosePart(1);
      c.setPart(5, 10);
      await pumpEventQueue();
      await c.scrubToSeconds(5.5);
      expect(c.canSplitHere, isFalse, reason: 'half a second from the start');
      await c.scrubToSeconds(7);
      expect(c.canSplitHere, isTrue);
      c.splitHere();
      expect(c.partList, [
        (start: 1.0, end: 3.0),
        (start: 5.0, end: 7.0),
        (start: 7.0, end: 10.0),
      ]);
      expect(c.partIndex, 2);
      // Seven seconds of parts, less half a second at each of two fades.
      expect(c.partsText, '3 parts, 0:06 of 0:10');
      c.partJoin = PartJoin.cut;
      expect(c.partsText, '3 parts, 0:07 of 0:10');

      // The part chosen removed: the one before it is chosen.
      c.removePart();
      await pumpEventQueue();
      expect(c.partList, [(start: 1.0, end: 3.0), (start: 5.0, end: 7.0)]);
      expect(c.partIndex, 1);
      c.choosePart(0);
      await pumpEventQueue();
      expect(c.partIndex, 0);
      expect(c.scrubSeconds, closeTo(1, 0.05));
      expect(c.subjectTrack.keyframes, resized.parts[0].track!.keyframes);
      c.removePart();
      await pumpEventQueue();
      expect(c.partList, [(start: 5.0, end: 7.0)]);
      // The last one removed: the whole video again.
      c.removePart();
      expect(c.partList, isEmpty);
      expect(c.trimmed, isFalse);

      // Back on the Color page the mark is inside the part again.
      c
        ..addPartHere()
        ..setPart(1, 3);
      await pumpEventQueue();
      await c.scrubToSeconds(8);
      c.markFree = false;
      await pumpEventQueue();
      expect(c.scrubSeconds, closeTo(3, 0.05));
    });
  });

  testWidgets('an engine that joins with a cut only (Android): no fade', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final c = ColorController(
        config: config,
        gate: gate,
        home: '/Users/diver',
        engine: () async => engine,
        profiles: profiles,
        templates: TemplateTree(
          bundled: DiskTemplateFolder('assets/overlays/templates'),
        ),
        tempDir: (prefix) => (Directory(
          p.join(tmp.path, 'work'),
        )..createSync()).createTempSync(prefix),
        correct: (job) async => job.$2,
        partsJoined: true,
        partsFaded: false,
        clock: () => 0,
        now: () => naive(2026, 1, 1),
      );
      await c.setSource(clip);
      c.markFree = true;
      await c.scrubToSeconds(1);
      c
        ..addPartHere()
        ..setPart(1, 3);
      await pumpEventQueue();
      await c.scrubToSeconds(8);
      expect(c.canAddPartHere, isTrue);
      c.addPartHere();
      expect(c.partList, hasLength(2));
      c.partJoin = PartJoin.fade;
      expect(c.partJoin, PartJoin.cut);
      c.setOutput('/out');
      await c.startOrStop();
      expect(engine.ran!.parts.values.single.join, PartJoin.cut);
    });
  });

  testWidgets('a system that does not join parts: one part only', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final c = controller(correct: (job) async => job.$2);
      await c.setSource(clip);
      c.markFree = true;
      await c.scrubToSeconds(1);
      expect(c.canAddPartHere, isTrue);
      c
        ..addPartHere()
        ..setPart(1, 4);
      await pumpEventQueue();
      await c.scrubToSeconds(8);
      expect(c.canAddPartHere, isFalse);
      await c.scrubToSeconds(2.5);
      expect(c.canSplitHere, isFalse);
      expect(c.partList, [(start: 1.0, end: 4.0)]);
    });
  });

  testWidgets('the zoom or the shape changed on the page: the followed '
      'keyframes are made again (spec §10.123 (c))', (tester) async {
    await tester.runAsync(() async {
      final c = controller(
        correct: (job) async => job.$2,
        tracker: _JumpTracker(),
      );
      await c.setSource(clip);
      final stage = (await c.openSubjectStage())!
        ..setShape(ShareShape.squareCropped);
      await stage.seek(2);
      stage.setBox(const ui.Rect.fromLTRB(0.2, 0.4, 0.3, 0.6));
      await stage.follow();
      // One by hand, before what was followed.
      await stage.seek(1);
      stage.addKeyframe();
      final boxes = stage.followed.boxes;
      c.closeSubjectStage(stage);
      final before = c.subjectTrack;
      // Taken as the stage had them.
      expect(before.keyframes, stage.track.keyframes);
      final byHand = before.keyframes.where((k) => k.byHand).toList();
      expect(byHand, hasLength(1));

      // The followed keyframes for a window of [shape] and [size].
      List<CropKeyframe> followedFor(ShareShape shape, double size) {
        final crop = shapeCrop(shape, 1280, 720, size: size)!;
        return followedKeyframes(
          boxes,
          windowWidth: crop.width / 1280,
          windowHeight: crop.height / 720,
        );
      }

      List<CropKeyframe> followedNow() =>
          c.subjectTrack.keyframes.where((k) => !k.byHand).toList();
      expect(followedNow(), followedFor(ShareShape.squareCropped, 1));

      // Zoomed in on the page: a smaller window has more room, and the
      // same place in it is no longer on the subject.
      c.zoomCrop(1.25);
      expect(c.cropSize, closeTo(0.8, 1e-9));
      expect(followedNow(), followedFor(ShareShape.squareCropped, c.cropSize));
      expect(followedNow(), isNot(before.keyframes.where((k) => !k.byHand)));
      // The one set by hand is on the spot of the picture it was on
      // (spec §10.163): its window's middle for a window of [shape] and
      // [size].
      (double, double) middle(CropKeyframe k, ShareShape shape, double size) {
        final crop = shapeCrop(shape, 1280, 720, size: size)!;
        final (w, h) = (crop.width / 1280, crop.height / 720);
        return (w / 2 + k.at * (1 - w), h / 2 + k.atY * (1 - h));
      }

      final (spotX, spotY) = middle(byHand.single, ShareShape.squareCropped, 1);
      final zoomed = c.subjectTrack.keyframes.where((k) => k.byHand).single;
      final (zoomedX, zoomedY) = middle(
        zoomed,
        ShareShape.squareCropped,
        c.cropSize,
      );
      expect(zoomedX, closeTo(spotX, 1e-9));
      // The largest square had no room up and down: its middle.
      expect(spotY, 0.5);
      expect(zoomedY, closeTo(0.5, 1e-9));
      // The run is given them.
      expect(c.outputSizeChoice!.track, c.subjectTrack);
      // As the stage makes them for that window.
      final again = (await c.openSubjectStage())!;
      final taken = again.track.keyframes;
      again.setWindowSize(again.windowSize);
      expect(again.track.keyframes, taken);
      c.closeSubjectStage(again);
      expect(c.subjectTrack.keyframes, taken);

      // Moved only: nothing is made again.
      final same = c.subjectTrack;
      c.setCrop(at: 0.3);
      expect(identical(c.subjectTrack, same), isTrue);

      // Another shape: the largest window of it, and its keyframes.
      c.pictureShape = ShareShape.portraitCropped;
      expect(followedNow(), followedFor(ShareShape.portraitCropped, 1));
      final upright = c.subjectTrack.keyframes.where((k) => k.byHand).single;
      expect(
        middle(upright, ShareShape.portraitCropped, 1).$1,
        closeTo(spotX, 1e-9),
      );
      c.dispose();
    });
  });

  testWidgets('the tab Edit coming or going: a video that plays plays on, '
      'and stops outside the part (owner, 2026-12-25; spec §10.226 (c))', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final c = controller(correct: (job) async => job.$2);
      await c.setSource(clip);
      c.markFree = true;
      await c.scrubToSeconds(1);
      c
        ..addPartHere()
        ..setPart(1, 6);
      await pumpEventQueue();
      c.markFree = false;
      await c.scrubToSeconds(1.2);

      // Into Edit: on from the frame shown, the mark free.
      final going = c.play();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(c.playing, isTrue);
      final before = c.scrubValue;
      final into = c.switchMarkFree(true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(c.markFree, isTrue);
      expect(c.playing, isTrue);
      expect(c.scrubValue, greaterThanOrEqualTo(before));
      await going;

      // Out of it inside the part: on, the mark held to the part.
      final out = c.switchMarkFree(false);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(c.markFree, isFalse);
      expect(c.playing, isTrue);
      await into;
      await c.pausePlay();
      await out;

      // Out of it outside the part: stopped, the mark back in the part.
      c.markFree = true;
      await c.scrubToSeconds(8);
      final outside = c.play();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(c.playing, isTrue);
      await c.switchMarkFree(false);
      await outside;
      expect(c.playing, isFalse);
      expect(c.scrubSeconds, closeTo(6, 0.05));
      c.dispose();
    });
  });

  testWidgets('the stage opened while the preview plays: the playing '
      'stops', (tester) async {
    await tester.runAsync(() async {
      // With a tracker: the subject is marked where the user is.
      final c = controller(
        correct: (job) async => job.$2,
        tracker: _JumpTracker(),
      );
      await c.setSource(clip);
      final going = c.play();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(c.playing, isTrue);
      final stage = (await c.openSubjectStage())!;
      expect(c.playing, isFalse);
      await going;
      // Nothing more is read for the page while the stage is open.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final read = engine.frames.length;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(engine.frames.length, read);
      // It stands where the playing stopped.
      expect(stage.position, closeTo(c.scrubSeconds, 1e-9));
      c
        ..closeSubjectStage(stage, keep: false)
        ..dispose();
    });
  });

  testWidgets('the doubtful places found right are kept with what was '
      'followed', (tester) async {
    await tester.runAsync(() async {
      final c = controller(
        correct: (job) async => job.$2,
        tracker: _JumpTracker(),
      );
      await c.setSource(clip);
      final stage = (await c.openSubjectStage())!
        ..setShape(ShareShape.squareCropped);
      await stage.seek(2);
      stage.setBox(const ui.Rect.fromLTRB(0.2, 0.4, 0.3, 0.6));
      await stage.follow();
      expect(stage.followed.doubtful, hasLength(2));
      expect(stage.right, isEmpty);
      stage.setRight(1, right: true);
      expect(stage.right, {stage.followed.doubtful[1]});
      final doubtful = stage.followed.doubtful;
      c.closeSubjectStage(stage);

      // Opened again: still found right. Cancelled: what was ticked
      // there is not taken.
      final again = (await c.openSubjectStage())!;
      expect(again.followed.doubtful, doubtful);
      expect((again.isRight(0), again.isRight(1)), (false, true));
      again.setRight(0, right: true);
      c.closeSubjectStage(again, keep: false);
      final third = (await c.openSubjectStage())!;
      expect((third.isRight(0), third.isRight(1)), (false, true));
      c.closeSubjectStage(third);

      // "Stop following" drops them with the rest.
      c.stopFollowingSubject();
      final fresh = (await c.openSubjectStage())!;
      expect(fresh.followed.isEmpty, isTrue);
      expect(fresh.right, isEmpty);
      c
        ..closeSubjectStage(fresh, keep: false)
        ..dispose();
    });
  });

  testWidgets('Auto and a video: shown as the run writes it, with punchy', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final asked = <ColorProfile>[];
      final c = controller(
        correct: (job) async {
          asked.add(job.$1);
          return job.$2;
        },
      );
      await c.setSource(clip);
      c.colorProfile = autoProfileName;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(c.autoColor, isTrue);
      // A video takes the profile Auto starts from (spec §10.119 (b)):
      // the preview is corrected with it, and says so.
      expect(c.autoColorSummary, 'a video is corrected with punchy');
      // Sharpened as the video will be (Normal: not at all), not by the
      // profile's photo sharpness (spec §10.273).
      final punchy = ColorProfile.fromMap({
        ...profiles[autoBaseProfileName]!.cast<String, dynamic>(),
        'sharpness': 0.0,
      });
      expect(asked.last.toMap(), punchy.toMap());
      c.dispose();
    });
  });

  testWidgets('the preview plays: the slider goes along, and it stops', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final c = controller(correct: (job) async => job.$2);
      // No video, nothing to play.
      expect(c.canPlay, isFalse);
      await c.play();
      expect(c.playing, isFalse);

      await c.setSource(clip);
      expect(c.canPlay, isTrue);
      expect(c.scrubValue, 10);
      engine.frames.clear();
      final going = c.play();
      expect(c.playing, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(c.playing, isTrue);
      // The engine here has no player: frames asked for as the clock
      // goes, from where the slider stood, the slider following. (A
      // test corrects without the graphics card, so the frames are few.)
      expect(engine.frames.first, 10 / 25);
      expect(engine.frames.length, greaterThan(2));
      expect(c.scrubValue, greaterThan(12));
      expect(c.previewImage, isNotNull);
      final reached = c.scrubValue;

      // Pause: the still frame of where it stopped.
      await c.pausePlay();
      await going;
      expect(c.playing, isFalse);
      expect(c.scrubValue, reached);
      expect(engine.frames.last, reached / 25);

      // Near the end it plays to the end and stops by itself.
      await c.scrubTo(244);
      await c.play();
      expect(c.playing, isFalse);
      expect(c.scrubValue, greaterThanOrEqualTo(244));

      // At the end it starts over; the slider moved stops it.
      await c.scrubTo(249);
      engine.frames.clear();
      final again = c.play();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(engine.frames.first, 0);
      await c.scrubTo(100);
      await again;
      expect(c.playing, isFalse);
      expect(c.scrubValue, 100);

      // Another source stops it too.
      final third = c.play();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await c.setSource(media);
      await third;
      expect(c.playing, isFalse);
      c.dispose();
    });
  });

  test('a player that gives no frames (Android with an HDR video): a '
      'frame at a time then, asked for only then (spec §10.214)', () async {
    final frame = RgbImage(2, 2, Uint8List(12));
    var grabbed = 0;
    Stream<(double, RgbImage)> slow() async* {
      grabbed++;
      yield (5.0, frame);
    }

    // The player has frames: its own, and the other way is not started.
    expect(
      await playedOrGrabbed(
        Stream.fromIterable([(1.0, frame), (2.0, frame)]),
        slow,
      ).map((f) => f.$1).toList(),
      [1.0, 2.0],
    );
    expect(grabbed, 0);
    // It has none: the frames asked for one at a time.
    expect(
      await playedOrGrabbed(
        const Stream.empty(),
        slow,
      ).map((f) => f.$1).toList(),
      [5.0],
    );
    expect(grabbed, 1);
  });

  test('frames asked for as the clock goes, at twice the speed: twice as '
      'far on (spec §10.189)', () async {
    final asked = <double>[];
    await for (final _ in grabbedFrames(
      (seconds, width, height) async {
        asked.add(seconds);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return RgbImage(2, 2, Uint8List(12));
      },
      from: 1,
      until: 1.5,
      fps: 100,
      width: 2,
      height: 2,
      live: () => asked.length < 2,
      speed: 2,
    )) {}
    // The first frame took 50 ms or more: the next is 0.1 s on or more.
    expect(asked.first, 1);
    expect(asked[1], greaterThanOrEqualTo(1.1));
  });

  group('a change of the speed while playing (spec §10.221)', () {
    late List<String> did;
    // A reading from [from] at [speed]: a frame each 0.1 s of video, the
    // first after [wait] (ffmpeg started anew), each later one at once.
    Stream<(double, RgbImage)> Function(double, double) reader(
      Duration Function(int reading) wait,
    ) {
      var readings = 0;
      return (from, speed) async* {
        final reading = readings++;
        did.add('open $reading at $from x$speed');
        try {
          await Future<void>.delayed(wait(reading));
          for (var i = 0; i < 40; i++) {
            yield (from + i / 10, RgbImage(1, 1, Uint8List(3)));
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        } finally {
          did.add('end $reading');
        }
      };
    }

    setUp(() => did = []);

    test('with two readings at once: the old one plays on at the new speed '
        'until the new one\'s first frame is in, nothing shown twice '
        '(owner on Windows, 2026-12-18)', () async {
      var speed = 1.0;
      final got = <(double, double)>[];
      await for (final (at, _, shownAt) in switchingFrames(
        reader(
          (reading) =>
              reading == 0 ? Duration.zero : const Duration(milliseconds: 25),
        ),
        from: 2,
        speed: () => speed,
        overlap: true,
      )) {
        got.add((at, shownAt));
        did.add('shown');
        if (got.length == 3) {
          speed = 2;
        }
        if (got.length == 15) {
          break;
        }
      }
      expect(did.first, 'open 0 at 2.0 x1.0');
      expect(did, contains(startsWith('open 1 at 2.2')));
      // The old reading's frames went on, at the new speed, while the new
      // one started; it ended once the new one gave its first, before the
      // stop.
      final opened = did.indexWhere((d) => d.startsWith('open 1'));
      final ended = did.indexOf('end 0');
      expect(
        did.sublist(opened, ended).where((d) => d == 'shown').length,
        greaterThanOrEqualTo(2),
        reason: '$did',
      );
      expect(did.skip(ended + 1), contains('shown'), reason: '$did');
      expect(did.last, 'end 1', reason: 'ended at the stop');
      final times = [for (final (at, _) in got) at];
      for (var i = 1; i < times.length; i++) {
        expect(times[i], greaterThan(times[i - 1]), reason: '$times');
      }
      expect(got.take(3).map((g) => g.$2), everyElement(1.0));
      expect(got.skip(3).map((g) => g.$2), everyElement(2.0));
    });

    test('one reading at a time (a phone): the old one ended before the new '
        'one starts, from the frame shown', () async {
      var speed = 1.0;
      final got = <double>[];
      await for (final (at, _, shownAt) in switchingFrames(
        reader((_) => Duration.zero),
        from: 0,
        speed: () => speed,
      )) {
        got.add(at);
        if (got.length == 2) {
          speed = 0.5;
        }
        if (got.length == 5) {
          expect(shownAt, 0.5);
          break;
        }
      }
      expect(did.take(3), [
        'open 0 at 0.0 x1.0',
        'end 0',
        'open 1 at 0.1 x0.5',
      ]);
      expect(got.first, 0);
      expect(got[2], closeTo(0.2, 1e-9), reason: 'not the 0.1 again');
    });
  });

  testWidgets('a change of the speed while the preview plays goes on from '
      'the frame shown (spec §10.189)', (tester) async {
    await tester.runAsync(() async {
      final c = controller(correct: (job) async => job.$2);
      await c.setSource(clip);
      expect(c.playSpeed, 1);
      c.playSpeed = 2;
      engine.frames.clear();
      final going = c.play();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.playing, isTrue);

      // Back to the video's own speed while it plays: it plays on from
      // where it stood.
      final reached = c.scrubValue;
      c.playSpeed = 1;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.playing, isTrue);
      expect(c.scrubValue, greaterThanOrEqualTo(reached));
      expect(engine.frames.last, greaterThanOrEqualTo(reached / 25));
      await c.pausePlay();
      await going;
      expect(c.playing, isFalse);

      // The original: kept until it is switched back.
      var told = 0;
      c.addListener(() => told++);
      c.playOriginal = true;
      expect((c.playOriginal, told), (true, 1));
      c.dispose();
    });
  });

  testWidgets('the overlays are drawn while the preview plays, as one '
      'picture made anew only when the dive\'s sample changes '
      '(spec §10.190)', (tester) async {
    await tester.runAsync(() async {
      final c = controller(correct: (job) async => job.$2);
      await c.setSource(clip);
      expect(c.hasPlayLayers, isFalse);
      c.picker
        ..selectBrand('garmin')
        ..selectComputer('mk3i')
        ..selectPage('main');
      expect(await c.addPickedOverlay(), isTrue);
      expect(c.hasPlayLayers, isTrue);
      expect(c.playOverlays, isTrue);

      // No dive here: the made-up values, the same for every frame, so
      // the overlays are drawn once for all the frames played.
      engine.drawn.clear();
      engine.frames.clear();
      final going = c.play();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(c.playing, isTrue);
      expect(engine.frames.length, greaterThan(2));
      expect(engine.drawn, hasLength(1));
      expect(engine.drawn.single, hasLength(1));
      expect(engine.waypoints.last?.depth, 10.5);
      await c.pausePlay();
      await going;

      // Switched off: none while it plays, nor on the still frame (owner
      // on Windows, 2026-12-18; spec §10.221).
      engine.drawn.clear();
      c.playOverlays = false;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(engine.drawn, isEmpty, reason: 'the still frame made anew');
      final again = c.play();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(engine.drawn, isEmpty);
      await c.pausePlay();
      await again;
      expect(engine.drawn, isEmpty);
      // Switched on again, standing still: the still frame has them.
      c.playOverlays = true;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(engine.drawn, isNotEmpty);
      c.dispose();
    });
  });

  test('one zoom of the timeline, around the mark, for every tab (owner, '
      '2026-12-18; spec §10.227)', () async {
    // Two minutes.
    engine.videoFrames = 3000;
    final c = controller(correct: (job) async => job.$2);
    await c.setSource(clip);
    expect(c.videoSeconds, 120);
    expect(c.timelineView, (from: 0.0, until: 120.0));
    // A part set does not change what the line shows.
    c.setPart(60, 70);
    expect(c.timelineView, (from: 0.0, until: 120.0));
    // Zoomed in: a stretch around the mark.
    await c.scrubToSeconds(65);
    c.timelineZoom = 4;
    expect(c.timelineView.until - c.timelineView.from, closeTo(30, 1e-9));
    expect(c.timelineView.from, closeTo(50, 0.05));
    // The same on the tab Edit, where the mark goes through the video.
    c.markFree = true;
    expect(c.timelineZoom, 4);
    // Held inside the video.
    await c.scrubToSeconds(2);
    expect(c.timelineView.from, 0);
    await c.scrubToSeconds(119);
    expect(c.timelineView.until, 120);
    // No closer than two seconds across the line, and no further out
    // than the whole video.
    c.timelineZoom = 1000;
    expect(c.timelineZoom, 60);
    c.timelineZoom = 0.1;
    expect(c.timelineZoom, 1);
    // The same video chosen again keeps it, as it keeps its parts;
    // another choice is shown whole.
    c.timelineZoom = 8;
    await c.setSource(clip);
    expect(c.timelineZoom, 8);
    await c.setSource(media);
    expect(c.timelineZoom, 1);
    c.dispose();
  });

  test('a shape, a window and a part: with one file only', () async {
    final c = controller(correct: (job) async => job.$2);
    await c.setSource(clip);
    expect(c.canShape, isTrue);
    expect(c.canTrim, isTrue);
    c.pictureShape = ShareShape.portraitCropped;
    c.setPart(2, 6);
    await pumpEventQueue();
    expect(c.cropFrame, isNotNull);
    expect(c.outputSizeChoice, isNotNull);
    // With bars there is nothing to place.
    c.pictureShape = ShareShape.portraitBars;
    expect(c.cropFrame, isNull);
    expect(c.canCrop, isFalse);
    c.pictureShape = ShareShape.portraitCropped;

    // A second file (owner, 2026-11-19): each is written as it is.
    final read = c.setSource(media);
    expect(c.previewLoading, isTrue);
    await read;
    expect(c.canShape, isFalse);
    expect(c.canCrop, isFalse);
    expect(c.canTrim, isFalse);
    expect(c.trimmed, isFalse);
    expect(c.pictureShape, ShareShape.asShot);
    expect(c.cropFrame, isNull);
    expect(c.outputCropped, isFalse);
    expect(c.outputSizeChoice, isNull);
    expect(c.previewLoading, isFalse);
    c.dispose();
  });

  test('before and after: on a computer, one file, with the color', () async {
    // Spec §10.94.
    final phone = controller(correct: (job) async => job.$2);
    expect(phone.compareOffered, isFalse);
    expect(phone.canCompare, isFalse);
    expect(phone.compareChoice, isNull);
    phone.dispose();

    final c = controller(correct: (job) async => job.$2, compareOffered: true);
    await c.setSource(clip);
    c.colorChecked = true;
    expect(c.canCompare, isTrue);
    expect(c.compare, compareOffLabel);
    expect(c.compareChoice, isNull);
    // A video is split; the wipe videos are a photo's.
    expect(c.compareList, [
      compareOffLabel,
      'Split, left and right',
      'Split, above and below',
      'Split, diagonal',
    ]);
    c.compare = 'Wipe video, diagonal';
    expect(c.compare, compareOffLabel);
    c.compare = 'Split, diagonal';
    await pumpEventQueue();
    expect(c.compareChoice, const Compare(CompareKind.diagonal));
    expect(c.previewImage, isNotNull);
    // Nothing to compare without the correction.
    c.colorChecked = false;
    expect(c.canCompare, isFalse);
    expect(c.compare, compareOffLabel);
    expect(c.compareChoice, isNull);
    c.colorChecked = true;
    expect(c.compareChoice, const Compare(CompareKind.diagonal));
    // Several files: each is written as it is.
    await c.setSource(media);
    expect(c.canCompare, isFalse);
    expect(c.compareChoice, isNull);
    c.dispose();
  });

  test('a video\'s sharpness: offered for a video, shown on its frame, '
      'given to the run and kept (spec §10.273)', () async {
    final looked = <ColorProfile>[];
    final c = controller(
      correct: (job) async {
        looked.add(job.$1);
        return job.$2;
      },
    );
    await c.setSource(clip);
    expect(c.videoSharpnessOffered, isTrue);
    expect(c.stylesOffered, isFalse);
    expect(c.videoSharpness, VideoSharpness.normal);
    // The frame and the profiles' pictures are not sharpened by the
    // profile's photo sharpness, but as the video will be.
    expect(looked, isNotEmpty);
    expect(looked.map((p) => p.sharpness).toSet(), {0.0});
    looked.clear();
    c.videoSharpness = VideoSharpness.crisp;
    for (var i = 0; i < 100 && looked.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(looked, isNotEmpty);
    expect(looked.map((p) => p.sharpness).toSet(), {0.25});
    expect(config.fields()[videoSharpnessKey], 'crisp');
    c.setOutput('/out');
    await c.startOrStop();
    expect(engine.ran!.colorProfile!.videoSharpness, 0.25);
    c.dispose();
    // Kept for the next time.
    final again = controller(correct: (job) async => job.$2);
    expect(again.videoSharpness, VideoSharpness.crisp);
    again.dispose();
  });

  test('adjustments by hand: on the picture shown, kept with their '
      'profile, given to the run (spec §10.275)', () async {
    final looked = <ColorProfile>[];
    final c = controller(
      correct: (job) async {
        looked.add(job.$1);
        return job.$2;
      },
    );
    await c.setSource(clip);
    c.look = 'punchy';
    await pumpEventQueue();
    expect(c.colorAdjustOffered, isTrue);
    expect(c.colorAdjustProfile, 'punchy');
    expect(c.colorAdjust, ColorAdjust.none);
    // A slider held: the picture follows, nothing is kept yet.
    looked.clear();
    c.setColorAdjust(ColorAdjustSlider.warmth, 0.5, settled: false);
    expect(c.colorAdjust.warmth, 0.5);
    expect(config.fields()[colorAdjustKey], isNull);
    for (var i = 0; i < 100 && looked.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(looked, isNotEmpty);
    expect(looked.last.adjustWarmth, 0.5);
    // Let go: kept under the profile's name.
    c.setColorAdjust(ColorAdjustSlider.warmth, 0.5);
    expect(config.fields()[colorAdjustKey], {
      'punchy': {
        'warmth': 0.5,
        'red': 0.0,
        'brightness': 0.0,
        'contrast': 0.0,
        'sharpness': 0.0,
        'dehaze': 0.0,
      },
    });
    // Another profile has its own.
    c.look = 'default';
    expect(c.colorAdjust, ColorAdjust.none);
    c.setColorAdjust(ColorAdjustSlider.brightness, -0.2);
    expect(c.colorAdjust, const ColorAdjust(brightness: -0.2));
    c.look = 'punchy';
    expect(c.colorAdjust, const ColorAdjust(warmth: 0.5));
    // With the correction off there is nothing to adjust.
    c.look = ColorController.lookOff;
    expect(c.colorAdjustProfile, isNull);
    c.setColorAdjust(ColorAdjustSlider.red, 1);
    expect(c.colorAdjust, ColorAdjust.none);
    c.look = 'punchy';
    // The run takes the profile with them.
    c.setOutput('/out');
    await c.startOrStop();
    expect(engine.ran!.colorProfile!.adjustWarmth, 0.5);
    expect(engine.ran!.colorProfile!.adjustBrightness, 0.0);
    c.dispose();
    // Kept for the next time, each with its profile; Reset takes one's
    // away.
    final again = controller(correct: (job) async => job.$2);
    expect(again.colorAdjustOf('punchy'), const ColorAdjust(warmth: 0.5));
    expect(again.colorAdjustOf('default'), const ColorAdjust(brightness: -0.2));
    again.look = 'punchy';
    again.resetColorAdjust();
    expect(again.colorAdjust, ColorAdjust.none);
    expect(config.fields()[colorAdjustKey], {
      'default': {
        'warmth': 0.0,
        'red': 0.0,
        'brightness': -0.2,
        'contrast': 0.0,
        'sharpness': 0.0,
        'dehaze': 0.0,
      },
    });
    again.dispose();
  });

  test('an output size: the preview shows the crop, the run gets it', () async {
    final c = controller(correct: (job) async => job.$2);
    await c.setSource(clip);
    expect(c.outputSize, originalSizeLabel);
    expect(c.outputSizeChoice, isNull);
    expect(c.outputSizeList, [
      originalSizeLabel,
      '1080p',
      '720p',
      '480p',
      '360p',
      'WhatsApp',
      'WeChat',
      'Instagram / Facebook',
    ]);
    expect(c.outputSizeText, originalSizeLabel);
    expect(c.pictureShape, ShareShape.asShot);
    expect(c.pictureText, 'As shot, the whole picture');
    expect(c.outputCropped, isFalse);
    final (wideW, wideH) = (c.viewWidth, c.viewHeight);
    expect(wideW / wideH, closeTo(16 / 9, 0.01));

    // A resolution changes nothing on the preview.
    c.outputSize = '720p';
    await pumpEventQueue();
    expect((c.viewWidth, c.viewHeight), (wideW, wideH));
    expect(c.outputPortrait, isFalse);

    // Zoomed in as shot (spec §10.75): the preview is the window, of the
    // picture's own shape; the videos' own size then has a size to give.
    c.outputSize = originalSizeLabel;
    c.setCrop(size: 0.5);
    await _settled(() => c.viewWidth < wideW);
    expect(c.viewWidth / c.viewHeight, closeTo(16 / 9, 0.01));
    expect(c.viewWidth, closeTo(wideW / 2, 2));
    expect(c.outputCropped, isTrue);
    expect(c.pictureText, 'As shot, 50 % of the picture');
    final zoomed = c.outputSizeChoice!;
    expect((zoomed.resolution, zoomed.share), (null, null));
    final cut = zoomed.frameFor(3840, 2160, sourceBitrate: 80000000)!;
    expect((cut.crop!.width, cut.crop!.height), (1920, 1080));
    expect((cut.width, cut.height, cut.bitrate), (1920, 1080, 20000000));
    c.clearCrop();
    await _settled(() => c.viewWidth == wideW);
    expect(c.outputSizeChoice, isNull);

    // Portrait, cropped: the preview is the 9:16 window of the frame,
    // whatever the size.
    bool portrait() => (c.viewWidth / c.viewHeight - 9 / 16).abs() < 0.01;
    c.pictureShape = ShareShape.portraitCropped;
    await _settled(portrait);
    expect(c.outputSizeChoice!.cut.shape, ShareShape.portraitCropped);
    c.outputSize = instagramSizeLabel;
    expect(c.outputCropped, isTrue);
    // The window is placed on the whole frame, as it was grabbed.
    expect(c.cropFrame!.width / c.cropFrame!.height, closeTo(16 / 9, 0.01));
    expect(c.outputSizeText, instagramSizeLabel);
    expect(c.pictureText, 'Portrait, cut out of the picture');
    expect(c.viewHeight, wideH);
    expect(c.viewWidth / c.viewHeight, closeTo(9 / 16, 0.01));
    c.setCrop(at: 0.1);
    await pumpEventQueue();
    // Scrubbed, the new frame is cropped the same.
    await c.scrubTo(100);
    await _settled(portrait);
    expect(c.viewWidth / c.viewHeight, closeTo(9 / 16, 0.01));

    // With bars the whole frame is back.
    c.pictureShape = ShareShape.portraitBars;
    await _settled(() => (c.viewWidth, c.viewHeight) == (wideW, wideH));
    expect((c.viewWidth, c.viewHeight), (wideW, wideH));
    expect(c.cropFrame, isNull);
    expect(c.pictureText, 'Portrait, the whole picture between bars');
    // A landscape or a square window out of the picture (owner,
    // 2026-11-19).
    c.pictureShape = ShareShape.squareCropped;
    expect(c.canCrop, isTrue);
    expect(c.cropAspect, 1);
    expect(c.outputCropped, isTrue);
    expect(c.outputPortrait, isFalse);
    expect(c.pictureText, 'Square, cut out of the picture');
    c.pictureShape = ShareShape.landscapeCropped;
    expect(c.cropAspect, landscapeAspect);
    expect(c.pictureText, 'Landscape, cut out of the picture');
    c.pictureShape = ShareShape.portraitCropped;
    c.setCrop(at: 0.1);

    // A part of the video (spec §10.71): ten seconds long here, never
    // shorter than a second, and the preview goes to the end that moved.
    expect(c.canTrim, isTrue);
    expect(c.videoSeconds, 10);
    expect(c.trimmed, isFalse);
    expect(c.partText, 'The whole video');
    c.setPart(0, 6);
    await pumpEventQueue();
    expect(c.scrubValue, 150);
    c.setPart(2, 6);
    expect(c.part, (start: 2.0, end: 6.0));
    expect(c.partText, '0:02.0 to 0:06.0 (4.0 s)');
    await pumpEventQueue();
    expect(c.scrubValue, 50);
    // The scrub slider goes over the part alone, and the part is set to
    // the frame shown, which stays (spec §10.75).
    expect((c.scrubFrom, c.scrubUntil), (50, 150));
    await c.scrubTo(80);
    c.partStartHere();
    expect(c.part, (start: 3.2, end: 6.0));
    expect(c.scrubValue, 80);
    await c.scrubTo(120);
    c.partEndHere();
    expect(c.part, (start: 3.2, end: 4.8));
    expect(c.partText, '0:03.2 to 0:04.8 (1.6 s)');
    expect(c.scrubValue, 120);
    // A second more at an end: the frame there is shown.
    c.extendPart(atStart: false);
    expect(c.part.end, closeTo(5.8, 1e-9));
    await pumpEventQueue();
    expect(c.scrubValue, 145);
    c.extendPart(atStart: true);
    expect(c.part.start, closeTo(2.2, 1e-9));
    // Each end a second earlier or later, or a frame (0.2 fixing FIX9):
    // as far as there is room, the frame there shown.
    expect(c.frameSeconds, 1 / 25);
    c.nudgePart(start: true, seconds: 1);
    expect(c.part, (start: 3.2, end: 5.8));
    c.nudgePart(start: false, seconds: -1);
    expect(c.part.end, closeTo(4.8, 1e-9));
    await pumpEventQueue();
    expect(c.scrubValue, 120);
    c.nudgePart(start: true, seconds: -c.frameSeconds);
    expect(c.part.start, closeTo(3.16, 1e-9));
    // No nearer the other end than the shortest part, and not out of the
    // video.
    c.nudgePart(start: true, seconds: 5);
    expect(c.part.end - c.part.start, closeTo(1, 1e-9));
    expect(c.canNudgePart(start: true, seconds: 1), isFalse);
    expect(c.canNudgePart(start: false, seconds: -1), isFalse);
    expect(c.canNudgePart(start: true, seconds: -1), isTrue);
    c.nudgePart(start: false, seconds: 60);
    expect(c.part.end, 10);
    expect(c.canNudgePart(start: false, seconds: 1), isFalse);
    c.setPart(2.2, 5.8);
    c.setPart(2, 2.2);
    expect(c.part, (start: 2.0, end: 3.0));
    // The line shows the whole video until it is zoomed (spec §10.227).
    expect(c.timelineView, (from: 0.0, until: 10.0));
    c.setPart(6, 7.5);
    expect(c.timelineView, (from: 0.0, until: 10.0));
    c.setPart(0, 10);
    expect(c.trimmed, isFalse);
    c.setPart(2, 6);

    c.setOutput('/out');
    await c.startOrStop();
    expect(engine.ran!.parts.values.single.parts.single.clip, (
      start: 2.0,
      end: 6.0,
    ));
    expect(partOf(engine.ran!, engine.ran!.parts.keys.single), (
      start: 2.0,
      end: 6.0,
    ));
    expect(partOf(engine.ran!, '/other.mp4'), isNull);
    final size = engine.ran!.outputSize!;
    expect(size.share!.size, shareInstagram);
    expect(size.share!.shape, ShareShape.portraitCropped);
    expect(size.share!.cropAt, 0.1);

    // The file gone: no part, and the slider's ends read without a frame
    // (they threw "Invalid argument(s): 0" while the page was laid out).
    await c.setSource('');
    await pumpEventQueue();
    expect(c.scrubMaximum, 0);
    expect(c.trimmed, isFalse);
    expect((c.scrubFrom, c.scrubUntil), (0, 0));
    c.dispose();
  });

  test('the watermark: chosen, kept, on the preview and in the run', () async {
    final store = WatermarkStore(
      config,
      Directory(p.join(tmp.path, 'data', 'watermarks')),
    )..addText('© Diver');
    final c = controller(watermarks: store, correct: (job) async => job.$2);
    expect(c.watermarkList, ['© Diver']);
    expect(c.isWatermarkOn('© Diver'), isFalse);
    expect(controller().watermarkList, isEmpty, reason: 'no store, none');

    await c.setSource(media);
    c.setOutput(p.join(tmp.path, 'out'));
    final before = engine.drawn.length;
    c.setWatermark('© Diver', true);
    for (var i = 0; i < 100 && engine.drawn.length == before; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(config.fields()[watermarkSelectField], ['© Diver']);
    expect(c.isWatermarkOn('© Diver'), isTrue);
    // Drawn on the preview with no overlay and no dive.
    expect(engine.drawn.length, before + 1);
    expect(engine.drawn.last.single.always, isTrue);

    await c.startOrStop();
    expect(engine.ran!.watermarks.single.always, isTrue);
    expect(engine.ran!.overlays, isEmpty);

    // A second one with it (owner, 2026-11-16): both on the preview and
    // in the run, in the list's order.
    store.addText('Second');
    c
      ..watermarksChanged()
      ..setWatermark('Second', true);
    for (var i = 0; i < 100 && engine.drawn.last.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(engine.drawn.last, hasLength(2));
    await c.startOrStop();
    expect(
      [
        for (final mark in engine.ran!.watermarks)
          jsonEncode(mark.layout).contains('custom:Second'),
      ],
      [false, true],
    );
    c.setWatermark('Second', false);
    await c.startOrStop();
    expect(engine.ran!.watermarks, hasLength(1));

    // Taken away on the Settings page: none again.
    store.remove('© Diver');
    c.watermarksChanged();
    expect(c.isWatermarkOn('© Diver'), isFalse);
    await c.startOrStop();
    expect(engine.ran!.watermarks, isEmpty);
    c.dispose();
  });

  test('a watermark dragged on the preview: for the session only', () async {
    final store = WatermarkStore(
      config,
      Directory(p.join(tmp.path, 'data', 'watermarks')),
    )..addText('© Diver');
    final c = controller(watermarks: store, correct: (job) async => job.$2);
    await c.setSource(media);
    c
      ..setOutput(p.join(tmp.path, 'out'))
      ..setWatermark('© Diver', true);
    await pumpEventQueue();
    final mark = store.selected.single;
    expect(mark.place, (x: 1.0, y: 1.0));
    final (w, h) = (c.viewWidth, c.viewHeight);
    final (shareW, shareH) = watermarkShare(mark);
    final (x0, y0) = watermarkCorner(mark.place, w, h, shareW * w, shareH * w);

    // Pressed on the mark: taken, its box drawn while it moves.
    c.pressAt(x0 + 5, y0 + 5, 16);
    expect(c.dragging, isTrue);
    expect(c.selectedOverlay, isNull);
    expect(c.markDragBox!.$1, x0.round());
    final drawn = engine.drawn.length;
    // To the left edge, and taken onto it.
    c.dragTo(x0 + 5 - w, y0 + 5);
    await pumpEventQueue();
    expect(engine.drawn.length, greaterThan(drawn));
    expect(c.markDragBox!.$1, (watermarkMargin * w).round());
    await c.release();
    expect(c.dragging, isFalse);
    expect(c.markDragBox, isNull);
    expect(c.watermarksMoved, isTrue);

    // The run puts it where it was dragged; Settings keeps its own.
    await c.startOrStop();
    expect(
      jsonEncode(engine.ran!.watermarks.single.layout),
      contains('BOTTOM_LEFT'),
    );
    expect(store.selected.single.place, (x: 1.0, y: 1.0));

    // A press beside it moves nothing.
    c.pressAt(w / 2, h / 2, 16);
    expect(c.dragging, isFalse);

    // Put back.
    c.resetWatermarkPlaces();
    expect(c.watermarksMoved, isFalse);
    await c.startOrStop();
    expect(
      jsonEncode(engine.ran!.watermarks.single.layout),
      contains('BOTTOM_RIGHT'),
    );
    c.dispose();
  });

  test('a run: its settings, progress, the end, Stop, the gate', () async {
    // The preview's colour as it comes: the real correction of a 1080p
    // frame took 19 s on the Windows runner (roadmap E18), and the run's
    // settings are what is checked here.
    final c = controller(correct: (job) async => job.$2);
    await c.startOrStop();
    expect(
      c.statusText,
      'Nothing to run: select a source file or folder and an output first.',
    );
    await c.setSource(media);
    c
      ..setOutput(p.join(tmp.path, 'out'))
      ..filenameFormat = 'Date + time + color (20260905_143000_color)'
      ..colorProfile = 'vivid';
    await c.setLogs(logs);
    await c.setOffsetHours(1);
    final seen = <String>[];
    engine.script = (listener) {
      listener
        ..started(3)
        ..active('a.mp4')
        ..progress('a.mp4', 50);
      seen.add('${c.filesTotal} ${c.activeFiles} ${c.currentFraction}');
      listener
        ..finished(1, 3, (
          file: 'a.mp4',
          status: FileStatus.done,
          error: null,
          path: null,
        ))
        ..message('Warning: something');
      seen.add(c.statusText);
    };
    engine.results = const [
      (file: 'a.mp4', status: FileStatus.done, error: null, path: null),
      (file: 'b.jpg', status: FileStatus.skipped, error: null, path: null),
      (file: 'c.jpg', status: FileStatus.done, error: null, path: null),
    ];
    await c.startOrStop();
    final s = engine.ran!;
    expect(s.source, media);
    expect(s.logsDir, logs);
    expect(s.filenameFormat, '%Y%m%d_%H%M%S_color');
    expect(s.colorProfileName, 'vivid');
    expect(s.colorProfile, isNotNull);
    expect(s.mediaShiftSeconds, 3600);
    expect(s.hwAccel, isTrue);
    expect(seen, ['3 [a.mp4] ${50 / 300}', 'Processing — 1 of 3 files done…']);
    expect(c.statusText, 'Finished: 2 done, 1 skipped');
    expect(c.messages, ['Warning: something']);
    expect(gate.owner, isNull);
    // Two files written: none to open. One, with its place: that one
    // (0.2 fixing FIX10), until the next run starts.
    expect(c.writtenFile, isNull);
    engine
      ..script = null
      ..results = const [
        (
          file: 'a.mp4',
          status: FileStatus.done,
          error: null,
          path: '/out/a_color.mp4',
        ),
        (file: 'b.jpg', status: FileStatus.skipped, error: null, path: null),
      ];
    await c.startOrStop();
    expect(c.writtenFile, '/out/a_color.mp4');

    // "Original" keeps the names; colour off sends no profile.
    c
      ..filenameFormat = c.filenameFormatList.first
      ..colorChecked = false;
    engine
      ..script = null
      ..results = const [
        (file: 'a.mp4', status: FileStatus.error, error: 'Broken', path: null),
      ];
    await c.startOrStop();
    expect(engine.ran!.filenameFormat, isNull);
    expect(engine.ran!.colorProfile, isNull);
    expect(c.statusText, '1 of 1 file failed: a.mp4 (Broken)');
    expect(c.writtenFile, isNull);

    // Another page holds the gate: nothing starts.
    expect(gate.enter('Resize'), isTrue);
    engine.ran = null;
    await c.startOrStop();
    expect(engine.ran, isNull);
    c.dispose();
  });

  test('"Auto" in the profile list: a run is told, a fixed profile is as '
      'before', () async {
    final c = controller(correct: (job) async => job.$2);
    expect(c.colorProfileList, [...profiles.keys, autoProfileName]);
    expect(c.autoColor, isFalse);
    await c.setSource(media);
    c
      ..setOutput(p.join(tmp.path, 'out'))
      ..colorProfile = autoProfileName;
    expect(c.autoColor, isTrue);
    engine.results = const [];
    await c.startOrStop();
    final auto = engine.ran!;
    expect(auto.autoColor, isTrue);
    expect(auto.colorProfileName, autoProfileName);
    // Auto starts from punchy.
    expect(
      auto.colorProfile!.toMap(),
      ColorProfile.fromMap(
        profiles[autoBaseProfileName]!.cast<String, dynamic>(),
      ).toMap(),
    );
    // The choice is remembered like any other.
    expect(config.fields()[colorProfileField], autoProfileName);
    expect(controller().colorProfile, autoProfileName);

    // A fixed profile, and colour off, send no Auto.
    c.colorProfile = 'vivid';
    await c.startOrStop();
    expect(engine.ran!.autoColor, isFalse);
    expect(engine.ran!.colorProfileName, 'vivid');
    c
      ..colorProfile = autoProfileName
      ..colorChecked = false;
    await c.startOrStop();
    expect(engine.ran!.autoColor, isFalse);
    expect(engine.ran!.colorProfile, isNull);
    c.dispose();
  });

  // The app's close asks about a run and stops it (spec §10.157).
  test('a run is a job of the app: stopped with it, over after an '
      'error', () async {
    final found = Completer<ColorPageEngine>();
    ColorController page(Future<ColorPageEngine> Function() engine) =>
        ColorController(
          config: config,
          gate: gate,
          home: '/Users/diver',
          engine: engine,
          profiles: profiles,
          templates: TemplateTree(),
          tempDir: (prefix) => tmp.createTempSync(prefix),
          clock: () => 0,
        );
    final c = page(() => found.future);
    final preview = c.setSource(media);
    c.setOutput(p.join(tmp.path, 'out'));
    expect(jobs.names, isEmpty);
    final run = c.startOrStop();
    expect(jobs.names, [colorPage]);
    final closing = jobs.stopAll();
    expect(c.statusText, 'Stopping…');
    found.complete(engine);
    await closing;
    await run;
    expect(engine.stopped, isTrue);
    expect(c.statusText, 'Stopped');
    expect(jobs.names, isEmpty);
    await preview;
    // Nothing runs: closing the app starts nothing.
    await jobs.stopAll();
    expect(c.isRunning, isFalse);
    expect(engine.ran, isNull);
    c.dispose();

    final none = page(() async => throw const FormatException('No FFmpeg'));
    await none.setSource(media);
    none.setOutput(p.join(tmp.path, 'out'));
    await none.startOrStop();
    expect(none.isRunning, isFalse);
    expect(none.statusText, isNot('Stopped'));
    expect(jobs.names, isEmpty);
    none.dispose();
  });

  test('Stop while the tools are still being found', () async {
    final found = Completer<ColorPageEngine>();
    final c = ColorController(
      config: config,
      gate: gate,
      home: '/Users/diver',
      engine: () => found.future,
      profiles: profiles,
      templates: TemplateTree(),
      tempDir: (prefix) => tmp.createTempSync(prefix),
      clock: () => 0,
    );
    // The preview waits for the tools too.
    final preview = c.setSource(media);
    c.setOutput(p.join(tmp.path, 'out'));
    final run = c.startOrStop();
    final stop = c.startOrStop();
    expect(c.statusText, 'Stopping…');
    found.complete(engine);
    await stop;
    await run;
    expect(engine.ran, isNull);
    expect(engine.stopped, isTrue);
    expect(c.statusText, 'Stopped');
    expect(gate.owner, isNull);
    await preview;
    c.dispose();
  });

  testWidgets('the scrub slider follows at once; frames one at a time', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final c = controller();
      await c.setSource(media);
      final asked = engine.frames.length;
      final first = c.scrubTo(50);
      final second = c.scrubTo(60);
      final third = c.scrubTo(70);
      // The slider and its time are there before any frame.
      expect(c.scrubValue, 70);
      expect(c.scrubTimeText, '0:00:02');
      await Future.wait([first, second, third]);
      // The first frame, then only the last one asked for.
      expect(engine.frames.sublist(asked), [2.0, 2.8]);
      c.dispose();
    });
  });

  // Android's exact frame takes seconds for a 4K clip (owner,
  // 2026-12-16; spec §10.184).
  testWidgets('a dragged mark: the quick frame first where the engine has '
      'one, then the frame itself', (tester) async {
    await tester.runAsync(() async {
      final c = controller();
      await c.setSource(media);
      // No quick frame (the desktops, the Apple engine): one reading.
      var asked = engine.frames.length;
      await c.scrubTo(50, dragged: true);
      expect(engine.quick, isEmpty);
      expect(engine.frames.sublist(asked), [2.0]);

      engine.quickFrames = true;
      asked = engine.frames.length;
      // A drag through three places: the quick frame of the first, then
      // of the last asked for, and the frame itself only where it rests.
      final first = c.scrubTo(60, dragged: true);
      final second = c.scrubTo(65, dragged: true);
      final third = c.scrubTo(70, dragged: true);
      await Future.wait([first, second, third]);
      expect(engine.quick, [2.4, 2.8]);
      expect(engine.frames.sublist(asked), [2.8]);
      // A step by a button is not a drag: the frame itself at once.
      asked = engine.frames.length;
      await c.scrubTo(71);
      expect(engine.quick, hasLength(2));
      expect(engine.frames.sublist(asked), [2.84]);
      c.dispose();
    });
  });

  // Asked about before the desktop app closes (spec §10.157).
  testWidgets('"Follow a subject…": following is a job of the app, over '
      'when it is, also when it fails, and stopped with the app', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> real([int ms = 300]) async {
      await tester.runAsync(
        () => Future<void>.delayed(Duration(milliseconds: ms)),
      );
      await tester.pump();
    }

    config.updateSettings({
      'fields': {sourceField: media, outputField: '/out'},
    });
    final services = AppServices(
      capabilities: const Capabilities(desktop: true),
      config: config,
      home: '/Users/diver',
      tempDir: (prefix) => tmp.createTempSync(prefix),
    );
    final tracker = _HeldTracker();
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: services,
              setup: (_) async => made = controller(
                correct: (job) async => job.$2,
                tracker: tracker,
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    await tester.runAsync(() => made.setSource(clip));
    await _settleReal(tester);
    // On a computer "Follow" is on the tab "Edit" (spec §10.226).
    await tester.tap(find.byKey(const ValueKey('tool video')));
    await _settleReal(tester);
    const button = ValueKey('video page follow');
    await tester.ensureVisible(find.byKey(button));
    await tester.tap(find.byKey(button));
    await real();
    await real();
    expect(find.byType(SubjectStagePage), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('guided shape squareCropped')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('guided next')));
    await tester.pump();
    // The subject marked: a box drawn on the picture.
    final picture = tester.getRect(
      find.byKey(const ValueKey('subject picture')),
    );
    await tester.dragFrom(
      picture.center - Offset(picture.width * 0.1, picture.height * 0.1),
      Offset(picture.width * 0.2, picture.height * 0.2),
    );
    await real(50);
    // The stage open with nothing followed yet is no job.
    expect(services.jobs.names, isEmpty);

    // "Follow it", and the tracker fails.
    expect(find.text('Follow it'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('guided next')));
    await real(50);
    expect(services.jobs.names, ['Following a subject']);
    await tester.runAsync(() async {
      tracker.hold.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(services.jobs.names, isEmpty);
    expect(
      find.textContaining('The subject could not be followed'),
      findsOneWidget,
    );

    // Again, and the app is closed meanwhile: the tracker is stopped.
    tracker
      ..hold = Completer()
      ..boxes = [
        for (var i = 0; i <= 50; i++)
          TrackedBox(i / 25, 0.4, 0.4, 0.2, 0.2, confidence: 0.9),
      ];
    await tester.tap(find.byKey(const ValueKey('guided next')));
    await real(50);
    expect(services.jobs.names, ['Following a subject']);
    await tester.runAsync(() => services.jobs.stopAll());
    await tester.pump();
    expect(tracker.stops, 1);
    expect(services.jobs.names, isEmpty);
  });

  testWidgets('on a computer the space bar plays and stops, once the '
      'preview\'s card was pressed', (tester) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> real([int ms = 300]) async {
      await tester.runAsync(
        () => Future<void>.delayed(Duration(milliseconds: ms)),
      );
      await tester.pump();
    }

    config.updateSettings({
      'fields': {sourceField: media, outputField: '/out'},
    });
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: true),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
              ),
              setup: (_) async =>
                  made = controller(correct: (job) async => job.$2),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    await tester.runAsync(() => made.setSource(clip));
    await _settleReal(tester);
    const play = ValueKey('preview play');
    await tester.ensureVisible(find.byKey(play));
    await tester.pump();

    // Nothing of the card pressed yet: the key is not the player's.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await real(100);
    expect(made.playing, isFalse);

    // The player's line pressed: space plays, and space stops.
    await tester.tap(find.byKey(const ValueKey('video timeline')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await real(200);
    expect(made.playing, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await real(600);
    expect(made.playing, isFalse);

    // With the Play button in focus the key still plays once, not twice.
    await tester.tap(find.byKey(play));
    await real(200);
    expect(made.playing, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await real(600);
    expect(made.playing, isFalse);
  });

  testWidgets('"Follow a subject…": the stage over the page, and back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> real([int ms = 300]) async {
      await tester.runAsync(
        () => Future<void>.delayed(Duration(milliseconds: ms)),
      );
      await tester.pump();
    }

    // Several files: no tab Edit, and no button.
    config.updateSettings({
      'fields': {sourceField: media, outputField: '/out'},
    });
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: true),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
              ),
              setup: (_) async =>
                  made = controller(correct: (job) async => job.$2),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    // On a computer "Follow" is on the tab "Edit", under the parts (owner,
    // 2026-12-18; spec §10.226); "Crop" has none.
    await tester.tap(find.byKey(const ValueKey('tool crop')));
    await tester.pump();
    expect(find.byKey(const ValueKey('picture shape')), findsOneWidget);
    expect(find.byKey(const ValueKey('follow subject')), findsNothing);
    expect(find.byKey(const ValueKey('tool video')), findsNothing);
    const button = ValueKey('video page follow');

    // One video: the tab, the button, and the stage it opens.
    await tester.runAsync(() => made.setSource(clip));
    await _settleReal(tester);
    await tester.tap(find.byKey(const ValueKey('tool video')));
    await _settleReal(tester);
    expect(find.byKey(const ValueKey('follow subject')), findsNothing);
    expect(find.byKey(button), findsOneWidget);
    // Named in one word (owner, 2026-12-17), under the parts.
    expect(find.text('Follow'), findsOneWidget);
    expect(
      tester.getRect(find.byKey(button)).top,
      greaterThan(
        tester.getRect(find.byKey(const ValueKey('video page list'))).bottom,
      ),
    );
    // A video shown: Play under the picture.
    expect(find.byKey(const ValueKey('video page play')), findsOneWidget);
    await tester.ensureVisible(find.byKey(button));
    await tester.tap(find.byKey(button));
    // Touched again while the stage is being made: one stage, not a
    // second one over it.
    tester.widget<FilledButton>(find.byKey(button)).onPressed!();
    await real();
    await real();
    expect(find.byType(SubjectStagePage), findsOneWidget);
    expect(find.text('Follow a subject · Abyss.MP4'), findsOneWidget);
    // The guided flow (spec §10.124): the shape first.
    expect(find.text('Choose the shape of the video'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('guided shape squareCropped')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('guided next')));
    await tester.pump();
    // No tracker in a test: the window is placed by hand, on this step
    // (spec §10.152). It has the player, and a drag on its picture moves
    // the window, as a keyframe at the time shown.
    expect(find.text('Place the window'), findsOneWidget);
    expect(find.byKey(const ValueKey('subject play')), findsOneWidget);
    expect(find.byKey(const ValueKey('subject time')), findsOneWidget);
    final picture = tester.getRect(
      find.byKey(const ValueKey('subject picture')),
    );
    await tester.dragFrom(picture.center, Offset(picture.width * 0.1, 0));
    await real(50);
    expect(find.text('1 place set.'), findsOne);
    // On to what is written, and "Done".
    await tester.tap(find.byKey(const ValueKey('guided next')));
    await tester.pump();
    expect(find.text('This is what will be written'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('guided next')));
    await real();
    await _settleReal(tester);
    expect(find.text('Follow a subject · Abyss.MP4'), findsNothing);
    // Kept by the page: the window's place at that time, no subject's
    // box, and the shape.
    expect(made.subjectBox, isNull);
    final track = made.subjectTrack;
    expect(track.keyframes, hasLength(1));
    expect(track.keyframes.single.at, greaterThan(0.5));
    expect(made.pictureShape, ShareShape.squareCropped);
    expect(find.byKey(button), findsOneWidget);

    // Opened again and cancelled: what was changed there is not taken.
    await tester.ensureVisible(find.byKey(button));
    await tester.tap(find.byKey(button));
    await real();
    await real();
    // Where the work was left: the step that places the window.
    expect(find.text('1 place set.'), findsOne);
    await tester.tap(find.byKey(const ValueKey('guided back')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('guided shape portraitCropped')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('guided cancel')));
    await real();
    await _settleReal(tester);
    expect(find.text('Follow a subject · Abyss.MP4'), findsNothing);
    expect(made.pictureShape, ShareShape.squareCropped);
    expect(made.subjectBox, isNull);
    expect(made.subjectTrack.keyframes, track.keyframes);

    // "Stop following" on the page drops it all (owner, 2026-12-04):
    // the keyframes, and the shape back to as shot, the whole picture.
    expect(made.hasSubject, isTrue);
    const off = ValueKey('video page follow off');
    await tester.ensureVisible(find.byKey(off));
    await tester.tap(find.byKey(off));
    await real();
    await _settleReal(tester);
    expect(made.hasSubject, isFalse);
    expect(made.subjectTrack.isEmpty, isTrue);
    expect(made.pictureShape, ShareShape.asShot);
    expect(made.cropSize, 1);
    expect(find.byKey(off), findsNothing);
    expect(find.byKey(button), findsOneWidget);
  });

  testWidgets('Apple Photos as the source and the output (spec §10.50)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    config.updateSettings({
      'fields': {sourceField: media, outputField: '/out'},
    });
    final library = Directory(p.join(tmp.path, 'library'))..createSync();
    final photos = FakePhotos()
      ..offered = [
        (File(p.join(library.path, 'IMG_7.JPG'))..writeAsStringSync('x')).path,
      ];
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: true),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
              ),
              // The places only: the preview's colour correction (seconds on a
              // busy runner, which pumpAndSettle waited out) left out.
              setup: (_) async =>
                  made = controller(correct: (job) async => job.$2),
              photos: photos,
              dialogs: _PickedDialogs([
                p.join(media, 'Abyss.MP4'),
                p.join(media, 'Fish.jpg'),
              ]),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    // On a computer what was chosen and where the results go are on the
    // tab "Files", the button that chooses over the picture (spec
    // §10.223).
    await tester.tap(find.byKey(const ValueKey('tool files')));
    await tester.pump();
    // Nothing is typed: the source and the output are buttons, the
    // output's place under its own.
    expect(find.byType(TextField), findsNothing);
    expect(find.widgetWithText(OutlinedButton, saveToLabel), findsOneWidget);
    expect(find.text('/out'), findsOneWidget);
    await choosePlace(
      tester,
      find.text(chooseMediaLabel),
      photoLibraryPlaceLabel,
      real: true,
    );
    expect(find.text('1 item from Photos'), findsOneWidget);
    expect(p.basename(made.sourceText), startsWith('uwmedia_picked_'));

    await choosePlace(tester, find.text(saveToLabel), saveToAlbumChoice);
    // The album asked for, as on a phone (owner, 2026-11-19).
    await tester.enterText(find.byType(TextField), 'Dives');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('The album "Dives" in Photos'), findsOneWidget);
    expect(p.basename(made.outputText), startsWith('uwmedia_photos_out_'));
    // The settings keep neither working folder. The output of before is
    // kept; the source of before is forgotten, so the next start opens
    // with nothing chosen (owner on the Mac, 2026-12-19; spec §10.240).
    expect(config.fields()[sourceField], '');
    expect(config.fields()[outputField], '/out');

    // A run into Photos: its result goes into an album, and the run's
    // folder is the working one (owner, 2026-11-19: a run on the Mac
    // wrote into the folder of before).
    engine.script = (_) =>
        File(p.join(engine.ran!.output, 'IMG_7_color.jpg'))
            .writeAsStringSync('x');
    await tester.runAsync(() async {
      await made.startOrStop();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    expect(p.basename(engine.ran!.output), startsWith('uwmedia_photos_out_'));
    expect(photos.saved, [('IMG_7_color.jpg', 'Dives')]);
    engine.script = null;

    // A folder picked takes the output out of Photos again.
    await choosePlace(tester, find.text(saveToLabel), folderPlaceLabel);
    expect(made.outputText, '/picked/out');
    expect(find.text('/picked/out'), findsOneWidget);

    // Several files picked one by one are the source, by name.
    await choosePlace(
      tester,
      find.text(chooseMediaLabel),
      filesPlaceLabel,
      real: true,
    );
    expect(made.sourceFiles, [
      p.join(media, 'Abyss.MP4'),
      p.join(media, 'Fish.jpg'),
    ]);
    expect(find.textContaining('2 files in '), findsOneWidget);
    expect(find.text('1 video, 1 photo found'), findsOneWidget);
    expect(config.fields()[sourceFilesField], made.sourceFiles);
    // The files dialog takes one or several: no folder as a source.
    expect(
      [
        for (final place
            in tester
                .widget<PlaceMenuButton>(
                  find.widgetWithText(PlaceMenuButton, chooseMediaLabel),
                )
                .places)
          place.label,
      ],
      [filesPlaceLabel, photoLibraryPlaceLabel],
    );
  });

  testWidgets('the Video page: the picture, the timeline, the parts added '
      'and removed there (spec §10.168)', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    config.updateSettings({
      'fields': {sourceField: clip},
    });
    late ColorController made;
    final closing = CloseGuard(
      running: () => const [],
      stopJobs: () async {},
      killTools: () async {},
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: true),
                config: config,
                home: '/Users/diver',
                closing: closing,
              ),
              setup: (_) async {
                made = controller(
                  correct: (job) async => job.$2,
                  partsJoined: true,
                );
                await made.setLogs(logs);
                return made;
              },
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    // What the page started is done, and the page drawn again.
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    for (var i = 0; i < 4; i++) {
      await settle();
    }
    // The Color page's own line of the parts, and the way to the page:
    // the tab Edit (spec §10.225).
    expect(find.text('The whole video, 0:10'), findsOneWidget);
    final open = find.byKey(const ValueKey('tool video'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    for (var i = 0; i < 4; i++) {
      await settle();
    }
    // On a computer the tab is the Video page inside the Color page
    // (owner, 2026-12-18: "skip the edit window"; spec §10.226): the
    // Color page's tabs and Save stay, the mark goes through the whole
    // video.
    expect(find.byType(VideoPage), findsOneWidget);
    expect(find.byType(StartStopButton), findsOneWidget);
    expect(find.byKey(const ValueKey('tool color')), findsOneWidget);
    expect(made.markFree, isTrue);
    expect(find.byKey(const ValueKey('video page whole')), findsOneWidget);
    expect(find.byKey(const ValueKey('part join')), findsNothing);
    // The line holds the pictures of the video.
    final line = find.byKey(const ValueKey('video page timeline'));
    expect(tester.getSize(line).height, videoPageTimelineHeight);
    for (
      var i = 0;
      i < 60 && tester.widget<VideoTimeline>(line).pictures.isEmpty;
      i++
    ) {
      await settle();
    }
    expect(
      tester.widget<VideoTimeline>(line).pictures,
      hasLength(videoPagePictures),
    );

    Future<void> seek(double seconds) async {
      await tester.runAsync(() => made.scrubToSeconds(seconds));
      await settle();
    }

    // The dive's depth through the video lies over the ruler.
    expect(made.matchedDive, isNotNull);
    expect(made.videoDepths, isNotEmpty);
    expect(
      made.videoDepths.every((d) => d.seconds >= 0 && d.seconds <= 10),
      isTrue,
    );
    expect(
      tester.widget<VideoTimeline>(line).depths,
      hasLength(made.videoDepths.length),
    );
    // The timeline zoomed in around the mark, and out again.
    await seek(5);
    VideoTimeline shown() => tester.widget<VideoTimeline>(line);
    expect((shown().from, shown().until), (0.0, 10.0));
    await tester.tap(find.byKey(const ValueKey('timeline zoom in')));
    await settle();
    expect((shown().from, shown().until), (2.5, 7.5));
    await seek(0.5);
    // Held inside the video.
    expect((shown().from, shown().until), (0.0, 5.0));
    await tester.tap(find.byKey(const ValueKey('timeline zoom out')));
    await settle();
    expect((shown().from, shown().until), (0.0, 10.0));

    Future<void> press(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await settle();
    }

    // What the Video page says of the parts (the Color page under it
    // says the same).
    String said() => tester
        .widget<MutedText>(find.byKey(const ValueKey('video page parts')))
        .text;

    bool enabled(String key) =>
        tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).enabled;

    // A part at the mark, then a second one further on.
    await seek(1);
    // Outside every part only "Mark" is offered (spec §10.185): the
    // first press keeps the place, the next one makes the part between
    // the two (spec §10.186).
    expect(find.text('Mark'), findsOneWidget);
    expect(find.byKey(const ValueKey('split part')), findsNothing);
    expect(find.byKey(const ValueKey('remove part')), findsNothing);
    expect(find.byKey(const ValueKey('video page marked')), findsNothing);
    await press('mark part');
    expect(made.partList, isEmpty);
    expect(made.markedAt, closeTo(1, 0.05));
    expect(tester.widget<VideoTimeline>(line).marked, closeTo(1, 0.05));
    // Too near the place marked: no part of it.
    expect(enabled('mark part'), isFalse);
    expect(
      tester
          .widget<MutedText>(find.byKey(const ValueKey('video page marked')))
          .text,
      'Marked at 0:01.0',
    );
    // Forgotten, and marked again; the other end before or after it.
    await press('cancel mark');
    expect(made.markedAt, isNull);
    expect(find.byKey(const ValueKey('video page marked')), findsNothing);
    await seek(6);
    await press('mark part');
    await seek(1);
    expect(
      tester
          .widget<MutedText>(find.byKey(const ValueKey('video page marked')))
          .text,
      'Marked at 0:06.0: "Mark" makes 0:01.0 to 0:06.0',
    );
    await press('mark part');
    expect(made.markedAt, isNull);
    expect(tester.widget<VideoTimeline>(line).marked, isNull);
    expect(made.partList, [(start: 1.0, end: 6.0)]);
    expect(find.text('Part 1 of 1'), findsOneWidget);
    expect(said(), '1 part, 0:05 of 0:10');
    // The mark is in the part: the part can be split there instead (not
    // at its very start), and no second part begun.
    expect(find.byKey(const ValueKey('mark part')), findsNothing);
    expect(find.text('Split'), findsOneWidget);
    expect(enabled('split part'), isFalse);
    expect(enabled('remove part'), isTrue);
    // "Follow a subject…": under the parts (spec §10.226), for the part
    // chosen; its steps take the page's place, in the same page, and
    // "Cancel" brings the page back as it was.
    expect(find.byKey(const ValueKey('video tool follow')), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('video page follow part')))
          .data,
      'Part 1 of 1, ${made.partText}',
    );
    expect(find.text('No subject followed.'), findsOneWidget);
    await press('video page follow');
    for (
      var i = 0;
      i < 4 && find.byType(SubjectStagePage).evaluate().isEmpty;
      i++
    ) {
      await settle();
    }
    expect(find.byType(SubjectStagePage), findsOneWidget);
    expect(find.byType(VideoPage), findsOneWidget);
    expect(find.byKey(const ValueKey('split part')), findsNothing);
    await press('guided cancel');
    expect(find.byType(SubjectStagePage), findsNothing);
    // Back as it was: the parts, and following under them.
    expect(find.byKey(const ValueKey('video page follow')), findsOneWidget);
    expect(find.byKey(const ValueKey('split part')), findsOneWidget);
    expect(made.partList, [(start: 1.0, end: 6.0)]);
    await seek(8);
    await press('mark part');
    // A part between the place marked and the mark: none of it.
    await seek(0);
    expect(enabled('mark part'), isFalse);
    await seek(10);
    await press('mark part');
    expect(made.partList, [(start: 1.0, end: 6.0), (start: 8.0, end: 10.0)]);
    expect(find.text('Part 2 of 2'), findsOneWidget);
    expect(said(), '2 parts, 0:07 of 0:10');
    expect(tester.widget<VideoTimeline>(line).others, [(start: 1.0, end: 6.0)]);

    // The list beside the picture (spec §10.177, §10.226): a row a part, the chosen one marked, and a click chooses
    // a part and shows its start.
    expect(find.byKey(const ValueKey('video page list')), findsOneWidget);
    expect(find.text('0:01.0 to 0:06.0'), findsOneWidget);
    expect(find.text('0:08.0 to 0:10.0'), findsOneWidget);
    ListTile row(int index) =>
        tester.widget(find.byKey(ValueKey('video page row $index')));
    expect((row(0).selected, row(1).selected), (false, true));
    await press('video page row 0');
    expect(made.part, (start: 1.0, end: 6.0));
    expect(made.scrubSeconds, closeTo(1, 0.05));
    expect((row(0).selected, row(1).selected), (true, false));
    await press('video page row 1');
    expect(find.text('Part 2 of 2'), findsOneWidget);

    // A cut or a fade between them.
    expect(find.byKey(const ValueKey('part join')), findsOneWidget);
    await tester.tap(find.text('A fade'));
    await settle();
    expect(made.partJoin, PartJoin.fade);
    // Half a second less: 6.5 s, said as 0:07 still.
    expect(made.partList, hasLength(2));

    // The mark taken into the first part chooses it; a split there, and
    // the half removed again.
    await seek(3);
    expect(find.text('Part 1 of 2'), findsOneWidget);
    await press('split part');
    expect(find.text('Part 2 of 3'), findsOneWidget);
    await press('remove part');
    expect(made.partList, [(start: 1.0, end: 3.0), (start: 8.0, end: 10.0)]);

    // The part's ends set at the mark.
    await seek(2);
    await press('video page end here');
    expect(made.part, (start: 1.0, end: 2.0));

    // A frame on and back, and to the next part's start.
    await press('video page frame on');
    expect(made.scrubValue, 51);
    await press('video page frame back');
    expect(made.scrubValue, 50);
    await press('video page next');
    expect(made.scrubSeconds, closeTo(8, 0.05));
    expect(find.text('Part 2 of 2'), findsOneWidget);
    await press('video page previous');
    expect(made.scrubSeconds, closeTo(1, 0.05));

    // The tab Color: the mark inside the part chosen again, the parts in
    // its line.
    await seek(5);
    expect(find.byKey(const ValueKey('video page done')), findsNothing);
    await press('tool color');
    expect(find.byType(VideoPage), findsNothing);
    expect(made.markFree, isFalse);
    // Three seconds of parts, less the fade: 2.5 s, said as 0:03.
    expect(find.text('2 parts, 0:03 of 0:10'), findsOneWidget);
    expect(made.scrubSeconds, inInclusiveRange(1.0, 2.0));
    // The Color page's own line shows what was set there: the part
    // chosen, the other part, and the whole video so that both are seen
    // (owner, 2026-12-15: it showed the old selection).
    final colorLine = tester.widget<VideoTimeline>(
      find.byKey(const ValueKey('video timeline')),
    );
    expect((colorLine.partStart, colorLine.partEnd), (1.0, 2.0));
    expect(colorLine.others, [(start: 8.0, end: 10.0)]);
    expect((colorLine.from, colorLine.until), (0.0, 10.0));
    // Zoomed on the tab Color, the tab Edit shows the same stretch, and
    // back (owner, 2026-12-18: "isnt it better that all support zoom";
    // spec §10.227); the line is as high on both.
    final colorLineBox = tester.getRect(
      find.byKey(const ValueKey('video timeline')),
    );
    expect(colorLineBox.height, videoPageTimelineHeight);
    await press('timeline zoom in');
    VideoTimeline onColor() =>
        tester.widget(find.byKey(const ValueKey('video timeline')));
    final zoomed = (onColor().from, onColor().until);
    expect(zoomed.$2! - zoomed.$1, closeTo(5, 1e-9));
    await press('tool video');
    final onEdit = tester.widget<VideoTimeline>(
      find.byKey(const ValueKey('video page timeline')),
    );
    expect((onEdit.from, onEdit.until), zoomed);
    await press('tool color');
    expect((onColor().from, onColor().until), zoomed);
    await press('timeline zoom out');
    expect((onColor().from, onColor().until), (0.0, 10.0));

    // No page over the window: its close button closes the app, also on
    // the tab Edit (spec §10.226; §10.178 is a phone's now).
    expect(closing.back, isNull);
    await press('tool video');
    expect(find.byType(VideoPage), findsOneWidget);
    expect(closing.back, isNull);
    expect(made.markFree, isTrue);
    await press('tool overlays');
    expect(made.markFree, isFalse);
  });

  testWidgets('the tab Edit on a computer: the Video page inside the Color '
      'page, its tabs and Save at every size (owner, 2026-12-18; spec '
      '§10.226)', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    config.updateSettings({
      'fields': {sourceField: clip},
    });
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: true),
                config: config,
                home: '/Users/diver',
              ),
              setup: (_) async {
                final made = controller(
                  correct: (job) async => job.$2,
                  partsJoined: true,
                );
                await made.setLogs(logs);
                return made;
              },
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    for (var i = 0; i < 4; i++) {
      await settle();
    }
    final open = find.byKey(const ValueKey('tool video'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    for (var i = 0; i < 4; i++) {
      await settle();
    }
    expect(find.byType(VideoPage), findsOneWidget);
    Finder key(String name) => find.byKey(ValueKey(name));

    void inView(Size size) {
      final page = Offset.zero & size;
      for (final name in [
        'video page picture',
        'video page play',
        'video page timeline',
        'tool color',
        'tool video',
        'video page whole',
      ]) {
        final at = tester.getRect(key(name));
        expect(page.expandToInclude(at), page, reason: '$name at $at, $size');
      }
    }

    // A computer's window: the picture large, the tabs beside it, Save
    // at the foot; the parts and following in one panel, no tabs of
    // their own, no "Done" and no way back.
    expect(key('video tool parts'), findsNothing);
    expect(key('video tool follow'), findsNothing);
    expect(key('video page done'), findsNothing);
    expect(key('video page back'), findsNothing);
    expect(key('video page whole'), findsOneWidget);
    expect(key('video page follow'), findsOneWidget);
    expect(key('play written'), findsOneWidget);
    expect(find.byType(StartStopButton), findsOneWidget);
    final save = tester.getRect(find.byType(StartStopButton));
    expect(save.bottom, lessThanOrEqualTo(900));
    final picture = tester.getRect(key('video page picture'));
    expect(picture.width, greaterThan(800));
    expect(
      picture.right,
      lessThanOrEqualTo(tester.getRect(key('video page panel')).left),
    );
    inView(const Size(1440, 900));
    expect(key('mark part'), findsOneWidget);

    // The smallest window: the same tabs, everything in view.
    tester.view.physicalSize = const Size(1100, 720);
    await settle();
    expect(tester.takeException(), isNull);
    inView(const Size(1100, 720));

    // Narrow: the tabs under the picture, the page scrolls.
    tester.view.physicalSize = const Size(700, 900);
    await settle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(key('tool video')).top,
      greaterThan(tester.getRect(key('video page timeline')).bottom),
    );
  });

  testWidgets('the Video page on a phone: one part, no joining', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late ColorController c;
    await tester.runAsync(() async {
      c = controller(correct: (job) async => job.$2);
      await c.setSource(clip);
      c.markFree = true;
      await c.scrubToSeconds(2);
      c.addPartHere();
      await pumpEventQueue();
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: VideoPage(
            controller: c,
            desktop: false,
            beginStage: () async => null,
            endStage: (stage, unwatch, {required keep}) {},
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    // Nothing runs off the narrow page.
    expect(tester.takeException(), isNull);
    expect(find.text('Part 1 of 1'), findsOneWidget);
    // The picture keeps its size whatever is marked: the part's line and
    // the buttons have a box of one height (owner, 2026-12-17; spec
    // §10.208).
    double lineTop() => tester.getTopLeft(find.byType(VideoTimeline)).dy;
    final top = lineTop();
    // And every button its place, greyed where it has nothing to do
    // (owner, 2026-12-17: they "are jumping around"; spec §10.209).
    List<Rect> places() => [
      for (final name in [
        'cancel mark',
        'remove part',
        'video page start here',
        'video page end here',
        'video page follow',
        'video page follow off',
        'play written',
      ])
        tester.getRect(find.byKey(ValueKey(name))),
      tester.getRect(
        find.byWidgetPredicate(
          (w) =>
              w.key == const ValueKey('mark part') ||
              w.key == const ValueKey('split part'),
        ),
      ),
    ];
    final stood = places();
    for (final word in ['Follow', 'Remove', 'Split']) {
      expect(find.text(word), findsOneWidget);
    }
    expect(
      tester.getSize(find.byKey(const ValueKey('video page controls'))).height,
      videoPageControlsHeight,
    );
    c.removePart();
    await tester.pump();
    expect(find.byKey(const ValueKey('video page whole')), findsOneWidget);
    expect(lineTop(), top);
    expect(places(), stood);
    c.markHere();
    await tester.pump();
    expect(find.text('Marked at 0:02.0'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(lineTop(), top);
    expect(places(), stood);
    c
      ..cancelMark()
      ..addPartHere();
    await tester.pump();
    expect(find.text('Part 1 of 1'), findsOneWidget);
    expect(lineTop(), top);
    expect(places(), stood);
    // A small phone: nothing runs off the page.
    tester.view.physicalSize = const Size(320, 568);
    await tester.pump();
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(390, 800);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('video page one part')), findsOneWidget);
    expect(find.byKey(const ValueKey('part join')), findsNothing);
    // Outside the part: no second one here.
    await tester.runAsync(() => c.scrubToSeconds(9));
    await tester.pump();
    expect(
      tester
          .widget<ButtonStyleButton>(find.byKey(const ValueKey('mark part')))
          .enabled,
      isFalse,
    );
    expect(
      tester.widget<VideoTimeline>(find.byType(VideoTimeline)).pictures.length,
      lessThanOrEqualTo(videoPagePicturesPhone),
    );

    // Two fingers on the timeline zoom it, and move neither the mark nor
    // the part (spec §10.181).
    VideoTimeline line() => tester.widget(find.byType(VideoTimeline));
    expect((line().from, line().until), (0.0, 10.0));
    final at = c.scrubSeconds;
    final part = c.part;
    final box = tester.getRect(
      find.byKey(const ValueKey('video page timeline touch')),
    );
    final one = await tester.startGesture(
      box.center - const Offset(20, 0),
      pointer: 11,
    );
    final two = await tester.startGesture(
      box.center + const Offset(20, 0),
      pointer: 12,
    );
    await two.moveTo(box.center + const Offset(100, 0));
    await tester.pump();
    // The fingers three times as far apart: three times as close.
    expect(line().until! - line().from, closeTo(10 / 3, 0.01));
    await one.up();
    await two.up();
    await tester.pump();
    expect(c.scrubSeconds, at);
    expect(c.part, part);

    // The phone on its side (sketch P2): the picture, one row to play
    // and step by with the timeline, and the way back; the parts'
    // buttons beside the picture (owner on the iPhone, 2026-12-17: on
    // its side "no buttons are visible"; spec §10.213).
    tester.view.physicalSize = const Size(800, 390);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('video page on its side')), findsOne);
    final side = find.byKey(const ValueKey('video page side controls'));
    for (final name in ['cancel mark', 'remove part', 'video page follow']) {
      expect(
        find.descendant(of: side, matching: find.byKey(ValueKey(name))),
        findsOneWidget,
        reason: name,
      );
    }
    expect(
      find.descendant(
        of: side,
        matching: find.byWidgetPredicate(
          (w) =>
              w.key == const ValueKey('mark part') ||
              w.key == const ValueKey('split part'),
        ),
      ),
      findsOneWidget,
    );
    // A small phone on its side: nothing runs off the page.
    tester.view.physicalSize = const Size(568, 320);
    await tester.pump();
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(800, 390);
    await tester.pump();
    expect(find.byKey(const ValueKey('video page play')), findsOneWidget);
    expect(find.byKey(const ValueKey('video page back')), findsOneWidget);
    expect(find.byType(VideoTimeline), findsOneWidget);
    expect(find.text('1 part, 0:05 of 0:10'), findsOneWidget);
    tester.view.physicalSize = const Size(390, 800);
    await tester.pump();
    expect(find.byKey(const ValueKey('mark part')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('on screen: the preview, the picker, the controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    config.updateSettings({
      'fields': {sourceField: clip},
    });
    final opened = <Uri>[];
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: true),
                config: config,
                home: '/Users/diver',
              ),
              setup: (_) async {
                made = controller();
                await made.setLogs(logs);
                return made;
              },
              open: (what) async {
                opened.add(what);
                return true;
              },
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    // The picture, and the tools as tabs beside it (spec §10.223).
    expect(find.byKey(const ValueKey('tool files')), findsOneWidget);
    // No logs folder of the user's own: the way to the Dive Logs page,
    // on the tab Overlays with the dive.
    await tester.tap(find.byKey(const ValueKey('tool overlays')));
    await tester.pump();
    expect(find.text('Dive logs'), findsNothing);
    expect(find.text(diveLogsButtonLabel), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tool color')));
    await tester.pump();
    expect(find.text('1 video found'), findsOneWidget);
    // The preview's picture (the looks have small ones of their own).
    final shownImage = find.descendant(
      of: find.byKey(const ValueKey('preview')),
      matching: find.byType(RawImage),
    );
    expect(shownImage, findsOneWidget);
    expect(made.matchedDive, isNotNull);

    // A press held on the picture shows the original; let go, and the
    // corrected one is back.
    final hold = await tester.startGesture(tester.getCenter(shownImage));
    await tester.pump(originalHold ~/ 2);
    expect(made.showOriginal, isFalse);
    await tester.pump(originalHold);
    expect(made.showOriginal, isTrue);
    expect(find.text('Original'), findsOneWidget);
    expect(tester.widget<RawImage>(shownImage).image, same(made.originalImage));
    await hold.up();
    await tester.pumpAndSettle();
    expect(made.showOriginal, isFalse);
    expect(find.text('Original'), findsNothing);
    expect(tester.widget<RawImage>(shownImage).image, same(made.previewImage));

    await tester.tap(find.byKey(const ValueKey('tool overlays')));
    await tester.pump();
    await tester.tap(find.text('+ Add Overlay…'));
    await tester.pumpAndSettle();
    expect(find.text('Add Overlay'), findsOneWidget);
    expect(find.text('Overlay brand'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Add'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    expect(made.overlays, hasLength(1));
    final label = made.overlays.single.label;
    expect(find.text(label), findsOneWidget);
    // Each row has its own way out; no "Remove Selected".
    expect(find.text('Remove Selected'), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Remove this overlay'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(made.overlays, isEmpty);
    expect(find.text(label), findsNothing);
    // The tabs at the top of the page, Save at the foot of the panel
    // beside the picture (spec §10.223).
    expect(tester.getTopLeft(find.byKey(const ValueKey('tool color'))).dy, 0);
    final saveButton = tester.getRect(find.text('Save 1 file'));
    expect(saveButton.bottom, greaterThan(1100 - 60));
    expect(
      saveButton.left,
      greaterThan(tester.getRect(find.byKey(const ValueKey('preview'))).right),
    );
    // On a computer too the clock offset is one row, opened to its
    // controls.
    expect(find.text('+1m'), findsNothing);
    await tester.ensureVisible(find.text('Clock offset'));
    await tester.tap(find.text('Clock offset'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('+1m'));
    await tester.tap(find.text('+1m'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(made.offsetSeconds, 60);

    // The size is a list of sizes alone, on its tab; the shape is on
    // the tab "Crop" (spec §10.75, §10.223), and the picture is moved and
    // zoomed on the preview itself (spec §10.78).
    await tester.tap(find.byKey(const ValueKey('tool size')));
    await tester.pump();
    expect(find.byKey(const ValueKey('output size')), findsOneWidget);
    expect(find.byKey(const ValueKey('picture shape')), findsNothing);
    // One line for where the video stands and the part of it to keep
    // (spec §10.126), on a computer too: no plain sliders for a video.
    final timeline = find.byKey(const ValueKey('video timeline'));
    expect(timeline, findsOneWidget);
    expect(find.byKey(const ValueKey('scrub')), findsNothing);
    await tester.ensureVisible(timeline);
    await tester.pump();
    final line = tester.getRect(timeline);
    // A touch half way along a ten-second clip: five seconds in.
    await tester.tapAt(line.center);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(made.scrubSeconds, closeTo(5, 0.1));
    // The end's handle dragged to the middle: the part is the first half.
    expect(made.trimmed, isFalse);
    // The part's buttons are there before a part is set, switched off:
    // the page is as high with a part as without (owner, 2026-11-29: it
    // jumped when one was set).
    for (final name in ['part earlier', 'part later', 'whole video']) {
      expect(
        tester.widget<IconButton>(find.byKey(ValueKey(name))).onPressed,
        isNull,
        reason: name,
      );
    }
    final earlier = find.byKey(const ValueKey('part earlier'));
    final placed = tester.getRect(earlier);
    final lineBefore = tester.getRect(timeline);
    await tester.dragFrom(
      Offset(line.right - 4, line.center.dy),
      Offset(-line.width / 2 + 4, 0),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(made.trimmed, isTrue);
    expect(made.part.start, 0);
    expect(made.part.end, closeTo(5, 0.2));
    // Nothing moved up or down: the line stands where it stood, and the
    // buttons at their height (the text before them is longer now).
    expect(tester.getRect(timeline), lineBefore);
    expect(tester.getRect(earlier).top, placed.top);
    expect(tester.getRect(earlier).height, placed.height);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('whole video')))
          .onPressed,
      isNotNull,
    );
    expect(made.timelineView.until, closeTo(10, 0.01));
    made.clearPart();
    await tester.pump();
    // The start first, then the end (owner on the Mac, 2026-11-29: the
    // end would not move once the start was set).
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
    }

    var now = tester.getRect(timeline);
    await tester.dragFrom(
      Offset(now.left + 4, now.center.dy),
      Offset(now.width * 0.3, 0),
    );
    await settle();
    expect(made.part.start, closeTo(3, 0.3));
    expect(made.part.end, 10);
    now = tester.getRect(timeline);
    final endX =
        now.left +
        (made.part.end - made.timelineView.from) /
            (made.timelineView.until - made.timelineView.from) *
            now.width;
    await tester.dragFrom(
      Offset(endX - 4, now.center.dy),
      Offset(-now.width * 0.3, 0),
    );
    await settle();
    expect(made.part.end, lessThan(9));
    // Each end has its time and its buttons (0.2 fixing FIX9): a tap is
    // a second, held a frame, and "here" is the frame shown.
    made.setPart(3, 8);
    await settle();
    Finder button(String name) => find.byKey(ValueKey(name));
    expect(find.text('Start 0:03.0'), findsOneWidget);
    expect(find.text('End 0:08.0'), findsOneWidget);
    expect(find.text('5.0 s'), findsOneWidget);
    await tester.tap(button('part start later'));
    await settle();
    expect(made.part.start, closeTo(4, 1e-9));
    await tester.tap(button('part end earlier'));
    await settle();
    expect(made.part.end, closeTo(7, 1e-9));
    await tester.longPress(button('part earlier'));
    await settle();
    expect(made.part.start, closeTo(4 - made.frameSeconds, 1e-9));
    await made.scrubToSeconds(5);
    await tester.pump();
    await tester.tap(button('part end here'));
    await settle();
    expect(made.part.end, closeTo(5, 0.05));
    expect(find.text('End 0:05.0'), findsOneWidget);
    expect(
      tester.widget<IconButton>(button('part end here')).onPressed,
      isNull,
    );
    // On a computer the arrow keys move the end moved last, a second,
    // with Shift a frame (0.2 fixing FIX9); its time stands out.
    expect(made.partEndMoved, isTrue);
    await tester.tap(button('part earlier'));
    await settle();
    expect(made.partEndMoved, isFalse);
    final startAt = made.part.start;
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('part start text')))
          .style!
          .fontWeight,
      FontWeight.w600,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle();
    expect(made.part.start, closeTo(startAt - 1, 1e-9));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle();
    expect(made.part.start, closeTo(startAt - 1 + made.frameSeconds, 1e-9));
    expect(made.part.end, closeTo(5, 0.05));
    made.clearPart();
    await tester.pump();
    // The picture at its own shape, as wide as its card holds it: the box
    // and the pointer are scaled by that width (owner, 2026-11-19: the
    // column's width squeezed the picture, and the box went off it more
    // the further right it was).
    final shown = tester.getSize(find.byKey(const ValueKey('preview')));
    expect(
      shown.width / shown.height,
      closeTo(made.viewWidth / made.viewHeight, 0.01),
    );
    await tester.tap(find.byKey(const ValueKey('tool crop')));
    await tester.pump();
    await tester.ensureVisible(find.text('Portrait 9:16'));
    await tester.tap(find.text('Portrait 9:16'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(made.pictureShape, ShareShape.portraitCropped);
    expect(made.cropFrame, isNotNull);
    expect(made.cropAt, 0.5);
    // The picture dragged to the right: the window is at its left end.
    // A drag moves it by shares of the picture's width, which on a
    // computer is as wide as the window lets it be (spec §10.223): one
    // and a half times that width is past the end.
    final preview = find.byKey(const ValueKey('preview'));
    await tester.ensureVisible(preview);
    await tester.drag(preview, Offset(tester.getSize(preview).width * 1.5, 0));
    await tester.pump();
    expect(made.cropAt, 0);
    // Smaller with the slider, and then it goes up and down too.
    expect(made.cropSize, 1);
    // A fifth of the slider (on the tab "Crop", spec §10.223): in, and
    // still room to go further in.
    final zoom = find.byKey(const ValueKey('crop zoom'));
    await tester.ensureVisible(zoom);
    await tester.drag(zoom, Offset(tester.getSize(zoom).width / 5, 0));
    await tester.pump();
    expect(made.cropSize, lessThan(0.9));
    expect(made.cropSize, greaterThan(minCropSize));
    expect(made.cropAtY, 0.5);
    await tester.ensureVisible(preview);
    await tester.drag(
      preview,
      Offset(0, -tester.getSize(preview).height * 1.5),
    );
    await tester.pump();
    expect(made.cropAtY, 1);
    // Two fingers apart: further in.
    final sizeBefore = made.cropSize;
    final middle = tester.getCenter(preview);
    final one = await tester.startGesture(
      middle - const Offset(20, 0),
      pointer: 91,
    );
    final two = await tester.startGesture(
      middle + const Offset(20, 0),
      pointer: 92,
    );
    await one.moveBy(const Offset(-20, 0));
    await two.moveBy(const Offset(20, 0));
    await one.up();
    await two.up();
    await tester.pump();
    expect(made.cropSize, lessThan(sizeBefore));
    expect(made.outputSizeChoice!.cut.size, made.cropSize);
    made.outputSize = instagramSizeLabel;
    expect(made.outputSizeChoice!.share!.cropSize, made.cropSize);
    // The bars keep the whole picture: no window.
    await tester.ensureVisible(find.text('Portrait with bars'));
    await tester.tap(find.text('Portrait with bars'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('crop zoom')), findsNothing);
    expect(
      find.textContaining('Portrait, the whole picture between bars'),
      findsOneWidget,
    );

    // A run that wrote one file: "Open" and "Show in folder" under how
    // it ended (0.2 fixing FIX10).
    expect(find.byKey(const ValueKey('open written')), findsNothing);
    engine.results = const [
      (
        file: 'clip.mp4',
        status: FileStatus.done,
        error: null,
        path: '/out/clip_color.mp4',
      ),
    ];
    made.setOutput('/out');
    await tester.runAsync(made.startOrStop);
    await tester.pump();
    final open = find.byKey(const ValueKey('open written'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('show written')));
    await tester.pump();
    expect(opened, [Uri.file('/out/clip_color.mp4'), Uri.file('/out')]);
    // Moved into Photos by the page (a Mac): nothing is left to open,
    // and the two buttons go (owner, 2026-12-02).
    made.forgetWritten();
    await tester.pump();
    expect(made.writtenFile, isNull);
    expect(open, findsNothing);
    expect(find.byKey(const ValueKey('show written')), findsNothing);
  });
  testWidgets('a computer\'s page: the picture as large as the window '
      'lets it be, the tools as tabs beside it, the overlays on a tab of '
      'their own at every height (owner, 2026-12-18; spec §10.223)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    config.updateSettings({
      'fields': {sourceField: clip, outputField: '/out'},
    });
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: true),
                config: config,
                home: '/Users/diver',
              ),
              setup: (_) async {
                made = controller(correct: (job) async => job.$2);
                await made.setLogs(logs);
                return made;
              },
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    Finder key(String name) => find.byKey(ValueKey(name));
    Set<String> tabs() => {
      for (final tool in const [
        'color',
        'overlays',
        'crop',
        'video',
        'size',
        'files',
      ])
        if (key('tool $tool').evaluate().isNotEmpty) tool,
    };

    // Tall: the overlays and the dive on their tab all the same ("it
    // should be a tab"); Save at the panel's foot, where the results go
    // over it.
    expect(tabs(), {'color', 'overlays', 'crop', 'video', 'size', 'files'});
    expect(find.text('+ Add Overlay…'), findsNothing);
    expect(find.text('Clock offset'), findsNothing);
    expect(find.text('Saved to /out'), findsOneWidget);
    expect(find.text('Save 1 file'), findsOneWidget);
    // Natural, Strong and Warm, by those names; vivid, now the same as
    // Strong, is left out (spec §10.270).
    for (final name in ColorController.bundledLooks) {
      expect(key('look $name'), findsOneWidget, reason: name);
    }
    expect(key('look vivid'), findsNothing);
    for (final label in ['Natural', 'Strong', 'Warm']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    await tester.tap(key('look ${ColorController.lookOff}'));
    await tester.pump();
    expect(made.colorChecked, isFalse);
    await tester.tap(key('look warm'));
    await tester.pump();
    expect(made.colorChecked, isTrue);
    expect(made.colorProfile, 'warm');
    // The picture: wider than the page's old column (760), at its own
    // shape, left of the panel.
    final picture = tester.getRect(key('preview'));
    expect(picture.width, greaterThan(760));
    expect(
      picture.width / picture.height,
      closeTo(made.viewWidth / made.viewHeight, 0.01),
    );
    expect(picture.right, lessThan(tester.getRect(key('tool color')).left));
    // The Files tab: what was chosen, where the results go, how they are
    // written.
    await tester.tap(key('tool files'));
    await tester.pump();
    for (final text in [
      'Output filename',
      'Skip if target exists',
      'Hardware acceleration',
      '/out',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('+ Add Overlay…'), findsNothing);
    // The dive under the picture goes to where the dive is.
    await tester.tap(key('dive chip'));
    await tester.pump();
    expect(find.text('+ Add Overlay…'), findsOneWidget);
    expect(find.text('Clock offset'), findsOneWidget);
    expect(find.text('Output filename'), findsNothing);
    await tester.tap(key('tool color'));
    await tester.pump();

    // Lower: the same tabs.
    tester.view.physicalSize = const Size(1400, 800);
    await _settleReal(tester);
    expect(tester.takeException(), isNull);
    expect(tabs(), {'color', 'overlays', 'crop', 'video', 'size', 'files'});
    expect(find.text('+ Add Overlay…'), findsNothing);
    await tester.tap(key('dive chip'));
    await tester.pump();
    expect(find.text('+ Add Overlay…'), findsOneWidget);
    expect(find.text('Clock offset'), findsOneWidget);
    // The page and everything under the picture in view.
    final page = Offset.zero & const Size(1400, 800);
    for (final name in [
      'preview',
      'preview play',
      'video timeline',
      'parts line',
      'tool files',
    ]) {
      final at = tester.getRect(key(name));
      expect(page.expandToInclude(at), page, reason: '$name at $at');
    }
    expect(
      page.expandToInclude(tester.getRect(find.text('Save 1 file'))),
      page,
    );

    // Narrower than a computer's window: the tools under the picture,
    // the page scrolls, nothing overflows.
    tester.view.physicalSize = const Size(700, 900);
    await _settleReal(tester);
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(key('tool color')).top,
      greaterThan(tester.getRect(key('preview')).bottom),
    );
  });

  testWidgets('a computer\'s page, every log removed: a press on "No dive '
      'matched" asks Garmin, on the overlays\' tab already too (owner on '
      'Windows, 2026-12-21; spec §10.245)', (tester) async {
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    config.updateSettings({
      'fields': {sourceField: clip, outputField: '/out'},
    });
    final asked = <String>[];
    final secrets = MemorySecretStore()..held[garminKeySecret] = 'key';
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: true),
                config: config,
                home: '/Users/diver',
                dataDir: () => Directory(p.join(media, 'data')),
                secrets: secrets,
                garmin: GarminClient(
                  send: (request) async {
                    final last = request.uri.path.split('/').last;
                    asked.add(last);
                    return (
                      status: 200,
                      body: utf8.encode(last == 'token' ? 'a.b.c' : '[]'),
                    );
                  },
                ),
              ),
              setup: (_) async => controller(correct: (job) async => job.$2),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    final chip = find.byKey(const ValueKey('dive chip'));
    expect(
      find.descendant(
        of: chip,
        matching: find.text('No dive matched to this file'),
      ),
      findsOneWidget,
    );
    expect(asked, isEmpty);
    await tester.tap(chip);
    await _settleReal(tester);
    await _settleReal(tester);
    expect(asked, ['token', 'activities']);
    // What came of it is in view.
    final said = tester.getRect(find.text(garminNoneText));
    expect(said.bottom, lessThan(800));
    expect(said.top, greaterThan(0));
    expect(find.text(garminNoneText).hitTestable(), findsOneWidget);
    // On that tab already: asked again.
    await tester.tap(chip);
    await _settleReal(tester);
    await _settleReal(tester);
    expect(asked, ['token', 'activities', 'activities']);
  });

  testWidgets('on a phone: "Open" after a run of one file, no folder to '
      'show (0.2 fixing FIX10)', (tester) async {
    tester.view.physicalSize = const Size(420, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    config.updateSettings({
      'fields': {sourceField: clip},
    });
    final opened = <String>[];
    final inSystem = <Uri>[];
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: false),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
                dataDir: () => Directory(p.join(tmp.path, 'data')),
              ),
              setup: (_) async =>
                  made = controller()..setOutput(p.join(tmp.path, 'out')),
              phone: true,
              open: (what) async {
                inSystem.add(what);
                return true;
              },
              openSaved: (path) async {
                opened.add(path);
                return true;
              },
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    // One video: the tab "Video" has no panel, it opens the Video page
    // (owner, 2026-12-17; spec §10.206 (c)).
    expect(find.byType(VideoPage), findsNothing);
    // Under the picture: play and the line, which moves the mark only;
    // a frame's step and the parts are on that page (owner, 2026-12-17;
    // spec §10.209).
    expect(find.byKey(const ValueKey('preview play')), findsOneWidget);
    expect(find.byKey(const ValueKey('preview frame back')), findsNothing);
    expect(find.byKey(const ValueKey('preview frame on')), findsNothing);
    expect(
      tester
          .widget<VideoTimeline>(find.byKey(const ValueKey('video timeline')))
          .onPart,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('tool video')));
    await _settleReal(tester);
    expect(find.byType(VideoPage), findsOneWidget);
    Navigator.of(
      tester.element(find.byType(VideoPage)),
      rootNavigator: true,
    ).pop();
    await _settleReal(tester);
    expect(find.byType(VideoPage), findsNothing);
    expect(find.byKey(const ValueKey('looks')), findsOneWidget);
    // The phone on its side (the page's room on a Galaxy S25, and a
    // small phone's): the whole picture with play under it, every tool
    // and Save in view at once, Save beside the picture (owner,
    // 2026-12-17: "all settings are not visible", "the whole video
    // screen is not visible either").
    for (final size in const [Size(780, 290), Size(700, 260), Size(600, 300)]) {
      tester.view.physicalSize = size;
      await _settleReal(tester);
      expect(tester.takeException(), isNull, reason: '$size');
      final page = Offset.zero & size;
      for (final key in [
        'preview play',
        'video timeline',
        'tool color',
        'tool overlays',
        'tool crop',
        'tool video',
        'tool size',
      ]) {
        final at = tester.getRect(find.byKey(ValueKey(key)));
        expect(page.expandToInclude(at), page, reason: '$key at $at of $size');
      }
      // Each tab's name on one line, however narrow the tab.
      for (final name in ['Color', 'Overlays', 'Crop', 'Edit', 'Size']) {
        final tabs = find.byKey(const ValueKey('tool overlays'));
        final label = find.descendant(
          of: find.ancestor(of: tabs, matching: find.byType(Row)).first,
          matching: find.text(name),
        );
        expect(tester.getSize(label).height, lessThan(20), reason: name);
      }
      final save = tester.getRect(find.text('Save 1 file'));
      expect(page.expandToInclude(save), page, reason: 'Save of $size');
      expect(
        save.left,
        greaterThan(
          tester.getRect(find.byKey(const ValueKey('looks'))).left - 20,
        ),
      );
    }
    tester.view.physicalSize = const Size(420, 1800);
    await _settleReal(tester);
    engine.results = const [
      (
        file: 'clip.mp4',
        status: FileStatus.done,
        error: null,
        path: '/work/clip_color.mp4',
      ),
    ];
    await tester.runAsync(made.startOrStop);
    await tester.pump();
    expect(made.writtenFile, '/work/clip_color.mp4');
    final open = find.byKey(const ValueKey('open written'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pump();
    // The phone's own viewer is asked, not a file address; and the file
    // is in an album, so there is no folder to show.
    expect(opened, ['/work/clip_color.mp4']);
    expect(inSystem, isEmpty);
    expect(find.byKey(const ValueKey('show written')), findsNothing);

    // Several videos: the file shown and a step to the next (owner,
    // 2026-12-18: "I can only view the first one in the player"; spec
    // §10.229). One video had none.
    expect(find.byKey(const ValueKey('preview file')), findsNothing);
    final reef = p.join(media, 'Reef.MP4');
    File(reef).writeAsStringSync('x');
    await tester.runAsync(() => made.setSourceFiles([clip, reef]));
    await _settleReal(tester);
    expect(find.text('Abyss.MP4 · 1 of 2'), findsOneWidget);
    final on = find.byKey(const ValueKey('preview file on'));
    await tester.ensureVisible(on);
    await tester.tap(on);
    await _settleReal(tester);
    expect(find.text('Reef.MP4 · 2 of 2'), findsOneWidget);
    expect(made.videoName, 'Reef.MP4');
    expect(find.byKey(const ValueKey('preview play')), findsOneWidget);
    // A finger swiped across the picture steps too, back and on (owner,
    // 2026-12-23); a short or upward one does not.
    final preview = find.byKey(const ValueKey('preview'));
    await tester.ensureVisible(preview);
    await tester.drag(preview, const Offset(30, 0));
    await _settleReal(tester);
    expect(find.text('Reef.MP4 · 2 of 2'), findsOneWidget);
    await tester.drag(preview, const Offset(40, 120));
    await _settleReal(tester);
    expect(find.text('Reef.MP4 · 2 of 2'), findsOneWidget);
    await tester.drag(preview, const Offset(150, 10));
    await _settleReal(tester);
    expect(find.text('Abyss.MP4 · 1 of 2'), findsOneWidget);
    await tester.drag(preview, const Offset(-150, 0));
    await _settleReal(tester);
    expect(find.text('Reef.MP4 · 2 of 2'), findsOneWidget);
  });

  test('no log kept, a Garmin key: the files\' times are read for the '
      'offer to look at Garmin (spec §10.151)', () async {
    config.updateSettings({
      'fields': {sourceField: clip},
    });
    final made = controller();
    addTearDown(made.dispose);
    await made.refreshPreview();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // No log: nothing is matched and no dates are read.
    expect(made.diveMatches, isNull);
    expect(made.garminMatches, isNull);
    // With a key kept the page asks for them.
    made.datesWithoutLogs = true;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(made.diveMatches, isNull);
    final matches = made.garminMatches!;
    expect((matches.files, matches.unmatched), (1, 1));
    expect(matches.rows.single.dive, isNull);
  });

  test('the looks: the frame shown, small, for no correction and for '
      'each profile, made when the page asks (spec §10.206)', () async {
    config.updateSettings({
      'fields': {sourceField: clip},
    });
    final made = controller();
    addTearDown(made.dispose);
    await made.refreshPreview();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(made.lookList.first, ColorController.lookOff);
    // Not asked for: nothing is worked out.
    expect(made.lookImage(ColorController.lookOff), isNull);
    made.wantLooks = true;
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    for (final name in made.lookList) {
      final image = made.lookImage(name);
      expect(image, isNotNull, reason: name);
      expect(
        math.max(image!.width, image.height),
        ColorController.lookSide,
        reason: name,
      );
    }
    // The look chosen is the profile, or "Off" with the correction off.
    made.look = ColorController.lookOff;
    expect(made.colorChecked, isFalse);
    expect(made.look, ColorController.lookOff);
    made.look = made.colorProfileList.first;
    expect(made.colorChecked, isTrue);
    expect(made.colorProfile, made.colorProfileList.first);
    // "Auto", Natural, Strong and Warm; vivid, now Strong, is left out
    // unless it is the profile chosen (owner, 2026-12-26; spec §10.270).
    made.colorProfile = autoProfileName;
    expect(made.lookList, [
      ColorController.lookOff,
      autoProfileName,
      ...ColorController.bundledLooks,
    ]);
    made.colorProfile = 'vivid';
    expect(made.lookList, [
      ColorController.lookOff,
      autoProfileName,
      ...ColorController.bundledLooks,
      'vivid',
    ]);
    made.colorProfile = autoProfileName;
  });

  test('a fresh install: a phone starts on "Auto", a computer on the '
      'first profile; a profile saved stays (owner, 2026-12-18; spec '
      '§10.218)', () {
    final computer = controller();
    addTearDown(computer.dispose);
    expect(computer.colorProfile, computer.colorProfileList.first);
    final phone = controller(firstProfile: autoProfileName);
    addTearDown(phone.dispose);
    expect(phone.colorProfile, autoProfileName);
    // Off, Auto, Natural, Strong and Warm from the start.
    expect(phone.lookList, [
      ColorController.lookOff,
      autoProfileName,
      ...ColorController.bundledLooks,
    ]);
    config.updateSettings({
      'fields': {colorProfileField: 'punchy'},
    });
    final saved = controller(firstProfile: autoProfileName);
    addTearDown(saved.dispose);
    expect(saved.colorProfile, 'punchy');
  });

  test('the preview\'s height: more of a phone on its side', () {
    // Upright, 42 % of the height (owner, 2026-11-18); on its side that
    // left 164 points of 390, now 80 % (owner, 2026-11-24).
    expect(previewRoom(const Size(390, 844), phone: true), 844 * 0.42);
    expect(previewRoom(const Size(844, 390), phone: true), 390 * 0.8);
    expect(previewRoom(const Size(1400, 1000), phone: false), 700);
  });

  testWidgets('on a phone, nothing chosen: the tools at once, the page '
      '"Choose your photos and videos" is off for now (spec §10.210)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: false),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
                dataDir: () => Directory(p.join(tmp.path, 'data')),
              ),
              setup: (_) async => controller(),
              phone: true,
              pickMedia: () async => const [],
              pickFiles: () async => const [],
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Choose your photos and videos'), findsNothing);
    expect(find.text('No photos or videos chosen yet'), findsOneWidget);
    expect(find.text('Select media'), findsOneWidget);
    expect(find.byKey(const ValueKey('tool color')), findsOneWidget);
    // Nothing to show yet: the app's icon in the picture's place and in
    // each profile's box, not black (owner, 2026-12-17).
    expect(find.byKey(const ValueKey('preview empty')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('looks')),
        matching: find.byType(AppIconMark),
      ),
      findsWidgets,
    );
    // Upright, the tools under the picture are low: the tabs, and the
    // profiles' pictures wider than high (owner on the Galaxy S25,
    // 2026-12-31; spec §10.289).
    expect(tester.getSize(find.byKey(const ValueKey('tool color'))).height, 44);
    expect(tester.getSize(find.byKey(const ValueKey('looks'))).height, 62);
    expect(
      tester.getSize(find.byKey(const ValueKey('look default'))),
      const Size(60, 62),
    );
    expect(find.text('Save'), findsOneWidget);

    // An iPad's width: the tools beside the picture, at their full size.
    tester.view.physicalSize = const Size(1024, 768);
    await tester.pump();
    await _settleReal(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(const ValueKey('tool color'))).height, 64);
    expect(tester.getSize(find.byKey(const ValueKey('looks'))).height, 92);
  });

  testWidgets('on a phone: picked from the library, no folders', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // What the library's picker hands over: copies in its own cache, two
    // of them with the same name.
    final picked = [
      for (final (folder, name) in [
        ('a', 'Reef.MP4'),
        ('a', 'Fish.jpg'),
        ('b', 'Fish.jpg'),
      ])
        (File(p.join(tmp.path, 'cache', folder, name))
              ..createSync(recursive: true)
              ..writeAsStringSync('x'))
            .path,
    ];
    final fromCard =
        (File(p.join(tmp.path, 'inbox', 'Wreck.mp4'))
              ..createSync(recursive: true)
              ..writeAsStringSync('x'))
            .path;
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: false),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
                dataDir: () => Directory(p.join(tmp.path, 'data')),
              ),
              setup: (_) async =>
                  made = controller()..setOutput(p.join(tmp.path, 'out')),
              phone: true,
              startPage: true,
              pickMedia: () async => picked,
              pickFiles: () async => [fromCard],
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    expect(find.text('Source'), findsNothing);
    expect(find.text('Output filename'), findsNothing);
    expect(find.text('Hardware acceleration'), findsNothing);
    expect(find.textContaining('No dive logs kept yet'), findsOneWidget);
    // What happens to the originals is behind a mark, not a line of the
    // page (owner, 2026-12-17; spec §10.205).
    expect(find.textContaining('originals are left'), findsNothing);
    expect(
      tester.widget<InfoTip>(find.byKey(const ValueKey('saved tip'))).text,
      contains('the originals are left as they are'),
    );
    expect(find.textContaining('Zoom in with'), findsNothing);
    // Nothing chosen: the page asks for the photos and videos, and shows
    // no picture and no tools yet (spec §10.206).
    expect(find.text('Choose your photos and videos'), findsOneWidget);
    expect(find.text('Live preview'), findsNothing);
    expect(find.byKey(const ValueKey('tool color')), findsNothing);
    expect(find.textContaining('Save'), findsNothing);

    // Two buttons at the start; "Select media", which asks where from,
    // once something is chosen.
    Future<void> pickFrom(String place) async {
      final start = find.byKey(
        ValueKey(place == fromLibraryLabel ? 'pick library' : 'pick files'),
      );
      if (start.evaluate().isEmpty) {
        await tester.tap(find.text('Select media'));
        await tester.pumpAndSettle();
      }
      await tester.runAsync(() async {
        await tester.tap(
          start.evaluate().isEmpty
              ? find.widgetWithText(MenuItemButton, place)
              : start,
        );
        // The choice is acted on once the menu has closed.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await _settleReal(tester);
    }

    await pickFrom(fromLibraryLabel);
    // Moved into a working folder of the app, which is the source now.
    expect(p.basename(made.sourceText), startsWith('uwmedia_picked_'));
    expect(Directory(made.sourceText).listSync(), hasLength(3));
    expect(find.text('1 video, 2 photos found'), findsOneWidget);

    // The picture with one tool's controls under it: Color first, with a
    // look for no correction and one for each profile.
    expect(find.text('Choose your photos and videos'), findsNothing);
    expect(find.byKey(const ValueKey('looks')), findsOneWidget);
    expect(made.colorChecked, isTrue);
    await tester.tap(find.byKey(const ValueKey('look Off')));
    await tester.pump();
    expect(made.colorChecked, isFalse);
    await tester.tap(
      find.byKey(ValueKey('look ${made.colorProfileList.first}')),
    );
    await tester.pump();
    expect(made.colorChecked, isTrue);
    expect(made.colorProfile, made.colorProfileList.first);
    // Several files: no part of a video to set.
    expect(find.byKey(const ValueKey('tool video')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tool size')));
    await tester.pump();
    expect(find.byKey(const ValueKey('looks')), findsNothing);
    expect(find.widgetWithText(ChoiceChip, originalSizeLabel), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tool crop')));
    await tester.pump();
    expect(find.widgetWithText(ChoiceChip, 'As shot'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tool overlays')));
    await tester.pump();
    expect(find.text('+ Add Overlay…'), findsOneWidget);

    // The dive and the clock offset are a touch away from the picture.
    expect(find.text('Clock offset'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('dive chip')));
    await tester.pumpAndSettle();
    expect(find.text('Clock offset'), findsOneWidget);
    expect(find.text('+1m'), findsOneWidget);
    expect(find.text('Computer shows'), findsOneWidget);
    Navigator.of(tester.element(find.text('Computer shows'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('+1m'), findsNothing);

    // Or from the phone's files, where a camera card's clips are.
    await pickFrom(fromFilesLabel);
    expect(p.basename(made.sourceText), startsWith('uwmedia_picked_'));
    expect(
      [
        for (final f in Directory(made.sourceText).listSync())
          p.basename(f.path),
      ],
      ['Wreck.mp4'],
    );
    expect(find.text('1 video found'), findsOneWidget);

    // Save is at the foot of the screen (1800 high) and says how many
    // files; nothing of a run is shown before the first one.
    expect(find.text('Start'), findsNothing);
    expect(
      tester.getBottomLeft(find.text('Save 1 file')).dy,
      inInclusiveRange(1740, 1800),
    );
    expect(find.text('Progress'), findsNothing);
    expect(find.text(idleStatus), findsNothing);

    // While a run goes: the picture, the progress and Stop only.
    final end = Completer<void>();
    engine
      ..hold = end.future
      ..script = (listener) {
        listener
          ..started(1)
          ..active('Wreck.mp4')
          ..message('Warning: something');
      }
      ..results = const [
        (file: 'Wreck.mp4', status: FileStatus.done, error: null, path: null),
      ];
    await tester.runAsync(() async {
      await tester.tap(find.text('Save 1 file'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(find.text('Stop'), findsOneWidget);
    expect(find.text('Progress'), findsOneWidget);
    expect(find.text('Total'), findsOneWidget);
    // The total alone: no line for the file worked on, which came and
    // went from file to file (owner, 2026-12-19; spec §10.232 (c)).
    expect(find.textContaining('Now: Wreck.mp4'), findsNothing);
    expect(find.text('Now'), findsNothing);
    expect(find.text('Select media'), findsNothing);
    expect(find.byKey(const ValueKey('tool color')), findsNothing);

    // Ended: the page as it was, how the run ended above Save, and what
    // it said a touch away.
    await tester.runAsync(() async {
      end.complete();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    expect(find.text('Save 1 file'), findsOneWidget);
    expect(find.text('Finished: 1 done'), findsOneWidget);
    expect(find.text('Select media'), findsOneWidget);
    expect(find.text('Progress'), findsNothing);
    expect(find.text('Last run'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('last run')));
    await tester.pumpAndSettle();
    expect(find.text('Last run'), findsOneWidget);
    expect(find.text('1 messages'), findsOneWidget);
  });

  testWidgets('on a phone: compare, the original left of a line and the '
      'corrected picture right of it, the line moved by a finger (owner, '
      '2026-12-19; spec §10.235)', (tester) async {
    tester.view.physicalSize = const Size(420, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final photos = Directory(p.join(tmp.path, 'photos'))..createSync();
    File('test/fixtures/media/photo/jpeg_3x2_2mp.jpg')
        .copySync(p.join(photos.path, 'A.jpg'));
    config.updateSettings({
      'fields': {sourceField: photos.path},
    });
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: false),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
                dataDir: () => Directory(p.join(tmp.path, 'data')),
              ),
              setup: (_) async =>
                  controller()..setOutput(p.join(tmp.path, 'out')),
              phone: true,
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await _settleReal(tester);
    final original = find.byKey(const ValueKey('compare original'));
    expect(original, findsNothing);
    await tester.tap(find.byKey(const ValueKey('compare')));
    await tester.pump();
    expect(original, findsOneWidget);
    expect(find.text('Original'), findsOneWidget);
    expect(find.text('Corrected'), findsOneWidget);
    // In the middle, then where the finger puts it.
    final picture = tester.getRect(find.byKey(const ValueKey('preview')));
    double share() =>
        (tester.widget<ClipRect>(original).clipper! as dynamic).share as double;
    expect(share(), 0.5);
    final gesture = await tester.startGesture(
      picture.centerLeft + Offset(picture.width * 0.25, 0),
    );
    await tester.pump();
    await gesture.moveTo(picture.centerLeft + Offset(picture.width * 0.75, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(share(), closeTo(0.75, 0.01));
    // Off: the corrected picture alone again.
    await tester.tap(find.byKey(const ValueKey('compare')));
    await tester.pump();
    expect(original, findsNothing);
    expect(find.text('Corrected'), findsNothing);
  });

  testWidgets('on a phone: Save is grey until an album or a folder is chosen '
      '(owner, 2026-12-19: "grey out until album selected"; spec §10.233)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final photos = Directory(p.join(tmp.path, 'photos'))..createSync();
    File('test/fixtures/media/photo/jpeg_3x2_2mp.jpg')
        .copySync(p.join(photos.path, 'A.jpg'));
    config.updateSettings({
      'fields': {sourceField: photos.path},
    });
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(
                  desktop: false,
                  resultFolders: true,
                ),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
                dataDir: () => Directory(p.join(tmp.path, 'data')),
              ),
              setup: (_) async =>
                  made = controller()..setOutput(p.join(tmp.path, 'out')),
              phone: true,
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    FilledButton save() => tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Save 1 file'),
    );
    expect(find.text(noPlaceChosenText), findsOneWidget);
    expect(save().onPressed, isNull);
    // An album chosen (as "Save to…" keeps it): Save can be pressed.
    keepResultAlbum(config, 'Bali');
    made.colorProfile = 'vivid';
    await tester.pump();
    expect(save().onPressed, isNotNull);
  });

  testWidgets('a computer\'s page with a photo: no slider under it (owner on '
      'the Mac, 2026-12-19: an empty slider marked "Photo")', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final photos = Directory(p.join(tmp.path, 'photos'))..createSync();
    File('test/fixtures/media/photo/jpeg_3x2_2mp.jpg')
        .copySync(p.join(photos.path, 'A.jpg'));
    config.updateSettings({
      'fields': {sourceField: photos.path, outputField: '/out'},
    });
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: true),
                config: config,
                home: '/Users/diver',
              ),
              setup: (_) async => controller(),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    expect(find.text('1 photo found'), findsOneWidget);
    expect(find.byKey(const ValueKey('preview')), findsOneWidget);
    expect(find.byKey(const ValueKey('scrub')), findsNothing);
    // The only sliders are the four of "Adjust" in the panel (spec
    // §10.275): none under the picture.
    expect(tester.widgetList<Slider>(find.byType(Slider)).map((s) => s.key), [
      for (final slider in ColorAdjustSlider.values)
        // Dehaze is offered by the app's own controller (spec §10.286).
        if (slider != ColorAdjustSlider.dehaze) ValueKey('adjust ${slider.id}'),
    ]);
    expect(find.text('Photo'), findsNothing);
  });

  testWidgets('a run on a tablet: the photo last saved beside the progress, '
      'never over the screen (owner, 2026-12-19; spec §10.232)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final photos = Directory(p.join(tmp.path, 'photos'))..createSync();
    for (final name in ['A.jpg', 'B.jpg']) {
      File('test/fixtures/media/photo/jpeg_3x2_2mp.jpg')
          .copySync(p.join(photos.path, name));
    }
    config.updateSettings({
      'fields': {sourceField: photos.path},
    });
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: false),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
                dataDir: () => Directory(p.join(tmp.path, 'data')),
              ),
              setup: (_) async =>
                  made = controller()..setOutput(p.join(tmp.path, 'out')),
              phone: true,
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    final end = Completer<void>();
    engine
      ..hold = end.future
      ..script = (listener) {
        listener
          ..started(2)
          ..active('A.jpg');
        // The second photo written: the one shown.
        (listener as RunPictureListener).wrote(p.join(photos.path, 'B.jpg'));
      }
      ..results = const [];
    await tester.runAsync(() async {
      await tester.tap(find.text('Save 2 files'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    expect(made.runShownName, 'B.jpg');
    final picture = find.byKey(const ValueKey('run picture'));
    expect(picture, findsOneWidget);
    expect(find.text('Saved: B.jpg'), findsOneWidget);
    // Beside the progress, and all of it on the screen.
    final shown = tester.getRect(picture);
    expect(
      tester.getTopLeft(find.text('Progress')).dx,
      greaterThan(shown.right),
    );
    expect(shown.bottom, lessThanOrEqualTo(800));
    expect(find.text('Stop').hitTestable(), findsOneWidget);
    await tester.runAsync(() async {
      end.complete();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
  });

  // A photo with a blue-green cast, as a JPEG file.
  String photoFile(String name, {int seed = 0}) {
    const width = 96;
    const height = 64;
    final rgb = Uint8List(width * height * 3);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final i = (y * width + x) * 3;
        rgb[i] = (20 + x ~/ 4 + seed).clamp(0, 255);
        rgb[i + 1] = (90 + y + seed).clamp(0, 255);
        rgb[i + 2] = (120 + x ~/ 2).clamp(0, 255);
      }
    }
    final path = p.join(media, name);
    File(path).writeAsBytesSync(
      encodeJpeg(rgb, width, height, quantTables: jpegFinestTables),
    );
    return path;
  }

  testWidgets('on a phone held upright, several photos: the files\' line is '
      'low and ends with the way to the Review page (owner on the Galaxy '
      'S25, 2026-12-31; spec §10.289)', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final photos = [
      photoFile('One.jpg'),
      photoFile('Two.jpg', seed: 20),
      photoFile('Three.jpg', seed: 40),
    ];
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: AppServices(
                capabilities: const Capabilities(desktop: false),
                config: config,
                home: '/Users/diver',
                tempDir: (prefix) => tmp.createTempSync(prefix),
                dataDir: () => Directory(p.join(tmp.path, 'data')),
              ),
              setup: (_) async =>
                  made = controller(correct: (job) async => job.$2),
              phone: true,
              pickMedia: () async => const [],
              pickFiles: () async => const [],
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    await tester.runAsync(() => made.setSourceFiles(photos));
    await _settleReal(tester);
    expect(tester.takeException(), isNull);
    // One button to the Review page, in the files' line, not a row of its
    // own under the tabs.
    final review = find.byKey(const ValueKey('review photos'));
    expect(review, findsOneWidget);
    expect(
      find.descendant(of: review, matching: find.text(reviewShortLabel)),
      findsOneWidget,
    );
    final name = tester.getRect(find.byKey(const ValueKey('preview file')));
    final button = tester.getRect(review);
    expect(button.center.dy, closeTo(name.center.dy, 2));
    expect(button.left, greaterThan(name.right - 1));
    final tabs = tester.getRect(find.byKey(const ValueKey('tool color')));
    expect(button.bottom, lessThanOrEqualTo(tabs.top));
    // The profiles come right under the tabs.
    final looks = tester.getRect(find.byKey(const ValueKey('looks')));
    expect(looks.top - tabs.bottom, lessThanOrEqualTo(12));
    await tester.tap(review);
    await _settleReal(tester);
    expect(find.byType(ColorReviewPage), findsOneWidget);
  });

  test('a photo\'s style and a colour of its own, for the run (spec '
      '§10.261)', () async {
    final photos = [
      photoFile('One.jpg'),
      photoFile('Two.jpg', seed: 20),
      photoFile('Three.jpg', seed: 40),
    ];
    final c = controller(correct: (job) async => job.$2);
    addTearDown(c.dispose);
    await c.setSourceFiles([clip, ...photos]);
    await pumpEventQueue();
    // The photos picked, without the video.
    expect(c.reviewPhotos, photos);
    expect(c.reviewOffered, isTrue);
    // A RAW + JPEG pair is one photo, the file the run takes (owner,
    // 2026-12-23: "count each pair as one photo").
    final raw = p.join(media, 'Three.ARW');
    File(raw).writeAsBytesSync([0]);
    await c.setSourceFiles([clip, ...photos, raw]);
    expect(c.reviewPhotos, hasLength(3));
    expect(c.reviewPhotos.take(2), photos.take(2));
    expect(c.reviewPhotos.last, anyOf(photos[2], raw));
    await c.setSourceFiles([clip, ...photos]);
    c.look = 'punchy';
    // No style at a start: not kept between starts.
    expect(c.runChoice, (look: 'punchy', style: null, strength: 1.0));
    expect(c.styleList, [colorStyleNone, ...colorStyleNames]);
    c.colorStyle = 'Golden';
    c.colorStyleStrength = 0.6;
    expect(c.runChoice, (look: 'punchy', style: 'Golden', strength: 0.6));
    c.colorStyle = colorStyleNone;
    expect(c.colorStyle, isNull);
    c.colorStyle = 'Sepia';
    expect(c.colorStyle, isNull);
    c.colorStyle = 'Golden';

    // One photo gets its own; one given the run's has none.
    const own = (look: 'vivid', style: 'Black & white', strength: 0.5);
    c.setOwnChoice([photos[1]], own);
    c.setOwnChoice([photos[2]], c.runChoice);
    expect(c.hasOwnChoice(photos[1]), isTrue);
    expect(c.hasOwnChoice(photos[2]), isFalse);
    expect(c.ownChoiceCount, 1);
    expect(c.choiceFor(photos[0]), c.runChoice);
    expect(c.choiceFor(photos[1]), own);

    // The run: the style for all, the photo's own for it.
    c.setOutput('/out');
    await c.startOrStop();
    final ran = engine.ran!;
    expect(ran.colorStyle, 'Golden');
    expect(ran.colorStyleStrength, 0.6);
    expect(ran.photoColors.keys, [photos[1]]);
    final two = ran.forFile(photos[1]);
    expect(two.colorProfileName, 'vivid');
    expect(two.colorStyle, 'Black & white');
    expect(two.colorStyleStrength, 0.5);
    expect(two.photoStyle?.name, 'Black & white');
    expect(identical(ran.forFile(photos[0]), ran), isTrue);
    expect(ran.photoStyle?.name, 'Golden');

    // Adjustments and a part kept of its own for one photo (spec
    // §10.281): the run corrects it with them and cuts it, the others
    // as before.
    expect(c.adjustFor(photos[0]), ColorAdjust.none);
    c.setOwnAdjust([photos[0]], const ColorAdjust(warmth: 0.5));
    expect(c.hasOwnAdjust(photos[0]), isTrue);
    expect(c.hasOwnChoice(photos[0]), isTrue);
    expect(c.colorAdjustOf('punchy'), ColorAdjust.none);
    expect(c.adjustFor(photos[2]), ColorAdjust.none);
    final cut = cutZoomed(const PictureCut(), 400, 300, 2);
    c.setOwnCut([photos[2]], cut);
    expect(c.cutFor(photos[2]), cut);
    expect(c.cutFor(photos[0]).whole, isTrue);
    expect(c.ownChoiceCount, 3);
    await c.startOrStop();
    final own2 = engine.ran!;
    expect(own2.photoColors.keys, unorderedEquals([photos[0], photos[1]]));
    expect(own2.photoCuts, {photos[2]: cut});
    expect(own2.photoCutOf(photos[2]), cut);
    expect(own2.photoCutOf(photos[0]), isNull);
    final warmed = own2.forFile(photos[0]);
    expect(warmed.colorProfileName, 'punchy');
    expect(warmed.colorStyle, 'Golden');
    expect(
      warmed.colorProfile!.toMap(),
      ColorProfile.fromMap(
        const ColorAdjust(warmth: 0.5)
            .onto(c.profiles['punchy']!)
            .cast<String, dynamic>(),
      ).toMap(),
    );
    expect(
      warmed.colorProfile!.toMap(),
      isNot(own2.colorProfile!.toMap()..remove('video_sharpness')),
    );
    // The profile's adjustments given to a photo are none of its own,
    // and the whole photo is no part.
    c
      ..setOwnAdjust([photos[0]], ColorAdjust.none)
      ..setOwnCut([photos[2]], const PictureCut());
    expect(c.hasOwnAdjust(photos[0]), isFalse);
    expect(c.ownChoiceCount, 1);
    // "Apply to All" with a photo's adjustments: the profile's from then
    // on, kept in the settings; a photo's part stays its own.
    c
      ..setOwnAdjust([photos[0]], const ColorAdjust(contrast: -0.4))
      ..setOwnCut([photos[2]], cut)
      ..useForAll(c.choiceFor(photos[0]), adjust: c.adjustFor(photos[0]));
    expect(c.hasOwnAdjust(photos[0]), isFalse);
    expect(c.colorAdjustOf('punchy'), const ColorAdjust(contrast: -0.4));
    expect(colorAdjustsIn(config.fields()), {
      'punchy': const ColorAdjust(contrast: -0.4),
    });
    expect(c.cutFor(photos[2]), cut);
    expect(c.ownChoiceCount, 1);
    // "Reset All" takes the parts too.
    c.clearOwnChoices();
    expect(c.ownChoiceCount, 0);
    expect(c.cutFor(photos[2]).whole, isTrue);
    c.useForAll(c.runChoice, adjust: ColorAdjust.none);
    expect(c.colorAdjustOf('punchy'), ColorAdjust.none);
    c.setOwnChoice([photos[1]], own);

    // "Use for all": the run takes it, and no photo keeps its own.
    c.useForAll(own);
    expect(c.ownChoiceCount, 0);
    expect(c.runChoice, own);
    expect(c.look, 'vivid');
    // Off for one photo: written without correction or style.
    c.setOwnChoice(
      [photos[0]],
      (look: ColorController.lookOff, style: null, strength: 1.0),
    );
    c.clearOwnChoice(photos[1]);
    await c.startOrStop();
    final off = engine.ran!.forFile(photos[0]);
    expect(off.colorCorrect, isFalse);
    expect(off.photoStyle, isNull);
    // Other files picked: the photos' own colours go with the old ones.
    await c.setSourceFiles([photos[1], photos[2]]);
    expect(c.hasOwnChoice(photos[0]), isFalse);
    // A folder as the source: its photos, as a phone's picks are
    // (owner, 2026-12-23).
    await c.setSource(media);
    expect(c.reviewPhotos, containsAll(photos.take(2)));
    expect(
      c.reviewPhotos.where((file) => file == raw || file == photos[2]),
      hasLength(1),
    );
    expect(c.reviewPhotos, isNot(contains(clip)));
    expect(c.reviewOffered, isTrue);
  });

  test('the Review page\'s pictures: each photo as its colour makes it, '
      'made on request (spec §10.261)', () async {
    final photos = [photoFile('One.jpg'), photoFile('Two.jpg', seed: 30)];
    final c = controller(correct: (job) async => job.$2);
    addTearDown(c.dispose);
    await c.setSourceFiles(photos);
    await pumpEventQueue();
    c.look = 'punchy';
    const bw = (look: 'punchy', style: 'Black & white', strength: 1.0);
    expect(c.review.picture(photos[0], bw), isNull);
    var told = 0;
    void tell() => told++;
    c.review.addListener(tell);
    addTearDown(() => c.review.removeListener(tell));
    for (var i = 0; i < 50 && c.review.picture(photos[0], bw) == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final image = c.review.picture(photos[0], bw)!;
    expect(told, greaterThan(0));
    expect(image.width, ColorController.reviewSide);
    final data = (await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    ))!.buffer.asUint8List();
    // Black and white: no colour left.
    for (var i = 0; i < data.length; i += 4 * 97) {
      expect((data[i] - data[i + 1]).abs(), lessThanOrEqualTo(1));
      expect((data[i + 1] - data[i + 2]).abs(), lessThanOrEqualTo(1));
    }
    // A file that is no picture is said to be so.
    final broken = p.join(media, 'Broken.jpg');
    File(broken).writeAsStringSync('x');
    expect(c.review.picture(broken, bw), isNull);
    for (var i = 0; i < 50 && !c.review.failed(broken); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(c.review.failed(broken), isTrue);
    const off = ColorController.lookOff;
    expect(
      sameChoice(bw, (
        look: 'punchy',
        style: 'Black & white',
        strength: 0.999,
      ), offLook: off),
      isTrue,
    );
    expect(
      sameChoice(bw, (
        look: 'vivid',
        style: 'Black & white',
        strength: 1.0,
      ), offLook: off),
      isFalse,
    );
    // Without a correction the style plays no part.
    expect(
      sameChoice(
        (look: off, style: 'Golden', strength: 1.0),
        (look: off, style: null, strength: 1.0),
        offLook: off,
      ),
      isTrue,
    );
  });

  test('the styles\' small pictures for a photo, and a video\'s profiles '
      'at its start, middle and end (spec §10.261)', () async {
    final photos = [photoFile('One.jpg'), photoFile('Two.jpg', seed: 30)];
    final c = controller(correct: (job) async => job.$2);
    addTearDown(c.dispose);
    await c.setSourceFiles(photos);
    await pumpEventQueue();
    c.look = 'punchy';
    expect(c.stylesOffered, isTrue);
    expect(c.shownPath, photos[0]);
    c.wantLooks = true;
    for (var i = 0; i < 60 && c.styleImage('Golden') == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    for (final name in colorStyleNames) {
      expect(c.styleImage(name), isNotNull, reason: name);
    }
    // The photo shown with a colour of its own: the page says so.
    expect(c.shownOwnChoice, isNull);
    const own = (look: 'vivid', style: 'Film', strength: 1.0);
    c.setOwnChoice([photos[0]], own);
    expect(c.shownOwnChoice, own);
    expect(c.shownChoice, own);
    await c.stepFile(1);
    expect(c.shownOwnChoice, isNull);
    expect(c.shownChoice, c.runChoice);

    // A video: no styles, and each profile as three of its frames.
    await c.setSource(clip);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(c.showsVideo, isTrue);
    expect(c.stylesOffered, isFalse);
    for (var i = 0; i < 60 && c.videoStrip('punchy') == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    for (final name in c.everyLook) {
      expect(c.videoStrip(name), hasLength(3), reason: name);
    }
    expect(ColorController.stripTimes(60), [1, 30, 59]);
    expect(ColorController.stripTimes(2), [0.5, 1, 1.5]);
  });

  test('Dehaze: a photo\'s slider on a computer, from 0, given to the run '
      '(owner, 2026-12-30; spec §10.286)', () async {
    final looked = <ColorProfile>[];
    final c = controller(
      dehazeOffered: true,
      correct: (job) async {
        looked.add(job.$1);
        return job.$2;
      },
    );
    await c.setSourceFiles([photoFile('One.jpg')]);
    c.look = 'punchy';
    await pumpEventQueue();
    expect(c.colorAdjustSliders, ColorAdjustSlider.values);
    expect(c.photoAdjustSliders, ColorAdjustSlider.values);
    // Under 0 there is nothing: held to it.
    c.setColorAdjust(ColorAdjustSlider.dehaze, -0.5);
    expect(c.colorAdjust, ColorAdjust.none);
    c.setColorAdjust(ColorAdjustSlider.dehaze, 0.5);
    expect(c.colorAdjust, const ColorAdjust(dehaze: 0.5));
    expect(
      (config.fields()[colorAdjustKey] as Map)['punchy'],
      containsPair('dehaze', 0.5),
    );
    c.setOutput('/out');
    await c.startOrStop();
    expect(engine.ran!.colorProfile!.photoDehaze, 0.5);
    c.dispose();
    // A video has none of it: no slider, and its picture is not dehazed
    // by what a photo's profile holds.
    final video = controller(
      dehazeOffered: true,
      correct: (job) async {
        looked.add(job.$1);
        return job.$2;
      },
    );
    await video.setSource(clip);
    video.look = 'punchy';
    await pumpEventQueue();
    looked.clear();
    video.setColorAdjust(ColorAdjustSlider.warmth, 0.1, settled: false);
    for (var i = 0; i < 100 && looked.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(video.colorAdjust, const ColorAdjust(warmth: 0.1, dehaze: 0.5));
    expect(video.colorAdjustSliders, isNot(contains(ColorAdjustSlider.dehaze)));
    expect(looked, isNotEmpty);
    expect(looked.last.photoDehaze, 0.0);
    video.dispose();
    // Where it is not offered (a phone): not among the sliders.
    final phone = controller(correct: (job) async => job.$2);
    expect(phone.photoAdjustSliders, isNot(contains(ColorAdjustSlider.dehaze)));
    phone.dispose();
  });

  testWidgets('the Color page: the four sliders under the profiles, on a '
      'computer and a phone (spec §10.275)', (tester) async {
    for (final desktop in [true, false]) {
      tester.view.physicalSize = desktop
          ? const Size(1400, 1000)
          : const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      config.setField(colorAdjustKey, null);
      final services = AppServices(
        capabilities: Capabilities(desktop: desktop),
        config: config,
        home: '/Users/diver',
        tempDir: (prefix) => tmp.createTempSync(prefix),
        dataDir: () => Directory(p.join(tmp.path, 'data')),
      );
      late ColorController made;
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(desktop),
            theme: appTheme(),
            home: Scaffold(
              body: ColorPage(
                services: services,
                // As the app's own setups: on a computer alone.
                setup: (s) async => made = controller(
                  dehazeOffered: s.capabilities.desktop,
                  correct: (job) async => job.$2,
                ),
                phone: !desktop,
              ),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await _settleReal(tester);
      await tester.runAsync(() => made.setSourceFiles([photoFile('One.jpg')]));
      await _settleReal(tester);
      made.look = 'punchy';
      await _settleReal(tester);
      final what = desktop ? 'a computer' : 'a phone';
      // Dehaze on a computer alone (spec §10.286), from 0.
      expect(
        made.colorAdjustSliders.contains(ColorAdjustSlider.dehaze),
        desktop,
        reason: what,
      );
      if (desktop) {
        final dehaze = tester.widget<Slider>(
          find.byKey(const ValueKey('adjust dehaze')),
        );
        expect((dehaze.min, dehaze.max, dehaze.value), (0.0, 1.0, 0.0));
      }
      for (final slider in made.colorAdjustSliders) {
        expect(
          find.byKey(ValueKey('adjust ${slider.id}')),
          findsOneWidget,
          reason: '${slider.label} on $what',
        );
      }
      expect(find.byKey(const ValueKey('reset adjustments')), findsNothing);
      // Warmth dragged to the right: warmer, said beside it, and kept.
      final warmth = find.byKey(const ValueKey('adjust warmth'));
      await tester.ensureVisible(warmth);
      await tester.pump();
      await tester.drag(warmth, Offset(tester.getSize(warmth).width / 4, 0));
      await _settleReal(tester);
      expect(made.colorAdjust.warmth, greaterThan(0.2), reason: what);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('adjust warmth value')))
            .data,
        colorAdjustText(made.colorAdjust.warmth),
      );
      expect(colorAdjustsIn(config.fields()), {'punchy': made.colorAdjust});
      // With the correction off the sliders are there and do nothing.
      made.look = ColorController.lookOff;
      await _settleReal(tester);
      expect(tester.widget<Slider>(warmth).onChanged, isNull);
      made.look = 'punchy';
      await _settleReal(tester);
      // Reset: the profile as it is.
      final reset = find.byKey(const ValueKey('reset adjustments'));
      await tester.ensureVisible(reset);
      await tester.pump();
      await tester.tap(reset);
      await _settleReal(tester);
      expect(made.colorAdjust, ColorAdjust.none, reason: what);
      expect(reset, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _settleReal(tester);
    }
  });

  testWidgets('the Color page: the styles under the profiles, and the '
      'Review page with a colour for one photo (spec §10.261)', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final photos = [
      photoFile('One.jpg'),
      photoFile('Two.jpg', seed: 20),
      photoFile('Three.jpg', seed: 40),
    ];
    final services = AppServices(
      capabilities: const Capabilities(desktop: true),
      config: config,
      home: '/Users/diver',
      tempDir: (prefix) => tmp.createTempSync(prefix),
    );
    late ColorController made;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColorPage(
              services: services,
              setup: (_) async =>
                  made = controller(correct: (job) async => job.$2),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settleReal(tester);
    await tester.runAsync(() => made.setSourceFiles(photos));
    await _settleReal(tester);
    made.look = 'punchy';
    await _settleReal(tester);
    // The styles, and the strength once one is chosen.
    expect(find.byKey(const ValueKey('styles')), findsOneWidget);
    expect(find.byKey(const ValueKey('style strength')), findsNothing);
    final warm = find.byKey(const ValueKey('style Golden'));
    await tester.ensureVisible(warm);
    await tester.tap(warm);
    await _settleReal(tester);
    expect(made.colorStyle, 'Golden');
    expect(find.byKey(const ValueKey('style strength')), findsOneWidget);

    // The Review page: every photo, and a colour for the second.
    final review = find.byKey(const ValueKey('review photos'));
    await tester.ensureVisible(review);
    expect(find.text('Review 3 photos…'), findsOneWidget);
    await tester.tap(review);
    await _settleReal(tester);
    expect(find.byType(ColorReviewPage), findsOneWidget);
    // No line that says the run's colour: the mark alone (spec §10.278).
    expect(find.text('punchy · Golden for all'), findsNothing);
    expect(find.byKey(const ValueKey('review large tip')), findsOneWidget);
    expect(find.text('As the others'), findsNothing);
    for (final name in ['One', 'Two', 'Three']) {
      expect(find.byKey(ValueKey('review card $name')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('review card Two')));
    await _settleReal(tester);
    // A photo clicked twice is shown large over the grid; the cross
    // brings the grid back (spec §10.277).
    expect(find.byKey(const ValueKey('review large')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('review card One')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('review card One')));
    await tester.pump();
    expect(find.byKey(const ValueKey('review large')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review large close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('review large')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('review card Two')));
    await _settleReal(tester);
    final bw = find.byKey(const ValueKey('review style Black & white'));
    await tester.ensureVisible(bw);
    await tester.tap(bw);
    await _settleReal(tester);
    expect(made.choiceFor(photos[1]).style, 'Black & white');
    expect(find.byKey(const ValueKey('review own Two')), findsOneWidget);
    // "Reset All" takes every photo back to the Color page's colour, and
    // "Apply to All" gives every photo this one's (spec §10.278).
    final reset = find.byKey(const ValueKey('review reset all'));
    await tester.ensureVisible(reset);
    expect(find.text('Reset All'), findsOneWidget);
    expect(find.text('Apply to All'), findsOneWidget);
    await tester.tap(reset);
    await _settleReal(tester);
    expect(made.ownChoiceCount, 0);
    expect(made.choiceFor(photos[1]).style, 'Golden');
    expect(tester.widget<OutlinedButton>(reset).onPressed, isNull);
    await tester.ensureVisible(bw);
    await tester.tap(bw);
    await _settleReal(tester);
    expect(made.ownChoiceCount, 1);
    // Copied to a photo checked.
    await tester.tap(find.byKey(const ValueKey('review check Three')));
    await tester.pump();
    final checked = find.byKey(const ValueKey('review use for checked'));
    await tester.ensureVisible(checked);
    await tester.tap(checked);
    await _settleReal(tester);
    expect(made.choiceFor(photos[2]).style, 'Black & white');
    expect(made.ownChoiceCount, 2);
    // The Adjust sliders, for this photo alone (spec §10.281).
    final warmth = find.byKey(const ValueKey('review adjust warmth'));
    await tester.ensureVisible(warmth);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('review reset adjustments')),
      findsNothing,
    );
    // It acts while it is dragged, before it is let go (owner,
    // 2026-12-28: "fine tune is not possible"; spec §10.282).
    final held = await tester.startGesture(tester.getCenter(warmth));
    await tester.pump();
    await held.moveBy(Offset(tester.getSize(warmth).width / 8, 0));
    await tester.pump();
    await held.moveBy(Offset(tester.getSize(warmth).width / 8, 0));
    await tester.pump();
    expect(made.adjustFor(photos[1]).warmth, greaterThan(0.2));
    await held.up();
    await _settleReal(tester);
    expect(made.adjustFor(photos[1]).warmth, greaterThan(0.2));
    expect(made.hasOwnAdjust(photos[1]), isTrue);
    expect(made.adjustFor(photos[0]), ColorAdjust.none);
    expect(made.colorAdjustOf('punchy'), ColorAdjust.none);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('review adjust warmth value')),
          )
          .data,
      colorAdjustText(made.adjustFor(photos[1]).warmth),
    );
    final resetAdjust = find.byKey(const ValueKey('review reset adjustments'));
    await tester.ensureVisible(resetAdjust);
    await tester.pump();
    await tester.tap(resetAdjust);
    await _settleReal(tester);
    expect(made.hasOwnAdjust(photos[1]), isFalse);
    // A part of this photo kept: a shape, and zoomed in; its card shows
    // the part.
    expect(find.byKey(const ValueKey('cut picture')), findsNothing);
    final zoom = find.byKey(const ValueKey('review zoom'));
    await tester.ensureVisible(zoom);
    await tester.pump();
    expect(tester.widget<Slider>(zoom).onChanged, isNotNull);
    await tester.drag(zoom, Offset(tester.getSize(zoom).width / 4, 0));
    await _settleReal(tester);
    final zoomed = made.cutFor(photos[1]);
    expect(zoomed.zoom, greaterThan(1.3));
    expect(zoomed.shape, ShareShape.asShot);
    expect(made.cutFor(photos[0]).whole, isTrue);
    expect(find.byKey(const ValueKey('cut picture')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('review zoom value'))).data,
      '${(zoomed.zoom * 100).round()} %',
    );
    final square = find.byKey(const ValueKey('review shape squareCropped'));
    await tester.ensureVisible(square);
    await tester.pump();
    await tester.tap(square);
    await _settleReal(tester);
    expect(
      made.cutFor(photos[1]),
      const PictureCut(shape: ShareShape.squareCropped),
    );
    expect(
      find.byKey(const ValueKey('review shape portraitBars')),
      findsNothing,
    );
    // Shown large, the photo is dragged to choose the part.
    await tester.tap(find.byKey(const ValueKey('review card Two')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('review card Two')));
    await tester.pump();
    final large = find.byKey(const ValueKey('review large'));
    expect(large, findsOneWidget);
    await tester.drag(large, const Offset(-200, 0));
    await tester.pump();
    expect(made.cutFor(photos[1]).at, greaterThan(0.5));
    expect(large, findsOneWidget);
    // With one photo shown, nothing for every photo is offered, and Done
    // goes back to all the photos.
    expect(find.byKey(const ValueKey('review reset all')), findsNothing);
    expect(find.byKey(const ValueKey('review use for all')), findsNothing);
    expect(find.byKey(const ValueKey('review use for checked')), findsNothing);
    final done = find.byKey(const ValueKey('review done'));
    await tester.ensureVisible(done);
    await tester.pump();
    await tester.tap(done);
    await tester.pump();
    expect(large, findsNothing);
    expect(find.byType(ColorReviewPage), findsOneWidget);
    expect(find.byKey(const ValueKey('review reset all')), findsOneWidget);
    final whole = find.byKey(const ValueKey('review crop reset'));
    await tester.ensureVisible(whole);
    await tester.pump();
    await tester.tap(whole);
    await _settleReal(tester);
    expect(made.cutFor(photos[1]).whole, isTrue);
    expect(whole, findsNothing);
    expect(made.ownChoiceCount, 2);
    // "Own colour only" shows those two.
    await tester.tap(find.byKey(const ValueKey('review own only')));
    await _settleReal(tester);
    expect(find.byKey(const ValueKey('review card One')), findsNothing);
    expect(find.byKey(const ValueKey('review card Three')), findsOneWidget);
    // Back on the Color page, the button counts them.
    await tester.tap(find.byKey(const ValueKey('review back')));
    await _settleReal(tester);
    expect(find.byType(ColorReviewPage), findsNothing);
    expect(find.text('Review 3 photos (2 with their own)…'), findsOneWidget);
  });
}

/// The file dialogs answered: [files] for the files, a folder of its own.
class _PickedDialogs implements ColorDialogs {
  _PickedDialogs(this.files);

  final List<String> files;

  @override
  Future<List<String>> pickFiles(String initialDirectory) async => files;

  @override
  Future<String?> pickFolder(String initialDirectory) async => '/picked/out';
}
