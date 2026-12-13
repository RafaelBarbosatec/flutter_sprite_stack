import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack_example/palette_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> loadCar(WidgetTester tester) async {
    // rootBundle uses real IO, which testWidgets' fake async blocks.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    });
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
  }

  for (final size in const [
    Size(320, 568), // small phone
    Size(390, 844), // phone portrait
    Size(844, 390), // phone landscape
    Size(1024, 768), // tablet
  ]) {
    testWidgets(
      'PaletteScreen fits ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const MaterialApp(home: PaletteScreen()));
        expect(find.byType(PaletteScreen), findsOneWidget);

        await loadCar(tester);

        expect(find.widgetWithText(ChoiceChip, 'Stock'), findsOneWidget);
        expect(
          find.widgetWithText(ChoiceChip, 'Blue · keys'),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(ChoiceChip, 'Blue · hue'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a key paint reports the exact ARGB map', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: PaletteScreen()));
    await loadCar(tester);

    expect(find.text('stack (no variant)'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Blue · keys'));
    await tester.pump();

    // The readout renders the exact map the demo passed to withPalette.
    expect(
      find.textContaining('withPalette({0xFFD02028'),
      findsOneWidget,
    );

    // Let the variant finish; the stage must keep rendering without errors.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 16));

    expect(tester.takeException(), isNull);
  });
}
