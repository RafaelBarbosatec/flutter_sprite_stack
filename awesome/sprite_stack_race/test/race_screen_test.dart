import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/difficulty.dart';
import 'package:sprite_stack_race/race/race_screen.dart';

Future<void> _pumpRace(WidgetTester tester, RaceScreen screen) async {
  await tester.pumpWidget(MaterialApp(home: screen));

  // Let the game load assets and run several frames.
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('RaceScreen mounts without throwing', (tester) async {
    await _pumpRace(tester, const RaceScreen());

    expect(tester.takeException(), isNull);
    expect(find.byType(RaceScreen), findsOneWidget);
  });

  testWidgets('RaceScreen accepts a difficulty preset', (tester) async {
    await _pumpRace(
      tester,
      const RaceScreen(difficulty: BotDifficulty.hard),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(RaceScreen), findsOneWidget);
  });
}
