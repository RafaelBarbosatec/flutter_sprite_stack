import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/main.dart';
import 'package:sprite_stack_race/race/race_screen.dart';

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
    expect(find.text('CORRER AGORA'), findsOneWidget);
    expect(find.text('INTERLAGOS'), findsOneWidget);

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('CORRER AGORA'), findsOneWidget);
  });

  testWidgets('the race button opens the game', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const SpriteStackRaceApp());
    await tester.pump();

    await tester.tap(find.text('CORRER AGORA'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(RaceScreen), findsOneWidget);
  });
}
