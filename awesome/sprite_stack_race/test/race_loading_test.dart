import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/app_theme.dart';
import 'package:sprite_stack_race/race/race_loading.dart';
import 'package:sprite_stack_race/race/track/interlagos.dart';

void main() {
  testWidgets('loading identifies the circuit and the lap count',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: const Scaffold(
          body: RaceLoading(layout: interlagos, laps: 3),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(find.text('PREPARANDO O GRID'), findsOneWidget);
    expect(find.text('INTERLAGOS'), findsOneWidget);
    expect(find.text('CARREGANDO'), findsOneWidget);
    expect(find.textContaining('3 VOLTAS'), findsOneWidget);
  });

  testWidgets('loading fits a landscape phone', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: const Scaffold(
          body: RaceLoading(layout: interlagos, laps: 5),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('5 VOLTAS'), findsOneWidget);
  });

  testWidgets('the pen closes a full lap before reporting, then loops',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var laps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: Scaffold(
          body: RaceLoading(
            layout: interlagos,
            laps: 3,
            onLapComplete: () => laps++,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(laps, 0);

    // Halfway through the first lap: the race may not be revealed yet.
    await tester.pump(const Duration(milliseconds: 1200));
    expect(laps, 0);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(laps, 1);

    // Still loading: the pen goes around again, and reports only once.
    await tester.pump(const Duration(milliseconds: 2600));
    expect(laps, 1);
    expect(tester.takeException(), isNull);
  });
}
