import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/hud/race_hud.dart';
import 'package:sprite_stack_race/race/race_entry.dart';
import 'package:sprite_stack_race/race/race_state.dart';

RaceState _race() {
  final race = RaceState(maxSpeed: 480, totalLaps: 3);
  final player = RaceEntry(name: 'F1', isPlayer: true, lapLength: 17000)
    ..laps = 1;
  final bot = RaceEntry(name: 'White', isPlayer: false, lapLength: 17000);
  race
    ..addEntry(player)
    ..addEntry(bot)
    ..startRace();
  return race;
}

Future<void> _pump(
  WidgetTester tester,
  Widget hud, {
  double width = 800,
  double height = 360,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: SizedBox(width: width, height: height, child: hud),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('puts the race numbers in the top pill', (tester) async {
    await _pump(tester, RaceHud(race: _race(), showShortcutHint: false));

    expect(find.text('P1'), findsOneWidget);
    expect(find.text('LAP 1/3'), findsOneWidget);
    expect(find.textContaining('LAST'), findsOneWidget);
    expect(find.textContaining('BEST'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the running order', (tester) async {
    await _pump(tester, RaceHud(race: _race(), showShortcutHint: false));

    expect(find.text('RANKING'), findsOneWidget);
    expect(find.text('F1'), findsOneWidget);
    expect(find.text('White'), findsOneWidget);
  });

  testWidgets('the dash carries speed and gear, not a full column',
      (tester) async {
    await _pump(tester, RaceHud(race: _race(), showShortcutHint: false));

    expect(find.text('0'), findsOneWidget); // speed before the first tick
    expect(find.text('KM/H'), findsOneWidget);
    expect(find.text('1'), findsWidgets); // gear
  });

  testWidgets('the keyboard legend is desktop only', (tester) async {
    await _pump(tester, RaceHud(race: _race(), showShortcutHint: true));
    expect(find.textContaining('handbrake'), findsOneWidget);

    await _pump(tester, RaceHud(race: _race(), showShortcutHint: false));
    expect(find.textContaining('handbrake'), findsNothing);
  });

  testWidgets('fits a 568 px landscape phone without an overflow',
      (tester) async {
    await _pump(
      tester,
      RaceHud(race: _race(), showShortcutHint: false),
      width: 568,
      height: 320,
    );

    expect(tester.takeException(), isNull);
    expect(find.text('KM/H'), findsOneWidget);
    expect(find.text('LAP 1/3'), findsOneWidget);
  });

  testWidgets('anchors to the corners, away from the middle', (tester) async {
    await _pump(tester, RaceHud(race: _race(), showShortcutHint: false));

    final size = tester.getSize(find.byType(RaceHud));
    final pill = tester.getRect(find.text('LAP 1/3'));
    final ranking = tester.getRect(find.text('RANKING'));

    // The lap counter sits around the horizontal centre, at the top.
    expect((pill.center.dx - size.width / 2).abs(), lessThan(120));
    expect(pill.top, lessThan(size.height * 0.25));

    // The standings hug the right edge.
    expect(ranking.right, greaterThan(size.width * 0.75));
  });
}
