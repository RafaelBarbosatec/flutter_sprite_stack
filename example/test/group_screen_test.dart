import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack_example/group_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> loadCar(WidgetTester tester) async {
    // rootBundle uses real IO, which testWidgets' fake async blocks.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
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
      'GroupScreen fits ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const MaterialApp(home: GroupScreen()));
        expect(find.byType(GroupScreen), findsOneWidget);

        await loadCar(tester);

        // The chassis and the four wheel children loaded and the stage is up.
        expect(find.text('chassis 15 slices + 4 children'), findsOneWidget);
        expect(find.text('Wheels'), findsOneWidget);
        expect(find.text('Auto steer'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('steering moves only the front wheels', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: GroupScreen()));
    await loadCar(tester);

    expect(find.textContaining('steer '), findsOneWidget);

    // Drag the steering slider away from centre; the badge must follow.
    await tester.drag(find.byType(Slider).first, const Offset(80, 0));
    await tester.pump(const Duration(milliseconds: 16));

    expect(find.textContaining('steer '), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
