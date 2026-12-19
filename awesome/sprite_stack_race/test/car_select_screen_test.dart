import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/app_theme.dart';
import 'package:sprite_stack_race/garage/car_select_screen.dart';
import 'package:sprite_stack_race/garage/car_spec.dart';
import 'package:sprite_stack_race/widgets/page_carousel.dart';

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
                          const CarSelectScreen(selected: CarSpec.f1),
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
    expect(find.text('F1'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('car-f1')),
        matching: find.text('ESCOLHER'),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(picked?.id, 'f1');
  });

  testWidgets('the garage is a centred carousel that fits a landscape phone',
      (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: const CarSelectScreen(selected: CarSpec.f1),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(tester.takeException(), isNull);
    // The current car (F1) is the centred page; the next one peeks in from
    // the right, smaller. A pixel of tolerance: the "ATUAL" badge recentres
    // the title inside the card.
    final centre = tester.getCenter(find.byKey(const ValueKey('car-f1'))).dx;
    expect(
      centre,
      closeTo(844 / 2, 3),
    );
    expect(
      tester.getCenter(find.byKey(const ValueKey('car-ferrari_458'))).dx,
      greaterThan(centre),
    );
  });

  testWidgets('tapping the card body does not pick the car', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    CarSpec? picked;
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  opened = true;
                  picked = await Navigator.of(context).push<CarSpec>(
                    MaterialPageRoute<CarSpec>(
                      builder: (_) =>
                          const CarSelectScreen(selected: CarSpec.f1),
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
    expect(opened, isTrue);

    // The name sits inside the card but outside the red button: it used to
    // select the car, which made a stray tap while picking a livery quit.
    await tester.tap(find.text('F1'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(picked, isNull);
    expect(find.text('ESCOLHA SEU CARRO'), findsOneWidget);
  });

  testWidgets('a mouse drag advances the carousel (web)', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: const CarSelectScreen(selected: CarSpec.f1),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // A PageView ignores mouse drags on the web by default; the carousel
    // handles the gesture itself so dragging with the mouse works.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PageCarousel)),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(-400, 0));
    await gesture.up();
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(tester.takeException(), isNull);
    expect(
      tester.getCenter(find.byKey(const ValueKey('car-ferrari_458'))).dx,
      closeTo(1280 / 2, 4),
    );
  });
}
