import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack_example/cutaway_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> loadHouse(WidgetTester tester) async {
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
      'CutawayScreen fits ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const MaterialApp(home: CutawayScreen()));
        expect(find.byType(CutawayScreen), findsOneWidget);

        await loadHouse(tester);

        expect(find.text('Closed'), findsOneWidget);
        expect(find.text('Roof off'), findsOneWidget);
        expect(find.text('Floor plan'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Roof off drops the roof slices from the stack', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CutawayScreen()));
    await loadHouse(tester);

    // The full volume is drawn until the cut is applied.
    expect(find.text('cut: null — full stack'), findsOneWidget);
    expect(find.text('29 of 29 slices'), findsOneWidget);

    await tester.tap(find.text('Roof off'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 16));

    // Slices 17..28 (roof and chimney) are gone; 0..16 stay.
    expect(find.text('SliceCut(top: 17.0)'), findsOneWidget);
    expect(find.text('17 of 29 slices'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
