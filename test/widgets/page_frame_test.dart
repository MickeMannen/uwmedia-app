// A page's title once on a phone, and a phone page's Start as wide as its
// cards on an iPad (owner on the simulators, 2026-12-19; spec §10.237).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/widgets/run_progress.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

void main() {
  Widget page({required bool inBar}) {
    const frame = PageFrame(title: 'Resize', children: [Text('a card')]);
    return MaterialApp(
      home: Scaffold(body: inBar ? TitleInBar(child: frame) : frame),
    );
  }

  testWidgets('the title is left out where the bar above shows it', (
    tester,
  ) async {
    await tester.pumpWidget(page(inBar: false));
    expect(find.text('Resize'), findsOneWidget);
    await tester.pumpWidget(page(inBar: true));
    expect(find.text('Resize'), findsNothing);
    expect(find.text('a card'), findsOneWidget);
  });

  testWidgets('Start no wider than the cards where a width is given', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1376, 1032);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<double> width({double? maxWidth}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: RunStartBar(
                running: false,
                onStartStop: () {},
                maxWidth: maxWidth,
              ),
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(FilledButton)).width;
    }

    // The whole width less the bar's margins, as on a phone.
    expect(await width(), 1376 - 32);
    // As wide as a page's cards, on the left under them.
    expect(await width(maxWidth: pageFrameMaxWidth), pageFrameMaxWidth);
    expect(tester.getTopLeft(find.byType(FilledButton)).dx, 16);
  });
}
