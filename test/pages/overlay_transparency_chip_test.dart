// The chip of an overlay's picture transparency and its slider (spec
// §10.260).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/pages/shared/overlay_transparency_chip.dart';

void main() {
  final tried = <double>[];
  Future<List<double>> pump(WidgetTester t, Size size) async {
    final picked = <double>[];
    tried.clear();
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: OverlayTransparencyChip(
              title: 'Symbios HUD · Main Screen',
              value: 0.6,
              onPick: picked.add,
              onTry: tried.add,
            ),
          ),
        ),
      ),
    );
    return picked;
  }

  testWidgets('the chip shows the transparency; its slider sets it on '
      'release, in steps of 5 %', (t) async {
    final picked = await pump(t, const Size(1200, 800));
    expect(find.text('40 %'), findsOneWidget);
    await t.tap(find.byType(ActionChip));
    await t.pumpAndSettle();
    // Under the chip, not a dialog over the picture.
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      t.getTopLeft(find.byType(Slider)).dy,
      greaterThan(t.getBottomLeft(find.byType(ActionChip)).dy),
    );
    expect(
      t.getTopRight(find.byType(Slider)).dx,
      lessThanOrEqualTo(t.getTopRight(find.byType(ActionChip)).dx),
    );
    expect(find.text('Symbios HUD · Main Screen'), findsOneWidget);
    final slider = t.widget<Slider>(find.byType(Slider));
    expect(slider.value, closeTo(0.4, 1e-9));
    expect(slider.divisions, 20);
    slider.onChanged!(0.65);
    await t.pump();
    expect(find.text('65 %'), findsWidgets);
    // The preview follows the slider; the value is kept when let go.
    expect(tried.single, closeTo(0.35, 1e-9));
    expect(picked, isEmpty);
    slider.onChangeEnd!(0.65);
    expect(picked.single, closeTo(0.35, 1e-9));
  });

  testWidgets('on a phone the slider comes in a sheet from the bottom', (
    t,
  ) async {
    await pump(t, const Size(390, 844));
    await t.tap(find.byType(ActionChip));
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
  });

  testWidgets('greyed out without a pick, saying why', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OverlayTransparencyChip(
            title: 'x',
            value: 1,
            onPick: null,
            why: 'A video on black has nothing to see through.',
          ),
        ),
      ),
    );
    expect(t.widget<ActionChip>(find.byType(ActionChip)).onPressed, isNull);
    expect(
      find.byTooltip('A video on black has nothing to see through.'),
      findsOneWidget,
    );
  });
}
