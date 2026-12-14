import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/app_theme.dart';
import 'package:sprite_stack_race/widgets/page_carousel.dart';

Widget _app(
    {required double width,
    required double height,
    ValueChanged<int>? onPageChanged}) {
  return MaterialApp(
    theme: buildRaceTheme(),
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          height: height,
          child: PageCarousel(
            itemCount: 3,
            onPageChanged: onPageChanged,
            itemBuilder: (context, index, focused) => Container(
              key: ValueKey('card-$index'),
              color: focused ? RaceColors.accent : RaceColors.surface,
              alignment: Alignment.center,
              child: Text('card $index'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('on a wide screen all three cards are fully on screen',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_app(width: 1200, height: 400));
    await tester.pump();

    // Centre the middle card so it has a neighbour on each side.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PageCarousel)),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(-400, 0));
    await gesture.up();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // The 1200 px box is centred in the 1280 window: measure relative to it.
    final origin = tester.getTopLeft(find.byType(PageCarousel)).dx;

    for (final index in [0, 1, 2]) {
      final rect = tester.getRect(find.byKey(ValueKey('card-$index')));
      expect(rect.left - origin, greaterThanOrEqualTo(0),
          reason: 'card $index left');
      expect(rect.right - origin, lessThanOrEqualTo(1200),
          reason: 'card $index right');
    }

    // The centre card is the big one.
    final centre = tester.getRect(find.byKey(const ValueKey('card-1')));
    final side = tester.getRect(find.byKey(const ValueKey('card-0')));
    expect(centre.width, greaterThan(side.width));
  });

  testWidgets('on a phone the neighbours end inside the viewport',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_app(width: 390, height: 500));
    await tester.pump();

    // The right neighbour is tucked behind the centre card, but its outer
    // edge stops 12 px before the screen edge instead of being sliced by it.
    final right = tester.getRect(find.byKey(const ValueKey('card-1')));
    expect(right.right, lessThanOrEqualTo(390 - 11));
    expect(right.left, greaterThanOrEqualTo(0));
  });

  testWidgets('a mouse drag changes page', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pages = <int>[];
    await tester.pumpWidget(
      _app(width: 1000, height: 400, onPageChanged: pages.add),
    );
    await tester.pump();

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

    expect(pages, [1]);
    expect(
      tester.getCenter(find.byKey(const ValueKey('card-1'))).dx,
      closeTo(640, 4),
    );
  });

  testWidgets('tapping a side card brings it to the centre', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pages = <int>[];
    await tester.pumpWidget(
      _app(width: 1000, height: 400, onPageChanged: pages.add),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('card-1')), warnIfMissed: false);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(pages, [1]);
  });

  testWidgets('a side card cannot be pressed until it is in the centre',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 1000,
              height: 400,
              child: PageCarousel(
                itemCount: 3,
                itemBuilder: (context, index, focused) => GestureDetector(
                  key: ValueKey('card-$index'),
                  onTap: () => taps++,
                  child: const ColoredBox(color: RaceColors.surface),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Card 1 is a side card: its tap goes to the carousel (focus), not to the
    // card itself.
    await tester.tap(find.byKey(const ValueKey('card-1')), warnIfMissed: false);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(taps, 0);
  });
}
