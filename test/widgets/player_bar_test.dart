// The bar a video is played from (spec §10.189): its controls, wide and
// narrow.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/widgets/player_bar.dart';

void main() {
  Future<List<String>> pump(
    WidgetTester tester, {
    required double width,
    bool compact = false,
    bool parts = true,
  }) async {
    final pressed = <String>[];
    await tester.binding.setSurfaceSize(const Size(1000, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: PlayerBar(
                name: 'bar',
                compact: compact,
                playing: false,
                time: '1:23.4',
                total: '6:10.0',
                onPlay: () => pressed.add('play'),
                onFrameBack: () => pressed.add('back'),
                onFrameOn: () => pressed.add('on'),
                partSteps: parts,
                onPrevious: () => pressed.add('previous'),
                onNext: () => pressed.add('next'),
                speed: 1,
                onSpeed: compact ? null : (s) => pressed.add('speed $s'),
                trailing: const [Text('more')],
              ),
            ),
          ),
        ),
      ),
    );
    return pressed;
  }

  for (final width in [900.0, 340.0]) {
    testWidgets('every control is there and works, $width wide', (
      tester,
    ) async {
      final pressed = await pump(tester, width: width);
      expect(tester.takeException(), isNull);
      for (final what in [
        'previous',
        'frame back',
        'play',
        'frame on',
        'next',
      ]) {
        await tester.tap(find.byKey(ValueKey('bar $what')));
      }
      expect(pressed, ['previous', 'back', 'play', 'on', 'next']);
      expect(find.text('1:23.4'), findsOneWidget);
      expect(find.text('of 6:10.0'), findsOneWidget);
      expect(find.text('more'), findsOneWidget);
      await tester.tap(find.text('2×'));
      await tester.tap(find.text('½×'));
      expect(pressed.sublist(5), ['speed 2.0', 'speed 0.5']);
    });
  }

  testWidgets('one row on a wide page, two on a narrow one', (tester) async {
    await pump(tester, width: 900);
    final wide = tester.getSize(find.byType(PlayerBar)).height;
    expect(
      tester.getCenter(find.byKey(const ValueKey('bar play'))).dx,
      closeTo(tester.getCenter(find.byType(PlayerBar)).dx, 1),
    );
    await pump(tester, width: 340);
    expect(tester.getSize(find.byType(PlayerBar)).height, greaterThan(wide));
  });

  testWidgets('compact: one low row, no part steps and no speed', (
    tester,
  ) async {
    final pressed = await pump(tester, width: 400, compact: true, parts: false);
    expect(find.byKey(const ValueKey('bar previous')), findsNothing);
    expect(find.byKey(const ValueKey('bar speed')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('bar play')));
    expect(pressed, ['play']);
    expect(tester.getSize(find.byType(PlayerBar)).height, lessThan(56));
  });

  testWidgets('a narrow phone: what stands at the end stays on the screen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(
          body: PlayerBar(
            name: 'bar',
            playing: false,
            time: '1:23.4',
            total: '6:10.0',
            onPlay: () {},
            partSteps: true,
            onSpeed: (_) {},
            leading: [
              FilterChip(
                label: const Text('Overlays'),
                selected: true,
                onSelected: (_) {},
              ),
            ],
            trailing: [
              FilterChip(
                label: const Text('Original'),
                selected: true,
                onSelected: (_) {},
              ),
            ],
          ),
        ),
      ),
    );
    // Nothing overflows (the test would fail on it), and each chip lies
    // whole within the screen.
    for (final label in ['Overlays', 'Original']) {
      final box = tester.getRect(find.widgetWithText(FilterChip, label));
      expect(box.left, greaterThanOrEqualTo(0), reason: label);
      expect(box.right, lessThanOrEqualTo(320), reason: label);
    }
    final speed = tester.getRect(find.byKey(const ValueKey('bar speed')));
    expect(speed.right, lessThanOrEqualTo(320));
  });

  for (final width in [900.0, 560.0]) {
    testWidgets('"Overlays" stands just left of the speed, in its row, '
        '$width wide (owner on Windows, 2026-12-18)', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: PlayerBar(
                  name: 'bar',
                  playing: false,
                  time: '1:23.4',
                  total: '6:10.0',
                  onPlay: () {},
                  onSpeed: (_) {},
                  leading: [
                    FilterChip(
                      label: const Text('Overlays'),
                      selected: true,
                      onSelected: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final chip = tester.getRect(find.widgetWithText(FilterChip, 'Overlays'));
      final speed = tester.getRect(find.byKey(const ValueKey('bar speed')));
      expect(chip.right, lessThanOrEqualTo(speed.left));
      expect(chip.center.dy, closeTo(speed.center.dy, 2));
    });
  }
}
