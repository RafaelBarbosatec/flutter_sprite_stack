import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/app_theme.dart';
import 'package:sprite_stack_race/cars/car_select_screen.dart';
import 'package:sprite_stack_race/race/car_spec.dart';

void main() {
  testWidgets('every car in the roster has a loadable slice strip',
      (tester) async {
    // Asset loading does real I/O, which never completes inside the fake async
    // zone of `testWidgets` unless it is wrapped in `runAsync`.
    await tester.runAsync(() async {
      for (final car in CarSpec.roster) {
        final stack = await SpriteStack.load(car.asset, sliceCount: car.slices);
        expect(stack.sliceCount, car.slices);
        stack.dispose();
      }
    });
  });

  testWidgets('the garage lists the roster and pops the picked car',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    CarSpec? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  picked = await Navigator.of(context).push<CarSpec>(
                    MaterialPageRoute<CarSpec>(
                      builder: (_) =>
                          const CarSelectScreen(selected: CarSpec.scarlet),
                    ),
                  );
                },
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('abrir'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(tester.takeException(), isNull);
    expect(find.text('SCARLET'), findsOneWidget);
    expect(find.text('AZURE'), findsOneWidget);

    // Scarlet is the current car, so Azure is the only one with "ESCOLHER".
    await tester.tap(find.text('ESCOLHER'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(picked?.id, 'azure');
  });
}
