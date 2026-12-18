// Whole flows through the real desktop app (owner, 2026-12-03): the
// pages as the app builds them, the real media engine and tools, and the
// files a run writes read back. What the page tests cannot see, as they
// give a page a made-up engine: that a run gets what the page shows.
// Each fault found by hand in the week of 0.2.1 was of that kind (the
// followed window that never reached the run, 0.2 fixing FIX1).
//
// The app's settings and data are in a temporary folder; nothing of the
// user's is read or written. The clip is the platform check's
// perf_clip.mp4 (colour bars, 20 s, 1080p, with sound), which is in git.
// Needs ffmpeg, ffprobe and exiftool as the app finds them. Run:
//   . tool/own_tools.sh && flutter test integration_test/journeys_test.dart -d macos
// (or -d windows, -d linux), with --dart-define=REPO=$PWD where the test
// is not started in the repo's folder, and --dart-define=OUT=/folder to
// keep what the runs wrote. With --dart-define=ALBUM=<an album> on a Mac
// one more flow runs: a Color run saved into that album of the Photos
// library of whoever runs it (the system asks for access the first
// time), so never by a job.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/shell.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/core/util/py_strftime.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';
import 'package:uwmedia_app/engine/result_folder.dart';
import 'package:uwmedia_app/pages/color/color_controller.dart';
import 'package:uwmedia_app/pages/color/color_page.dart';
import 'package:uwmedia_app/pages/convertion/convertion_controller.dart';
import 'package:uwmedia_app/pages/convertion/convertion_page.dart';
import 'package:uwmedia_app/pages/overlay_generator/overlay_generator_controller.dart';
import 'package:uwmedia_app/pages/overlay_generator/overlay_generator_page.dart';
import 'package:uwmedia_app/pages/shared/save_to.dart';
import 'package:window_manager/window_manager.dart';

const _repo = String.fromEnvironment('REPO');
const _out = String.fromEnvironment('OUT');
const _album = String.fromEnvironment('ALBUM');

String get _root => _repo.isEmpty ? Directory.current.path : _repo;

String get _clip =>
    p.join(_root, 'integration_test', 'platform_check', 'perf_clip.mp4');

/// The engines a desktop has for its videos, as the Settings page names
/// them in the settings file: the system's own where there is one, and
/// ffmpeg.
List<String> get _engines => [
  if (Platform.isMacOS || Platform.isWindows) videoEngineNative,
  videoEngineFfmpeg,
];

/// The app's capabilities here, without the Mac's Photos library unless
/// [photos]: a run writes into a folder.
Capabilities _capabilities({bool photos = false, bool tools = true}) =>
    Capabilities(
      desktop: true,
      photos: photos,
      // Without them: the Mac's store build, the system's engine alone.
      externalTools: tools,
      nativeVideo: Platform.isMacOS || Platform.isWindows,
      nativeFrames: Platform.isMacOS,
      nativeVideoDefault: Platform.isMacOS || Platform.isWindows,
      subjectTracker: Platform.isMacOS,
    );

