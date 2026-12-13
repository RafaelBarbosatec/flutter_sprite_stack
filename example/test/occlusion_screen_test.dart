import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack_example/occlusion_screen.dart';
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
      'OcclusionScreen fits ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const MaterialApp(home: OcclusionScreen()));
        expect(find.byType(OcclusionScreen), findsOneWidget);

        await loadScene(tester);

        expect(find.text('Occlusion'), findsOneWidget);
        expect(find.byType(Switch), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the toggle turns the pull-in off', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: OcclusionScreen()));
    await loadScene(tester);

    await tester.tap(find.byType(Switch));
    await tester.pump(const Duration(milliseconds: 16));

    expect(find.text('occlusion off'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
