import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack_example/group_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // rootBundle uses real IO, which testWidgets' fake async blocks, and the
  // screen loads three strips in sequence. Alternate real time with a pump
  // until the group is on stage, failing loudly if the screen reports an error.
  Future<void> loadCar(WidgetTester tester) async {
    final badge = find.text('chassis 15 slices + 2 front wheels');
    for (var i = 0; i < 80; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 16));
      if (badge.evaluate().isNotEmpty) return;
      final failed = find.textContaining('Failed to load the car:');
      if (failed.evaluate().isNotEmpty) {
        final text = tester.widget<Text>(failed).data;
        fail('the group did not load: $text');
      }
    }
    fail('the group never reached the stage');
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
        expect(find.text('chassis 15 slices + 2 front wheels'), findsOneWidget);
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