Future<void> _wait(
  WidgetTester tester,
  bool Function() done, {
  String what = '',
  int seconds = 60,
}) async {
  for (var i = 0; i < seconds * 5 && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(done(), isTrue, reason: 'waited $seconds s for $what');
  await tester.pump(const Duration(milliseconds: 300));
}

/// The tools the checks look at a written file with (not the app's own
/// calls: what a run wrote is read by another way than it was written).
class _Look {
  _Look(this.ffmpeg, this.ffprobe, this.exiftool);

  final String ffmpeg;
  final String ffprobe;
  final String exiftool;

  static Future<_Look> find() async {
    final found = await ToolFinder.forThisMachine().findAll(const {});
    return _Look(found[toolFfmpeg]!, found[toolFfprobe]!, found[toolExiftool]!);
  }

  Future<String> _probe(String file, List<String> args) async {
    final result = await Process.run(ffprobe, [
      '-v', 'error', ...args, '-of', 'csv=p=0', file, //
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).trim();
  }

  /// Width and height of the picture.
  Future<(int, int)> size(String file) async {
    final parts = (await _probe(file, [
      '-select_streams', 'v:0', '-show_entries', 'stream=width,height', //
    ])).split(',');
    return (int.parse(parts[0]), int.parse(parts[1]));
  }

  /// The video's codec, and the sound's (empty without sound).
  Future<(String, String)> codecs(String file) async => (
    await _probe(file, [
      '-select_streams', 'v:0', '-show_entries', 'stream=codec_name', //
    ]),
    await _probe(file, [
      '-select_streams', 'a:0', '-show_entries', 'stream=codec_name', //
    ]),
  );

  /// How long the file is, in seconds.
  Future<double> seconds(String file) async =>
      double.parse(await _probe(file, ['-show_entries', 'format=duration']));

  /// How many frames the video has, counted.
  Future<int> frames(String file) async => int.parse(
    await _probe(file, [
      '-select_streams', 'v:0', '-count_frames', //
      '-show_entries', 'stream=nb_read_frames',
    ]),
  );

  /// The mean red, green and blue of a picture ffmpeg makes with [args]
  /// from [file] (one frame, with [filter] before it is made small).
  Future<List<double>> _mean(
    String file,
    List<String> before,
    String filter,
  ) async {
    final result = await Process.run(ffmpeg, [
      '-v', 'error', ...before, '-i', file, //
      '-vf', '${filter}scale=32:32:flags=area',
      '-frames:v', '1', '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-',
    ], stdoutEncoding: null);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final bytes = result.stdout as List<int>;
    expect(bytes.length, 32 * 32 * 3, reason: 'no frame from $file');
    final sums = [0.0, 0.0, 0.0];
    for (var i = 0; i < bytes.length; i++) {
      sums[i % 3] += bytes[i];
    }
    return [for (final sum in sums) sum / (32 * 32)];
  }

  /// The mean colour of frame [frame] of [file].
  Future<List<double>> frameMean(String file, int frame) =>
      _mean(file, const [], 'select=eq(n\\,$frame),');

  /// The mean colour of the window ([w] x [h] at [x], [y]) of the frame
  /// of [file] at [seconds].
  Future<List<double>> windowMean(
    String file,
    double seconds,
    int x,
    int y,
    int w,
    int h,
  ) => _mean(file, ['-ss', seconds.toStringAsFixed(3)], 'crop=$w:$h:$x:$y,');

  /// What wrote the file, as its container says ("Lavf…" for ffmpeg;
  /// empty for the systems' own writers).
  Future<String> writer(String file) =>
      _probe(file, ['-show_entries', 'format_tags=encoder']);

  /// The video's bitrate, bits a second.
  Future<int> videoBitrate(String file) async => int.parse(
    await _probe(file, [
      '-select_streams', 'v:0', '-show_entries', 'stream=bit_rate', //
    ]),
  );

  /// The tags [names] of [file], by exiftool.
  Future<Map<String, String>> tags(String file, List<String> names) async {
    final result = await Process.run(exiftool, [
      '-s', '-G1', for (final name in names) '-$name', file, //
    ]);
    return {
      for (final line in (result.stdout as String).split('\n'))
        if (line.contains(':'))
          line
              .substring(0, line.indexOf(':'))
              .trim()
              .replaceAll(RegExp(r'\s+'), ' '): line
              .substring(line.indexOf(':') + 1)
              .trim(),
    };
  }
}

/// How far two mean colours are apart: the largest of the three.
double _apart(List<double> a, List<double> b) =>
    [for (var i = 0; i < 3; i++) (a[i] - b[i]).abs()]
        .reduce((x, y) => x > y ? x : y);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late _Look look;

  setUpAll(() async {
    // The runners start the window hidden, and the app's start shows it
    // (lib/engine/desktop/desktop_window.dart), which the test does not
    // go through. A window not shown, or covered by another, is not
    // drawn while the screen is on, and the first pump then waits for a
    // frame that never comes: 15 minutes on the Mac mini's job with its
    // display on (0.2 fixing FIX21), at once with it asleep. The window
    // is shown and kept on top while the flows run, without focus.
    await windowManager.ensureInitialized();
    await windowManager.setAlwaysOnTop(true);
    await windowManager.setVisibleOnAllWorkspaces(true);
    await windowManager.show(inactive: true);
    expect(
      File(_clip).existsSync(),
      isTrue,
      reason: 'no clip at $_clip: pass --dart-define=REPO=<the repo>',
    );
    look = await _Look.find();
  });

  setUp(() => tmp = Directory.systemTemp.createTempSync('uwmedia_journey_'));

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // A file still held by the system: the temp folder's own cleaning.
    }
  });

  /// The app over temporary folders, with [engine] chosen on the
  /// Settings page (`null`: nothing chosen, the system's default).
  AppServices services(
    String name, {
    String? engine,
    bool photos = false,
    bool tools = true,
  }) {
    // Not the folder the results go into ([outFolder] empties its own).
    final root = p.join(tmp.path, 'app', name);
    final made = AppServices(
      capabilities: _capabilities(photos: photos, tools: tools),
      config: ConfigStore(() => Directory(p.join(root, 'config'))),
      home: tmp.path,
      tempDir: (prefix) => (Directory(
        p.join(root, 'tmp'),
      )..createSync(recursive: true)).createTempSync(prefix),
      dataDir: () => Directory(p.join(root, 'data')),
    );
    if (engine != null) {
      made.config.updateSettings({videoEngineKey: engine});
    }
    return made;
  }

  /// Where a run's results go: OUT when given (kept), else the test's
  /// temporary folder.
  String outFolder(String name) {
    final folder = Directory(
      p.join(_out.isEmpty ? p.join(tmp.path, 'out') : _out, name),
    );
    if (folder.existsSync()) {
      folder.deleteSync(recursive: true);
    }
    folder.createSync(recursive: true);
    return folder.path;
  }

  Future<void> show(WidgetTester tester, AppServices made) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme(),
        home: AppShell(key: UniqueKey(), services: made),
      ),
    );
  }

  /// The Color page's controller, with the clip as its one source.
  Future<ColorController> colorWithClip(WidgetTester tester) async {
    await _wait(
      tester,
      () => find.byType(ColorPage).evaluate().isNotEmpty,
      what: 'the Color page',
    );
    ColorController? controller() =>
        // ignore: avoid_dynamic_calls
        (tester.state(find.byType(ColorPage)) as dynamic).controller
            as ColorController?;
    await _wait(tester, () => controller() != null, what: 'its controller');
    final c = controller()!;
    final source = Directory(p.join(tmp.path, 'source'))..createSync();
    final copy = p.join(source.path, 'bars.mp4');
    if (!File(copy).existsSync()) {
      File(_clip).copySync(copy);
    }
    await c.setSourceFiles([copy]);
    await _wait(
      tester,
      () => c.previewImage != null && c.scrubEnabled,
      what: 'the preview',
    );
    return c;
  }

  Future<String> runColor(WidgetTester tester, ColorController c) async {
    await c.startOrStop();
    await _wait(
      tester,
      () => !c.isRunning && c.statusText != 'Starting…',
      what: 'the run',
      seconds: 600,
    );
    expect(
      c.statusText,
      startsWith('Finished: 1 done'),
      reason: c.messages.join('\n'),
    );
    final written = c.writtenFile;
    expect(written, isNotNull, reason: 'the run says no file it wrote');
    expect(File(written!).existsSync(), isTrue);
    return written;
  }

  for (final engine in _engines) {
    testWidgets('Color by $engine: a part of a video, upright, with a window '
        'that moves from the left to the right', (tester) async {
      final made = services('color_$engine', engine: engine);
      await show(tester, made);
      final c = await colorWithClip(tester);
      // The colours as shot, so that the written picture can be held
      // against the source's.
      c.colorChecked = false;
      // Five seconds out of the twenty.
      c.setPart(4, 9);
      expect((c.part.start, c.part.end), (4.0, 9.0));
      c.pictureShape = ShareShape.portraitCropped;
      await tester.pump(const Duration(milliseconds: 300));

      // The guide's stage: the window at the left end where the part
      // starts and at the right end where it ends, as keyframes, and
      // "Done".
      final stage = (await c.openSubjectStage())!;
      expect(
        stage.position,
        closeTo(4, 0.1),
        reason: 'the stage opens at the part\'s start (0.2 fixing FIX17)',
      );
      stage.setSmoothness(0);
      await stage.seek(4);
      stage.centreWindowOn(0, 0.5, keyframe: true);
      final lastFrame = 9 - 1 / 30;
      await stage.seek(lastFrame);
      stage.centreWindowOn(1, 0.5, keyframe: true);
      expect(stage.track.keyframes, hasLength(2));
      final first = stage.windowAt(4)!;
      final last = stage.windowAt(lastFrame)!;
      expect(first.left, closeTo(0, 0.01));
      expect(last.right, closeTo(1, 0.01));
      c.closeSubjectStage(stage);
      await tester.pump(const Duration(milliseconds: 300));
      expect(c.pictureShape, ShareShape.portraitCropped);

      c.setOutput(outFolder('color_$engine'), remember: false);
      final written = await runColor(tester, c);

      // Upright, the picture's whole height.
      final (w, h) = await look.size(written);
      expect(h, 1080);
      expect(w / h, closeTo(9 / 16, 0.01));
      // The part, to the frame or two: five seconds at 30 frames.
      final frames = await look.frames(written);
      expect(frames, inInclusiveRange(148, 152));
      expect(await look.seconds(written), closeTo(5, 0.2));
      // With its sound.
      final (video, sound) = await look.codecs(written);
      expect(video, 'hevc');
      expect(sound, isNotEmpty, reason: 'the part\'s sound is gone');
      // Written by the engine chosen on the Settings page.
      final writer = await look.writer(written);
      expect(
        writer.startsWith('Lavf'),
        engine == videoEngineFfmpeg,
        reason:
            'not the engine chosen: the file says "$writer", the settings '
            '"${made.config.settings()[videoEngineKey]}", the run '
            '${c.messages}',
      );

      // The window moved: the first frame is the source's left end at 4
      // s, the last its right end just before 9 s, and they are not
      // each other's (the clip is colour bars: red and green at the
      // left, magenta and cyan at the right).
      final left = await look.windowMean(_clip, 4, 0, 0, w, h);
      final right = await look.windowMean(_clip, lastFrame, 1920 - w, 0, w, h);
      expect(
        _apart(left, right),
        greaterThan(60),
        reason: 'the clip\'s ends look alike: nothing to tell by',
      );
      final begins = await look.frameMean(written, 0);
      final ends = await look.frameMean(written, frames - 1);
      debugPrint(
        '$engine: left $left, right $right, begins $begins, ends $ends',
      );
      expect(
        _apart(begins, left),
        lessThan(20),
        reason: 'the video does not begin at the window\'s first place',
      );
      expect(
        _apart(ends, right),
        lessThan(20),
        reason:
            'the video does not end at the window\'s last place: the '
            'window stood still, or did not reach the run',
      );
    }, timeout: const Timeout(Duration(minutes: 15)));
  }

  // Play, on the page and in the guide (owner, 2026-12-03: "play button
  // doesnt work in guide ... Play doesnt work in main window either", the
  // Mac's store build, which started an ffmpeg it does not have; spec
  // §10.152). With the tools, and on a Mac without them.
  for (final tools in [true, if (Platform.isMacOS) false]) {
    testWidgets('Color, ${tools ? 'with ffmpeg' : 'the build without ffmpeg'}: '
        'Play moves the picture, on the page and in the guide', (tester) async {
      final made = services('play_$tools', tools: tools);
      await show(tester, made);
      final c = await colorWithClip(tester);
      final from = c.scrubValue;
      await tester.tap(find.byKey(const ValueKey('preview play')));
      await _wait(
        tester,
        () => c.scrubValue >= from + 15,
        what: 'the page to play half a second on from frame $from',
        seconds: 30,
      );
      expect(c.playing, isTrue);
      await c.pausePlay();
      await tester.pump(const Duration(milliseconds: 300));
      expect(c.playing, isFalse);

      c.pictureShape = ShareShape.portraitCropped;
      await tester.pump(const Duration(milliseconds: 300));
      final stage = (await c.openSubjectStage())!;
      final at = stage.position;
      unawaited(stage.play());
      await _wait(
        tester,
        () => stage.position >= at + 0.5,
        what: 'the guide to play half a second on from $at s',
        seconds: 30,
      );
      expect(stage.playing, isTrue);
      stage.pause();
      c.closeSubjectStage(stage, keep: false);
      await tester.pump(const Duration(milliseconds: 500));
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  /// The clip with a date [minutes] into the synthetic dive of the
  /// platform check's pack, and that dive's log kept as the Dive Logs
  /// page keeps one; the clip's path.
  Future<String> clipInADive(AppServices made, {int minutes = 5}) async {
    final pack = jsonDecode(
      File(p.join(_root, 'integration_test', 'platform_check', 'cases.json'))
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final entry =
        ((pack['dives'] as Map<String, dynamic>)['logs'] as List<dynamic>)
                .firstWhere((l) => (l as Map<String, dynamic>)['id'] == 'uddf')
            as Map<String, dynamic>;
    final bytes = base64Decode(entry['bytes_base64'] as String);
    final logs = made.logStore.folder..createSync(recursive: true);
    File(p.join(logs.path, 'synthetic.uddf')).writeAsBytesSync(bytes);
    final dive = parseLogFile('synthetic.uddf', bytes)!.single;
    final stamp = pyStrftime(
      dive.startTime.add(Duration(minutes: minutes)),
      '%Y:%m:%d %H:%M:%S',
    );
    final media = Directory(p.join(tmp.path, 'dated'))..createSync();
    final clip = p.join(media.path, 'reef.mp4');
    File(_clip).copySync(clip);
    final dated = await Process.run(look.exiftool, [
      '-overwrite_original',
      '-QuickTime:CreationDate=$stamp+00:00',
      '-QuickTime:CreateDate=$stamp',
      clip,
    ]);
    expect(dated.exitCode, 0, reason: '${dated.stderr}');
    return clip;
  }

  for (final engine in _engines) {
    testWidgets('Resize by $engine: a smaller size and a copy for WhatsApp', (
      tester,
    ) async {
      final made = services('resize_$engine', engine: engine);
      await show(tester, made);
      made.openPage('Resize');
      await _wait(
        tester,
        () => find.byType(ConvertionPage).evaluate().isNotEmpty,
        what: 'the Resize page',
      );
      final c =
          // ignore: avoid_dynamic_calls
          (tester.state(find.byType(ConvertionPage)) as dynamic).controller
              as ConvertionController;
      final source = Directory(p.join(tmp.path, 'source'))..createSync();
      final copy = p.join(source.path, 'bars.mp4');
      File(_clip).copySync(copy);
      await c.chooseSources([copy], remember: false);
      await _wait(tester, () => c.sourceSize != null, what: 'its size');
      expect(c.sourceSize, (1920, 1080));
      final out = outFolder('resize_$engine');
      c.chooseDest(out, remember: false);
      for (final name in c.resolutionNames) {
        c.setChecked(name, name == '720p');
      }
      c.setShareChecked(shareWhatsAppKey, true);
      await c.startOrStop();
      await _wait(
        tester,
        () => !c.isRunning,
        what: 'the Resize run',
        seconds: 600,
      );

      // Two files: the 720p video, and the copy to send.
      final written = [
        for (final file in Directory(out).listSync().whereType<File>())
          file.path,
      ];
      expect(written, hasLength(2), reason: '${c.statusText}: $written');
      final share = c.sendable['WhatsApp'];
      expect(share, isNotNull, reason: 'no copy is offered to be shared');
      expect(written, contains(share));
      final sized = written.singleWhere((file) => file != share);
      expect(await look.size(sized), (1280, 720));
      expect((await look.codecs(sized)).$1, 'hevc');
      expect(await look.seconds(sized), closeTo(20, 0.3));
      // The copy: H.264 with AAC, which every phone plays, no larger
      // than the app's size for WhatsApp and no heavier than its rate.
      final (shareVideo, shareSound) = await look.codecs(share!);
      expect((shareVideo, shareSound), ('h264', 'aac'));
      final (shareW, shareH) = await look.size(share);
      expect(shareW, lessThanOrEqualTo(shareWhatsApp.long));
      expect(shareH, lessThanOrEqualTo(shareWhatsApp.short));
      expect(
        await look.videoBitrate(share),
        lessThanOrEqualTo(shareWhatsApp.bitrate * 1.15),
      );
      expect(await look.seconds(share), closeTo(20, 0.3));
      // The page offers it, in its folder (no share sheet on a
      // computer, spec §10.147).
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Copies to share'), findsOneWidget);
    }, timeout: const Timeout(Duration(minutes: 15)));
  }

  testWidgets('Overlay Generator: the overlay of a video\'s dive, on black', (
    tester,
  ) async {
    final made = services('overlay');
    final clip = await clipInADive(made);
    await show(tester, made);
    made.openPage('Overlay Generator');
    await _wait(
      tester,
      () => find.byType(OverlayGeneratorPage).evaluate().isNotEmpty,
      what: 'the Overlay Generator',
    );
    OverlayGeneratorController? controller() =>
        // ignore: avoid_dynamic_calls
        (tester.state(find.byType(OverlayGeneratorPage)) as dynamic).controller
            as OverlayGeneratorController?;
    await _wait(tester, () => controller() != null, what: 'its controller');
    final c = controller()!;
    c.setSourceFiles([clip]);
    // The video's time is inside the kept dive: matched, as a run does.
    await _wait(tester, () => c.diveMatches != null, what: 'the files\' dives');
    expect((c.diveMatches!.files, c.diveMatches!.unmatched), (1, 0));
    final out = outFolder('overlay');
    c
      ..setOutput(out, remember: false)
      ..outputFormat = 'Video on black (HEVC .mp4)'
      ..overlaySize = '1080p (template size)'
      ..selectBrand('generic');
    await c.addOverlay();
    expect(c.overlays, hasLength(1));
    debugPrint(
      'overlay: source "${c.sourceText}" (${c.hasSource}), output '
      '"${c.outputText}", ${c.keptLogsCount} kept logs in '
      '"${c.keptLogsDir}", log file mode ${c.logFileMode}',
    );
    await c.startOrStop();
    await _wait(
      tester,
      () => !c.isRunning && c.statusText != 'Starting…',
      what: 'the overlay run',
      seconds: 600,
    );
    final written = [
      for (final file in Directory(out).listSync().whereType<File>()) file.path,
    ];
    expect(
      written,
      hasLength(1),
      reason: '${c.statusText}: ${c.messages.join('; ')}',
    );
    final video = written.single;
    expect((await look.codecs(video)).$1, 'hevc');
    // As long as the video it is for.
    expect(await look.seconds(video), closeTo(20, 0.5));
    // Something is drawn on the black, and it changes as the dive goes
    // on (the depth, the time): the first and a late frame are neither
    // black nor the same picture.
    final frames = await look.frames(video);
    final early = await look.frameMean(video, 0);
    final late = await look.frameMean(video, frames - 2);
    debugPrint('overlay: $frames frames, early $early, late $late');
    expect(early.reduce((a, b) => a > b ? a : b), greaterThan(1));
    expect(late.reduce((a, b) => a > b ? a : b), greaterThan(1));
  }, timeout: const Timeout(Duration(minutes: 15)));

  testWidgets(
    'Color into Photos (a Mac, the real library): no file left to open',
    (tester) async {
      final made = services('photos', photos: true);
      await show(tester, made);
      final c = await colorWithClip(tester);
      c.setPart(4, 6);
      // The tab "Files" (spec §10.223), then "Save to", "An album in
      // Photos…", the album named, OK.
      await tester.tap(find.byKey(const ValueKey('tool files')));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      await tester.tap(find.text(saveToLabel));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      await tester.tap(find.text(saveToAlbumChoice).last);
      await _wait(
        tester,
        () => find.byType(TextField).evaluate().isNotEmpty,
        what: 'the album\'s dialog',
      );
      await tester.enterText(find.byType(TextField).last, _album);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(keptResultAlbum(made.config), _album);
      expect(p.basename(c.outputText), startsWith('uwmedia_photos_out_'));
      final working = c.outputText;

      await c.startOrStop();
      await _wait(
        tester,
        () => !c.isRunning && c.statusText != 'Starting…',
        what: 'the run',
        seconds: 600,
      );
      expect(c.statusText, startsWith('Finished: 1 done'));
      // The page moves the result into the library: the run's lines say
      // so, nothing is left in the working folder, and neither button
      // is shown (0.2 fixing FIX18).
      await _wait(
        tester,
        () => c.messages.any((line) => line.contains(_album)),
        what: 'the line about the album',
        seconds: 120,
      );
      debugPrint('photos: ${c.messages.join(' | ')}');
      expect(c.writtenFile, isNull);
      expect(find.byKey(const ValueKey('open written')), findsNothing);
      expect(find.byKey(const ValueKey('show written')), findsNothing);
      expect(
        Directory(working).existsSync()
            ? Directory(working).listSync().whereType<File>().toList()
            : const <File>[],
        isEmpty,
      );
    },
    skip: _album.isEmpty || !Platform.isMacOS,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
