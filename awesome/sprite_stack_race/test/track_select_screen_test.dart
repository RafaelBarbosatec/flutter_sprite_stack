import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/app_theme.dart';
import 'package:sprite_stack_race/garage/car_spec.dart';
import 'package:sprite_stack_race/race/track/track_layout.dart';
import 'package:sprite_stack_race/setup/race_setup.dart';
import 'package:sprite_stack_race/setup/track_select_screen.dart';

void main() {
  testWidgets('the track picker fits a landscape phone without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: const TrackSelectScreen(car: CarSpec.f1),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('PISTA E VOLTAS'), findsOneWidget);
    expect(find.text('INICIAR CORRIDA'), findsOneWidget);
    for (final laps in const ['2', '3', '5']) {
      expect(find.text(laps), findsOneWidget);
    }
  });

  testWidgets('the track picker fits a portrait phone without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: const TrackSelectScreen(car: CarSpec.f1),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('INICIAR CORRIDA'), findsOneWidget);
  });

  testWidgets('start returns the chosen circuit, laps and car', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    RaceSetup? setup;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRaceTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  setup = await Navigator.of(context).push<RaceSetup>(
                    MaterialPageRoute<RaceSetup>(
                      builder: (_) => const TrackSelectScreen(car: CarSpec.f1),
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('5'));
    await tester.pump();

    await tester.tap(find.text('INICIAR CORRIDA'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(setup, isNotNull);
    expect(setup!.car.id, 'f1');
    expect(setup!.laps, 5);
    expect(setup!.layout.id, kTracks.first.id);
  });
}
