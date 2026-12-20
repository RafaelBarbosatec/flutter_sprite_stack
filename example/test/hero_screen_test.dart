import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack_example/hero_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in const [
    Size(320, 568), // small phone
    Size(390, 844), // phone portrait
    Size(844, 390), // phone landscape
    Size(1024, 768), // tablet
  ]) {
    testWidgets(
      'HeroScreen fits ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(
            home: HeroScreen(),
          ),
        );

        expect(find.byType(HeroScreen), findsOneWidget);

        // rootBundle uses real IO, which testWidgets' fake async blocks.
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        });
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));

        // Both clip buttons built and nothing overflowed at this size.
        expect(find.text('Idle'), findsOneWidget);
        expect(find.text('Run'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
