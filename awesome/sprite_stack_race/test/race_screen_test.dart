import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/race_screen.dart';

void main() {
  testWidgets('RaceScreen mounts without throwing', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: RaceScreen()),
    );

    // Let the game load assets and run several frames.
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(tester.takeException(), isNull);
    expect(find.byType(RaceScreen), findsOneWidget);
  });
}
