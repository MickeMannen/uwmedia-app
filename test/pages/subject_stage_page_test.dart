// The subject stage as it is shown (lib/pages/color/subject_stage_page.dart,
// spec §10.120 and §10.121): the three steps beside the picture on a wide
// window and as tabs on a phone, the player's controls, the timeline, and
// what a drag on the picture does.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/crop/crop_track.dart';
import 'package:uwmedia_app/core/crop/subject_follow.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart' show SubjectTracker;
import 'package:uwmedia_app/pages/color/subject_stage.dart';
import 'package:uwmedia_app/pages/color/subject_stage_page.dart';

class _Tracker implements SubjectTracker {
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
    await Future<void>.delayed(const Duration(milliseconds: 30));
    if (backward) {
      // Nothing before the box: the guided flow follows forward only.
      return (boxes: const <TrackedBox>[], lost: null, stopped: false);
    }
    return (
      boxes: [
        for (var i = 0; i <= 500; i++)
          TrackedBox(
            start + i / 50,
            0.3 + 0.2 * i / 500 + (i >= 300 ? 0.15 : 0),
            0.4,
            0.1,
            0.2,
            confidence: 0.9,
          ),
      ],
      lost: null,
      stopped: false,
    );
  }

  @override
  Future<void> stopTracking() async => stops++;
}

