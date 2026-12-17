import 'package:bonfire/bonfire.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/car/f1_car.dart';
import 'package:sprite_stack_race/race/difficulty.dart';
import 'package:sprite_stack_race/race/fx/skid_marks.dart';
import 'package:sprite_stack_race/race/race_loading.dart';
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

  testWidgets('the race opens on the dark loading screen', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RaceScreen()));
    await tester.pump();

    // The first frame is the loading screen, not an empty scaffold: the
    // Bonfire world is built on the frame after.
    expect(find.byType(RaceLoading), findsOneWidget);
    expect(find.text('PREPARANDO O GRID'), findsOneWidget);

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the loading screen is never cut short (holds for one lap)',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RaceScreen()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));

    // Even if the assets were already cached, the screen waits for the pen
    // to close the lap: at 1.2 s it is still fully opaque.
    expect(find.byType(RaceLoading), findsOneWidget);
    final fade = tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.byType(RaceLoading),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(fade.opacity, 1.0);

    await tester.pump(const Duration(milliseconds: 3000));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the grid can leave the line under throttle', (tester) async {
    await _pumpRace(tester, const RaceScreen());

    final bonfire = tester.widget<BonfireWidget>(find.byType(BonfireWidget));
    final bots = bonfire.components!.whereType<F1Car>().toList();
    final start = bots.first.entry.position;

    // Skip the start lights: from here on the bots drive flat out.
    bots.first.race.startRace();
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final moved = (bots.first.entry.position - start).distance;
    expect(
      moved,
      greaterThan(40),
      reason: 'a 1 px/s standstill snap used to swallow the whole throttle',
    );
  });

  testWidgets('opponents share the skid marks layer', (tester) async {
    await _pumpRace(tester, const RaceScreen());

    final bonfire = tester.widget<BonfireWidget>(find.byType(BonfireWidget));
    final components = bonfire.components!;
    final skids = components.whereType<SkidMarks>().single;
    final bots = components.whereType<F1Car>().toList();

    // The player is passed as `player:`; the bots come in `components:`.
    expect(bots, hasLength(2));
    for (final bot in bots) {
      expect(bot.skids, same(skids),
          reason: 'a bot that brakes must leave marks like the player');
    }
  });
}
