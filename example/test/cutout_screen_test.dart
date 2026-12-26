import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack_example/cutout_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> loadScene(WidgetTester tester) async {
    // rootBundle uses real IO, which testWidgets' fake async blocks.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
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
      'CutoutScreen fits ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const MaterialApp(home: CutoutScreen()));
        expect(find.byType(CutoutScreen), findsOneWidget);

        await loadScene(tester);

        expect(find.text('Hole'), findsOneWidget);
        expect(find.text('Fade'), findsOneWidget);
        expect(find.text('Off'), findsOneWidget);
        expect(find.text('radius'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('selecting Off stops the cutout', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CutoutScreen()));
    await loadScene(tester);

    await tester.tap(find.text('Off'));
    await tester.pump(const Duration(milliseconds: 16));

    expect(find.text('cutout off'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the pixel edge toggles from the app bar', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CutoutScreen()));
    await loadScene(tester);

    expect(find.text('cell'), findsNothing);
    await tester.tap(find.byTooltip('Cutout edge: soft'));
    await tester.pump(const Duration(milliseconds: 16));

    expect(find.textContaining('pixel 2'), findsOneWidget);
    expect(find.text('cell'), findsOneWidget);

    await tester.tap(find.byTooltip('Cutout edge: pixel dither'));
    await tester.pump(const Duration(milliseconds: 16));

    expect(find.textContaining('soft'), findsOneWidget);
    expect(find.text('cell'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