void main() {
  late ui.Image picture;

  SubjectStage stage() => SubjectStage(
    path: '/m/Abyss.MP4',
    fps: 50,
    seconds: 65,
    width: 3840,
    height: 2160,
    stillWidth: 1920,
    frameAt: (seconds, w, h) async => RgbImage(w, h, Uint8List(w * h * 3)),
    player: null,
    lookOf: (frame) async => null,
    imageOf: (frame, look) async => picture.clone(),
    at: 12.16,
    shapes: const [
      ShareShape.asShot,
      ShareShape.portraitCropped,
      ShareShape.squareCropped,
    ],
    shape: ShareShape.portraitCropped,
    partStart: 4,
    partEnd: 57,
  );

  // A tracker that has the subject going right, with a jump on the way.
  SubjectStage followable() => SubjectStage(
    path: '/m/Abyss.MP4',
    fps: 50,
    seconds: 65,
    width: 3840,
    height: 2160,
    stillWidth: 1920,
    frameAt: (seconds, w, h) async => RgbImage(w, h, Uint8List(w * h * 3)),
    player: null,
    lookOf: (frame) async => null,
    imageOf: (frame, look) async => picture.clone(),
    at: 12.16,
    shapes: const [
      ShareShape.asShot,
      ShareShape.portraitCropped,
      ShareShape.squareCropped,
    ],
    tracker: _Tracker(),
  );

  Future<SubjectStage> pump(
    WidgetTester tester,
    Size size, {
    bool fine = true,
    bool tracker = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    picture = (await tester.runAsync(
      () => createTestImage(width: 16, height: 9),
    ))!;
    final s = tracker ? followable() : stage();
    addTearDown(s.dispose);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: SubjectStagePage(stage: s),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    if (fine) {
      // The fine-tuning by hand, by way of the steps: the shape, then
      // "Advanced" on the step that places the window, or
      // "Place the window by hand instead" on the one that marks the
      // subject where a tracker follows it (that stage has no shape
      // yet: the portrait one).
      if (tracker) {
        await tester.tap(
          find.byKey(const ValueKey('guided shape portraitCropped')),
        );
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('guided next')));
      await tester.pump();
      await tester.tap(
        find.byKey(ValueKey(tracker ? 'guided by hand' : 'guided fine')),
      );
      await tester.pump();
    }
    return s;
  }

  Future<void> real(WidgetTester tester, [int ms = 100]) async {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pump();
  }

  Finder key(String name) => find.byKey(ValueKey(name));

  test('a time: minutes, seconds and the frame of the second', () {
    expect(stageTime(0, 50), '0:00.00');
    expect(stageTime(12.16, 50), '0:12.08');
    expect(stageTime(65, 50), '1:05.00');
    expect(stageTime(59.98, 50), '0:59.49');
    expect(stageTime(1 / 3, 30), '0:00.10');
    // 29.97 a second counts as 30; no rate at all as 30 too.
    expect(stageTime(2, 29.97), '0:01.29');
    expect(stageTime(1, 0), '0:01.00');
  });

  testWidgets('closed: the picture is drawn until the page is gone', (
    tester,
  ) async {
    // The stage ends when "Done" is pressed, and the page is drawn while
    // it fades: with the stage's own picture, already thrown away, each
    // of those frames was an error (owner's report, 2026-12-02).
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    picture = (await tester.runAsync(
      () => createTestImage(width: 16, height: 9),
    ))!;
    final s = stage();
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: ValueListenableBuilder(
            valueListenable: show,
            builder: (_, shown, _) => AnimatedOpacity(
              opacity: shown ? 1 : 0.5,
              duration: const Duration(milliseconds: 200),
              child: SubjectStagePage(stage: s),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(s.image, isNotNull);
    // The stage ends; the page is drawn again, several times.
    s.dispose();
    show.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide window without a tracker: no subject to draw, the '
      'window and the keyframes (owner on Windows, 2026-12-18; spec '
      '§10.222)', (tester) async {
    await pump(tester, const Size(1280, 800));
    expect(find.text('1 · SUBJECT'), findsNothing);
    expect(find.text('Draw subject'), findsNothing);
    expect(key('subject follow'), findsNothing);
    expect(find.text('1 · CROP WINDOW'), findsOneWidget);
    expect(find.text('2 · KEYFRAMES'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone without a tracker: no Subject tab (spec §10.222)', (
    tester,
  ) async {
    await pump(tester, const Size(390, 844));
    expect(key('subject tabs'), findsOneWidget);
    expect(find.text('Subject'), findsNothing);
    expect(find.text('Window'), findsOneWidget);
    expect(find.text('Keyframes'), findsOneWidget);
    expect(key('subject follow'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide window: the three steps beside the picture', (
    tester,
  ) async {
    final s = await pump(tester, const Size(1280, 800), tracker: true);
    expect(find.text('Follow a subject · Abyss.MP4'), findsOneWidget);
    expect(find.text('1 · SUBJECT'), findsOneWidget);
    expect(find.text('2 · CROP WINDOW'), findsOneWidget);
    expect(find.text('3 · KEYFRAMES'), findsOneWidget);
    expect(key('subject tabs'), findsNothing);
    expect(find.text('0:12.08 / 1:05.00', findRichText: true), findsOneWidget);
    // No subject drawn yet: following's button is there, and off.
    expect(
      tester.widget<FilledButton>(key('subject follow')).onPressed,
      isNull,
    );
    expect(find.text('No subject chosen.'), findsOneWidget);

    // Placing by hand opens with the window's tool: with "Draw subject"
    // a drag draws the subject's box.
    await tester.tap(find.text('Draw subject'));
    await tester.pump();
    final picture = tester.getRect(key('subject picture'));
    await tester.dragFrom(
      picture.center - const Offset(60, 40),
      const Offset(120, 80),
    );
    await tester.pump();
    expect(s.box, isNotNull);
    expect(s.boxAt, 12.16);
    expect(find.textContaining('Subject chosen at 0:12.08'), findsOneWidget);
    final box = s.box!;
    final before = s.window!;
    // With "Place window" a touch puts the window's middle there, as a
    // keyframe at this time: here a tenth of the picture right of the
    // middle.
    await tester.tap(find.text('Place window'));
    await tester.pump();
    await tester.tapAt(picture.center + Offset(picture.width * 0.1, 0));
    await tester.pump();
    expect(s.box, box);
    expect(s.window!.center.dx, closeTo(0.6, 0.01));
    expect(s.window!.left, greaterThan(before.left + 0.05));
    expect(s.track.keyframes.single.byHand, isTrue);
    expect(s.track.keyframes.single.seconds, 12.16);
    // A drag takes it along by as far as the finger goes (from anywhere,
    // owner 2026-11-30): a tenth of the picture to the left.
    await tester.dragFrom(picture.center, Offset(-picture.width * 0.1, 0));
    await tester.pump();
    expect(s.window!.center.dx, closeTo(0.5, 0.01));
    expect(s.track.keyframes, hasLength(1));

    // The window centred on the subject, and the subject cleared.
    await tester.tap(key('subject centre'));
    await tester.pump();
    expect(s.window!.center.dx, closeTo(box.center.dx, 0.01));
    await tester.tap(key('subject clear'));
    await tester.pump();
    expect(s.box, isNull);
  });

  testWidgets('a wide window: keyframes, the window, the views', (
    tester,
  ) async {
    final s = await pump(tester, const Size(1280, 900));
    expect(
      find.textContaining('None: the window stands still.'),
      findsOneWidget,
    );
    expect(find.textContaining('touch the subject'), findsWidgets);
    await tester.ensureVisible(key('subject add key'));
    await tester.tap(key('subject add key'));
    await tester.pump();
    expect(s.track.keyframes.single.seconds, 12.16);
    expect(find.text('0:12.08'), findsOneWidget);
    expect(find.text('by hand'), findsOneWidget);
    expect(find.textContaining('1 set.'), findsOneWidget);

    // A tap on the timeline goes there; a second keyframe.
    final line = tester.getRect(key('subject time'));
    await tester.tapAt(Offset(line.left + line.width * 0.5, line.center.dy));
    await real(tester, 200);
    expect(s.position, closeTo(32.5, 0.1));
    await tester.tap(key('subject add key'));
    await tester.pump();
    expect(s.track.keyframes, hasLength(2));
    // A tap on a keyframe in the list goes to it; its cross removes it.
    await tester.ensureVisible(key('subject key 0'));
    await tester.tap(find.text('0:12.08'));
    await real(tester, 200);
    expect(s.position, 12.16);
    await tester.tap(key('subject key 1 remove'));
    await tester.pump();
    expect(s.track.keyframes, hasLength(1));
    await tester.ensureVisible(key('subject clear keys'));
    await tester.tap(key('subject clear keys'));
    await tester.pump();
    expect(s.track.isEmpty, isTrue);

    // The window's shape and size.
    await tester.ensureVisible(key('subject shape'));
    await tester.tap(key('subject shape'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Square 1:1').last);
    await tester.pumpAndSettle();
    expect(s.shape, ShareShape.squareCropped);
    await tester.drag(key('subject size'), const Offset(80, 0));
    await tester.pump();
    expect(s.windowSize, lessThan(1));
    await tester.drag(key('subject smoothness'), const Offset(-200, 0));
    await tester.pump();
    expect(s.smoothness, 0);

    // A frame on and back, the speed, the views.
    await tester.tap(key('subject on'));
    await real(tester, 200);
    expect(s.position, closeTo(12.18, 1e-9));
    await tester.tap(key('subject back'));
    await real(tester, 200);
    expect(s.position, closeTo(12.16, 1e-9));
    await tester.tap(key('subject speed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2×').last);
    await tester.pumpAndSettle();
    expect(s.speed, 2);
    final whole = tester.getSize(key('subject picture'));
    await tester.tap(key('subject cropped'));
    await tester.pump();
    expect(s.asCropped, isTrue);
    // The window's own shape now: a square.
    final cut = tester.getSize(key('subject picture'));
    expect(cut.width, closeTo(cut.height, 1));
    expect(whole.width, greaterThan(whole.height));
    await tester.tap(key('subject original'));
    await real(tester, 200);
    expect(s.original, isTrue);
  });

  testWidgets('the guided flow: shape, subject, check, result', (tester) async {
    final s = await pump(
      tester,
      const Size(1280, 800),
      fine: false,
      tracker: true,
    );
    // 1: the shape. As shot the whole picture is kept: no way on.
    expect(find.text('Choose the shape of the video'), findsOneWidget);
    expect(find.text('1 of 4'), findsOneWidget);
    expect(s.window, isNull);
    expect(tester.widget<FilledButton>(key('guided next')).onPressed, isNull);
    // "As shot, zoomed in" zooms in by itself; a shape is a window.
    await tester.tap(key('guided shape asShot'));
    await tester.pump();
    expect(s.windowSize, 0.7);
    await tester.tap(key('guided shape portraitCropped'));
    await tester.pump();
    expect(s.shape, ShareShape.portraitCropped);
    // A drag moves the window here.
    final picture = tester.getRect(key('subject picture'));
    final before = s.window!;
    await tester.dragFrom(picture.center, Offset(picture.width * 0.1, 0));
    await tester.pump();
    expect(s.window!.left, greaterThan(before.left + 0.05));
    expect(s.box, isNull);
    await tester.tap(key('guided next'));
    await tester.pump();

    // 2: the subject. No box, nothing to follow.
    expect(find.text('Mark the subject'), findsOneWidget);
    expect(find.text('Follow it'), findsOneWidget);
    expect(tester.widget<FilledButton>(key('guided next')).onPressed, isNull);
    // A drag draws the box now.
    await tester.dragFrom(
      picture.center - const Offset(60, 40),
      const Offset(120, 80),
    );
    await tester.pump();
    expect(s.box, isNotNull);
    await tester.tap(key('guided next'));
    await tester.pump();
    expect(find.text('Following the subject…'), findsOneWidget);
    // The tracker's time passes.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    // 3: the check, by itself once followed: the jump is listed.
    expect(find.text('Check where it may be wrong'), findsOneWidget);
    expect(s.followed.doubtful, hasLength(1));
    expect(find.text('It jumped'), findsOneWidget);
    expect(find.textContaining('In 1 place the window'), findsOneWidget);
    await tester.tap(key('guided doubt 0'));
    await real(tester, 200);
    expect(s.position, closeTo(s.followed.doubtful.single.$1, 1e-9));
    // The window dragged there: a keyframe by hand.
    await tester.dragFrom(picture.center, Offset(picture.width * 0.05, 0));
    await tester.pump();
    expect(s.track.keyframes.where((k) => k.byHand), hasLength(1));
    await tester.tap(key('guided right 0'));
    await tester.pump();
    // The Smoothness is here too (spec §10.268): the followed keyframes
    // are made again at once, the one set by hand stays.
    expect(s.smoothness, subjectSmoothness);
    final followedKeys = s.track.keyframes.where((k) => !k.byHand).toList();
    tester.widget<Slider>(key('guided smoothness')).onChanged!(1);
    await tester.pump();
    expect(s.smoothness, 1);
    expect(
      s.track.keyframes.where((k) => !k.byHand).toList(),
      isNot(followedKeys),
    );
    expect(s.track.keyframes.where((k) => k.byHand), hasLength(1));
    tester.widget<Slider>(key('guided smoothness')).onChanged!(
      subjectSmoothness,
    );
    await tester.pump();
    expect(s.track.keyframes.where((k) => !k.byHand).toList(), followedKeys);
    await tester.tap(key('guided next'));
    await tester.pump();

    // 4: the result, as cropped.
    expect(find.text('This is what will be written'), findsOneWidget);
    expect(s.asCropped, isTrue);
    final summary = tester.widget<Text>(key('guided summary')).data!;
    expect(summary, contains('Portrait 9:16'));
    expect(summary, contains('Followed 0:12.08 to 0:22.08'));
    expect(summary, contains('1 of 1 doubtful place found right'));
    expect(summary, contains('1 place set by hand'));
    expect(find.text('Done'), findsOneWidget);

    // Back shows the whole picture again; the fine-tuning and back.
    await tester.tap(key('guided back'));
    await tester.pump();
    expect(s.asCropped, isFalse);
    expect(find.text('Check where it may be wrong'), findsOneWidget);
    // Back once more, to the subject as marked: it is followed already,
    // so the way on is Next, and following anew is a choice beside it.
    await tester.tap(key('guided back'));
    await tester.pump();
    expect(find.text('Follow it'), findsNothing);
    expect(find.text('Follow again'), findsOneWidget);
    final followedBefore = s.followed;
    await tester.tap(key('guided next'));
    await tester.pump();
    expect(find.text('Check where it may be wrong'), findsOneWidget);
    expect(identical(s.followed, followedBefore), isTrue);
    await tester.tap(key('guided next'));
    await tester.pump();
    await tester.tap(key('guided fine'));
    await tester.pump();
    expect(find.text('3 · KEYFRAMES'), findsOneWidget);
    expect(s.asCropped, isFalse);
    await tester.tap(key('subject steps'));
    await tester.pump();
    expect(find.text('This is what will be written'), findsOneWidget);

    // Marked again from the check: the box cleared, back at step 2.
    await tester.tap(key('guided back'));
    await tester.pump();
    await tester.tap(key('guided again'));
    await tester.pump();
    expect(find.text('Mark the subject'), findsOneWidget);
    expect(s.box, isNull);
  });

  testWidgets('the space bar plays and stops, on a step and in the '
      'fine-tuning', (tester) async {
    final s = await pump(tester, const Size(1400, 900), fine: false);
    await tester.tap(key('guided next'));
    await tester.pump();
    expect(s.playing, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(s.playing, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await real(tester);
    // What the playing still waited for.
    await tester.pump(const Duration(seconds: 1));
    await real(tester);
    expect(s.playing, isFalse);
    // A button pressed has the focus: the space bar still plays, and
    // does not press the button again.
    await tester.tap(key('guided fine'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(s.playing, isTrue);
    expect(key('guided fine'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await real(tester);
    // What the playing still waited for.
    await tester.pump(const Duration(seconds: 1));
    await real(tester);
    expect(s.playing, isFalse);
  });

  testWidgets('the guided flow without a tracker, and on a phone', (
    tester,
  ) async {
    final s = await pump(tester, const Size(390, 844), fine: false);
    expect(find.text('Follow a subject'), findsOneWidget);
    expect(find.text('Choose the shape of the video'), findsOneWidget);
    // No player's controls on the first step.
    expect(key('subject play'), findsNothing);
    await tester.tap(key('guided next'));
    await tester.pump();
    // Nothing follows here: the window is placed by hand, on this step
    // (owner, 2026-12-03, Windows and Android: the step drew a subject's
    // box that nothing followed; spec §10.152). Three steps, not four.
    expect(find.text('Next: place the window'), findsNothing);
    expect(find.text('Place the window'), findsOneWidget);
    expect(find.text('2 of 3'), findsOneWidget);
    expect(key('guided by hand'), findsNothing);
    expect(key('subject play'), findsOneWidget);
    expect(find.text('No place set yet: the window stands still.'), findsOne);
    // A drag on the picture moves the window, as a keyframe at this
    // time; no subject's box is drawn.
    final before = s.window!.center;
    final box = tester.getRect(key('subject picture'));
    await tester.dragFrom(box.center, Offset(box.width * 0.2, 0));
    await tester.pump();
    expect(s.box, isNull);
    expect(s.track.keyframes, hasLength(1));
    expect(s.window!.center.dx, greaterThan(before.dx));
    expect(find.text('1 place set.'), findsOneWidget);
    // The fine-tuning is a button away, and the steps a button back.
    await tester.ensureVisible(key('guided fine'));
    await tester.tap(key('guided fine'));
    await tester.pump();
    expect(key('subject tabs'), findsOneWidget);
    await tester.tap(key('subject steps'));
    await tester.pump();
    expect(find.text('Place the window'), findsOneWidget);
    // On to the result: no check of what nothing followed.
    await tester.tap(key('guided next'));
    await tester.pump();
    expect(find.text('This is what will be written'), findsOneWidget);
    expect(find.text('3 of 3'), findsOneWidget);
    await tester.tap(key('guided back'));
    await tester.pump();
    expect(find.text('Place the window'), findsOneWidget);
    expect(s.followed.isEmpty, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opened again: where the work was left', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    picture = (await tester.runAsync(
      () => createTestImage(width: 16, height: 9),
    ))!;
    SubjectStage made({
      Followed followed = const Followed(),
      CropTrack? track,
    }) => SubjectStage(
      path: '/m/Abyss.MP4',
      fps: 50,
      seconds: 65,
      width: 3840,
      height: 2160,
      stillWidth: 1920,
      frameAt: (seconds, w, h) async => null,
      player: null,
      lookOf: (frame) async => null,
      imageOf: (frame, look) async => picture.clone(),
      shapes: const [ShareShape.asShot, ShareShape.squareCropped],
      shape: ShareShape.squareCropped,
      followed: followed,
      track: track,
    );
    // Something followed: at the check.
    final followed = made(
      followed: const Followed(
        boxes: [
          TrackedBox(1, 0.4, 0.4, 0.1, 0.1),
          TrackedBox(2, 0.4, 0.4, 0.1, 0.1),
        ],
      ),
    );
    addTearDown(followed.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: SubjectStagePage(stage: followed),
      ),
    );
    await tester.pump();
    expect(find.text('Followed, nothing looks wrong'), findsOneWidget);
    // Keyframes by hand only, where nothing follows: at the step that
    // places the window (spec §10.152).
    final byHand = made(track: CropTrack(const [CropKeyframe(1, 0.2, 0.5)]));
    addTearDown(byHand.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: SubjectStagePage(key: UniqueKey(), stage: byHand),
      ),
    );
    await tester.pump();
    expect(find.text('Place the window'), findsOneWidget);
    expect(find.text('1 place set.'), findsOneWidget);

    // "Start over" in the steps' top row (0.2 fixing FIX2): asked first
    // when there are keyframes to lose.
    Finder key(String name) => find.byKey(ValueKey(name));
    byHand.setBox(const ui.Rect.fromLTRB(0.2, 0.2, 0.4, 0.4));
    await tester.pump();
    await tester.tap(key('guided start over'));
    await tester.pumpAndSettle();
    expect(find.text('Start over?'), findsOneWidget);
    await tester.tap(find.text('Keep them'));
    await tester.pumpAndSettle();
    expect(byHand.track.keyframes, hasLength(1));
    await tester.tap(key('guided start over'));
    await tester.pumpAndSettle();
    await tester.tap(key('guided start over yes'));
    await tester.pumpAndSettle();
    expect(byHand.track.isEmpty, isTrue);
    expect(byHand.box, isNull);
    expect(byHand.hasWork, isFalse);
    expect((byHand.restAt, byHand.restAtY), (0.5, 0.5));
    // The shape stays, and the guide is at its first step with nothing
    // left to drop.
    expect(byHand.shape, ShareShape.squareCropped);
    expect(find.text('Choose the shape of the video'), findsOneWidget);
    // Three steps where nothing follows.
    expect(find.text('1 of 3'), findsOneWidget);
    expect(key('guided start over'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opened again: the places found right, and a touch that '
      'corrects', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    picture = (await tester.runAsync(
      () => createTestImage(width: 16, height: 9),
    ))!;
    const followed = Followed(
      boxes: [
        TrackedBox(1, 0.4, 0.4, 0.1, 0.1),
        TrackedBox(5, 0.5, 0.4, 0.1, 0.1),
      ],
      doubtful: [(1.0, 1.5), (3.0, 3.5)],
    );
    SubjectStage made(Iterable<(double, double)> right, CropTrack track) =>
        SubjectStage(
          path: '/m/Abyss.MP4',
          fps: 50,
          seconds: 65,
          width: 3840,
          height: 2160,
          stillWidth: 1920,
          frameAt: (seconds, w, h) async => null,
          player: null,
          lookOf: (frame) async => null,
          imageOf: (frame, look) async => picture.clone(),
          shapes: const [ShareShape.asShot, ShareShape.squareCropped],
          shape: ShareShape.squareCropped,
          followed: followed,
          track: track,
          right: right,
          tracker: _Tracker(),
        );
    Finder key(String name) => find.byKey(ValueKey(name));
    bool ticked(int i) =>
        tester.widget<FilterChip>(key('guided right $i')).selected;

    // As the Color page hands it back: one of the two found right before.
    final first = made(
      const [(1.0, 1.5)],
      CropTrack(const [
        CropKeyframe(1, 0.3, 0.5, byHand: false),
        CropKeyframe(5, 0.6, 0.5, byHand: false),
      ]),
    );
    addTearDown(first.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: SubjectStagePage(stage: first),
      ),
    );
    await tester.pump();
    expect(find.text('Check where it may be wrong'), findsOneWidget);
    expect((ticked(0), ticked(1)), (true, false));
    await tester.tap(key('guided right 1'));
    await tester.pump();
    expect((ticked(0), ticked(1)), (true, true));
    expect(first.right, hasLength(2));
    await tester.tap(key('guided right 0'));
    await tester.pump();
    expect(first.right, {(3.0, 3.5)});
    await tester.tap(key('guided next'));
    await tester.pump();
    expect(
      find.textContaining('1 of 2 doubtful places found right'),
      findsOneWidget,
    );

    // Back at the check, a touch on the picture puts the window right
    // there: a keyframe by hand that goes when the subject is followed
    // again (spec §10.155).
    await tester.tap(key('guided back'));
    await tester.pump();
    final shown = tester.getRect(key('subject picture'));
    await tester.tapAt(shown.center + Offset(shown.width * 0.1, 0));
    await tester.pump();
    final set = first.track.keyframes.where((k) => k.byHand).toList();
    expect(set, hasLength(1));
    expect(set.single.correction, isTrue);
    // In the fine-tuning the same touch sets a keyframe that stays.
    await tester.tap(key('guided next'));
    await tester.pump();
    await tester.tap(key('guided fine'));
    await tester.pump();
    final fine = tester.getRect(key('subject picture'));
    await tester.tapAt(fine.center + Offset(fine.width * 0.15, 0));
    await tester.pump();
    final kept = first.track.keyframes.where((k) => k.byHand).toList();
    expect(kept, hasLength(1));
    expect(kept.single.correction, isFalse);

    // Opened again with what the first one had: the same is found right,
    // on the check and in what the last step says.
    final second = made(first.right, first.track);
    addTearDown(second.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: SubjectStagePage(key: UniqueKey(), stage: second),
      ),
    );
    await tester.pump();
    expect((ticked(0), ticked(1)), (false, true));
    await tester.tap(key('guided next'));
    await tester.pump();
    expect(
      find.textContaining('1 of 2 doubtful places found right'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone: the picture on top, the steps as tabs', (tester) async {
    final s = await pump(tester, const Size(390, 844), tracker: true);
    expect(find.text('Follow a subject'), findsOneWidget);
    expect(find.text('1 · SUBJECT'), findsNothing);
    expect(key('subject tabs'), findsOneWidget);
    // Placing by hand opens on the keyframes, which say what to do.
    expect(key('subject add key'), findsOneWidget);
    expect(find.textContaining('touch the subject'), findsOneWidget);
    expect(key('subject follow'), findsNothing);
    // The picture takes the width, or what the controls leave of it.
    expect(tester.getSize(key('subject picture')).width, greaterThan(300));

    // A touch on the picture puts the window's middle there, as a
    // keyframe; one at another time is one more.
    final picture = tester.getRect(key('subject picture'));
    await tester.tapAt(picture.center + Offset(picture.width * 0.1, 0));
    await tester.pump();
    expect(s.window!.center.dx, closeTo(0.6, 0.02));
    expect(s.track.keyframes, hasLength(1));
    expect(s.box, isNull);
    expect(find.textContaining('1 set.'), findsOneWidget);
    // A drag from the window's frame moves it by as far as the finger
    // goes, not its middle under the finger (owner, 2026-11-30).
    final framed = s.window!;
    final edge = Offset(
      picture.left + framed.left * picture.width + 2,
      picture.top + framed.center.dy * picture.height,
    );
    await tester.dragFrom(edge, Offset(-picture.width * 0.15, 0));
    await tester.pump();
    expect(s.window!.center.dx, closeTo(framed.center.dx - 0.15, 0.01));
    expect(s.window!.center.dy, closeTo(framed.center.dy, 0.02));
    expect(s.track.keyframes, hasLength(1), reason: 'the same time');

    // On the Subject tab a drag draws the box and leaves the window.
    await tester.tap(find.text('Subject'));
    await tester.pump();
    expect(key('subject follow'), findsOneWidget);
    expect(key('subject shape'), findsNothing);
    final before = s.window!;
    await tester.dragFrom(
      picture.center - const Offset(40, 30),
      const Offset(80, 60),
    );
    await tester.pump();
    expect(s.box, isNotNull);
    expect(s.window, before);

    // On the Window tab the shape, and a touch places the window again.
    await tester.tap(find.text('Window'));
    await tester.pump();
    expect(key('subject shape'), findsOneWidget);
    final box = s.box;
    await tester.tapAt(picture.center - Offset(picture.width * 0.1, 0));
    await tester.pump();
    expect(s.window!.center.dx, closeTo(0.4, 0.02));
    expect(s.box, box);
    expect(s.track.keyframes, hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
