// The video timeline (lib/widgets/video_timeline.dart, spec §10.126): a
// touch goes to a time, a drag that starts on an end of the part moves
// that end, a part of a long video shown wide, and the ruler's steps.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/widgets/video_timeline.dart';

void main() {
  test('times and the ruler\'s steps', () {
    expect(timelineTime(0), '0:00');
    expect(timelineTime(65.9), '1:05');
    expect(timelineTime(3.47, tenths: true), '0:03.4');
    expect(timelineTime(600), '10:00');
    // Ninety seconds on 780 pixels: a named tick every ten seconds (87
    // pixels apart); on a phone's 280 every thirty.
    expect(timelineStep(90, 780), 10);
    expect(timelineStep(90, 280), 30);
    // A few seconds: half seconds. A long clip: minutes.
    expect(timelineStep(4, 780), 0.5);
    expect(timelineStep(960, 780), 120);
    expect(timelineStep(36000, 300), 600);
    expect(timelineStep(0, 300), 0.5);
  });

  // Where a point [pixels] along an 800-pixel line is now that the ruler
  // lies between the insets, and how far a drag of [pixels] is.
  double by(double pixels) => pixels / 800 * (800 - 2 * videoTimelineInset);
  double at(double pixels) => videoTimelineInset + by(pixels);

  Future<Rect> pump(
    WidgetTester tester, {
    required List<double> sought,
    required List<(double, double)> parts,
    List<String>? ended,
    double? partStart = 20,
    double? partEnd = 60,
    double from = 0,
    double? until,
    bool handles = true,
    bool enabled = true,
  }) async {
    tester.view.physicalSize = const Size(840, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Material(
          child: Center(
            child: SizedBox(
              width: 800,
              child: VideoTimeline(
                seconds: 100,
                position: 40,
                from: from,
                until: until,
                partStart: partStart,
                partEnd: partEnd,
                minPart: 2,
                enabled: enabled,
                onSeek: sought.add,
                onPart: handles ? (a, b) => parts.add((a, b)) : null,
                onPartEnd: () => ended?.add('end'),
              ),
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byType(VideoTimeline));
    expect(rect.width, 800);
    expect(rect.height, videoTimelineHeight);
    return rect;
  }

  testWidgets('a touch or a drag on the line goes to that time', (
    tester,
  ) async {
    final sought = <double>[];
    final parts = <(double, double)>[];
    final line = await pump(tester, sought: sought, parts: parts);
    // 800 pixels for 100 seconds: 8 a second.
    await tester.tapAt(Offset(line.left + at(320), line.center.dy));
    expect(sought.single, closeTo(40, 0.01));
    sought.clear();
    await tester.dragFrom(
      Offset(line.left + at(320), line.center.dy),
      Offset(by(80), 0),
    );
    expect(sought.last, closeTo(50, 0.01));
    // Past the ends: the ends.
    await tester.dragFrom(
      Offset(line.left + at(700), line.center.dy),
      Offset(by(400), 0),
    );
    expect(sought.last, 100);
    expect(parts, isEmpty);
  });

  testWidgets('a drag from an end of the part moves that end', (tester) async {
    final sought = <double>[];
    final parts = <(double, double)>[];
    final ended = <String>[];
    final line = await pump(tester, sought: sought, parts: parts, ended: ended);
    // The start is at 160 pixels: a drag from near it to 240 (30 s).
    await tester.dragFrom(
      Offset(line.left + at(168), line.center.dy),
      Offset(by(72), 0),
    );
    expect(sought, isEmpty);
    expect(parts.last.$1, closeTo(30, 0.01));
    expect(parts.last.$2, 60);
    expect(ended, ['end']);
    // The end, at 480 pixels, to 90 s; never past the video's end.
    await tester.dragFrom(
      Offset(line.left + at(475), line.center.dy),
      Offset(by(245), 0),
    );
    expect(parts.last.$1, 20);
    expect(parts.last.$2, closeTo(90, 0.01));
    await tester.dragFrom(
      Offset(line.left + at(480), line.center.dy),
      Offset(by(600), 0),
    );
    expect(parts.last, (20.0, 100.0));
    // An end never comes nearer the other than the shortest part.
    await tester.dragFrom(
      Offset(line.left + at(160), line.center.dy),
      Offset(by(500), 0),
    );
    expect(parts.last, (58.0, 60.0));
    // A touch on a handle moves nothing and goes nowhere.
    parts.clear();
    await tester.tapAt(Offset(line.left + at(160), line.center.dy));
    expect(parts, isEmpty);
    expect(sought, isEmpty);
  });

  testWidgets('no part yet: the handles stand at the video\'s ends', (
    tester,
  ) async {
    final sought = <double>[];
    final parts = <(double, double)>[];
    final line = await pump(
      tester,
      sought: sought,
      parts: parts,
      partStart: null,
      partEnd: null,
    );
    await tester.dragFrom(
      Offset(line.left + at(6), line.center.dy),
      Offset(by(154), 0),
    );
    expect(parts.last.$1, closeTo(20, 0.01));
    expect(parts.last.$2, 100);
    expect(sought, isEmpty);
  });

  testWidgets('a part of a long video shown wide', (tester) async {
    final sought = <double>[];
    final parts = <(double, double)>[];
    // The line shows 15 to 65 seconds: 16 pixels a second.
    final line = await pump(
      tester,
      sought: sought,
      parts: parts,
      from: 15,
      until: 65,
    );
    await tester.tapAt(Offset(line.left + at(400), line.center.dy));
    expect(sought.single, closeTo(40, 0.01));
    // The part's start (20 s) is 80 pixels in.
    await tester.dragFrom(
      Offset(line.left + at(80), line.center.dy),
      Offset(by(-48), 0),
    );
    expect(parts.last.$1, closeTo(17, 0.01));
  });

  testWidgets('shown only, and switched off', (tester) async {
    final sought = <double>[];
    final parts = <(double, double)>[];
    // Without a way to move the part, a drag from its end goes to a time.
    var line = await pump(tester, sought: sought, parts: parts, handles: false);
    await tester.dragFrom(
      Offset(line.left + at(160), line.center.dy),
      Offset(by(80), 0),
    );
    expect(parts, isEmpty);
    expect(sought.last, closeTo(30, 0.01));
    // Switched off (a run goes on): nothing happens.
    sought.clear();
    line = await pump(tester, sought: sought, parts: parts, enabled: false);
    await tester.tapAt(Offset(line.left + at(320), line.center.dy));
    await tester.dragFrom(
      Offset(line.left + at(160), line.center.dy),
      Offset(by(80), 0),
    );
    expect(sought, isEmpty);
    expect(parts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('several parts: the others as bands, the chosen one with the '
      'handles (spec §10.167)', (tester) async {
    final sought = <double>[];
    final parts = <(double, double)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 800,
              child: VideoTimeline(
                seconds: 100,
                position: 50,
                partStart: 40,
                partEnd: 60,
                others: const [
                  (start: 5.0, end: 15.0),
                  (start: 80.0, end: 90.0),
                ],
                depths: const [
                  (seconds: 0.0, depth: 5.0),
                  (seconds: 50.0, depth: 18.5),
                  (seconds: 100.0, depth: 6.0),
                ],
                depthText: (metres) => '${metres.round()} m',
                height: 96,
                onSeek: sought.add,
                onPart: (a, b) => parts.add((a, b)),
              ),
            ),
          ),
        ),
      ),
    );
    final line = tester.getRect(find.byType(VideoTimeline));
    expect(line.height, 96);
    expect(tester.takeException(), isNull);
    const inset = videoTimelineInset;
    double x(double seconds) =>
        line.left + inset + seconds / 100 * (800 - 2 * inset);
    // A touch on another part's band goes to that time, and takes no
    // handle: the handles are the chosen part's.
    await tester.tapAt(Offset(x(10), line.top + 10));
    expect(sought.single, closeTo(10, 0.2));
    expect(parts, isEmpty);
    // A drag from the chosen part's end moves it.
    await tester.dragFrom(
      Offset(x(60), line.top + 10),
      Offset(x(70) - x(60) + 20, 0),
    );
    expect(parts, isNotEmpty);
    expect(parts.last.$1, 40);
    expect(parts.last.$2, greaterThan(60));
  });
}
