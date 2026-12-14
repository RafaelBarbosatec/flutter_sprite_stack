import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/garage/car_select_screen.dart';
import 'package:sprite_stack_race/main.dart';
import 'package:sprite_stack_race/race/race_screen.dart';
import 'package:sprite_stack_race/setup/track_select_screen.dart';

void main() {
  testWidgets('home fits a phone and a desktop without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const SpriteStackRaceApp());
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('JOGAR'), findsOneWidget);

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('JOGAR'), findsOneWidget);
  });

  testWidgets('home has a single action: play', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const SpriteStackRaceApp());
    await tester.pump();

    // Car, circuit and laps moved behind this button: the home is a poster
    // with one way forward. `is` instead of `byType`: FilledButton.icon builds
    // a private subclass whose runtimeType is not FilledButton.
    expect(find.byWidgetPredicate((w) => w is FilledButton), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is OutlinedButton), findsNothing);
    expect(find.byWidgetPredicate((w) => w is TextButton), findsNothing);
    expect(find.byWidgetPredicate((w) => w is IconButton), findsNothing);
  });

  testWidgets('home fits a landscape phone without overflow', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(const SpriteStackRaceApp());
    await tester.pump();

    for (final size in const [
      Size(844, 390), // iPhone 14 landscape
      Size(667, 375), // small phone landscape
      Size(932, 430), // Pro Max landscape
    ]) {
      tester.view.physicalSize = size;
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('JOGAR'), findsOneWidget);
    }
  });

  testWidgets('play runs garage, then track, then the race', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const SpriteStackRaceApp());
    await tester.pump();

    await tester.tap(find.text('JOGAR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(CarSelectScreen), findsOneWidget);

    // The carousel starts on the current car (F1): its card is the one whose
    // button is live — the neighbours are focused, not pressed.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('car-f1')),
        matching: find.text('ESCOLHER'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(TrackSelectScreen), findsOneWidget);

    await tester.tap(find.text('5'));
    await tester.pump();

    await tester.tap(find.text('INICIAR CORRIDA'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final race = tester.widget<RaceScreen>(find.byType(RaceScreen));
    expect(race.car.id, 'f1');
    expect(race.laps, 5);
    expect(race.layout.id, 'interlagos');
  });
}
