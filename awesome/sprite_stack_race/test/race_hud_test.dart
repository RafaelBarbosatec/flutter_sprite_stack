import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/hud/minimap.dart';
import 'package:sprite_stack_race/race/hud/race_hud.dart';
import 'package:sprite_stack_race/race/race_entry.dart';
import 'package:sprite_stack_race/race/race_state.dart';
import 'package:sprite_stack_race/race/track/track.dart';

RaceState _race() {
  final race = RaceState(maxSpeed: 480, totalLaps: 3);
  final player = RaceEntry(name: 'F1', isPlayer: true, lapLength: 17000)
    ..laps = 1;
  final bot = RaceEntry(name: 'Ferrari 458', isPlayer: false, lapLength: 17000);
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
  late final Track track = Track();

  testWidgets('puts the race numbers in the top pill', (tester) async {
    await _pump(
      tester,
      RaceHud(race: _race(), track: track, showShortcutHint: false),
    );

    expect(find.text('P1'), findsOneWidget);
    expect(find.text('LAP 1/3'), findsOneWidget);
    expect(find.textContaining('LAST'), findsOneWidget);
    expect(find.textContaining('BEST'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the running order', (tester) async {
    await _pump(
      tester,
      RaceHud(race: _race(), track: track, showShortcutHint: false),
    );

    expect(find.text('RANKING'), findsOneWidget);
    expect(find.text('F1'), findsOneWidget);
    expect(find.text('Ferrari 458'), findsOneWidget);
  });

  testWidgets('the minimap sits in the top-right corner', (tester) async {
    final race = _race();
    race.playerEntry!.position = const Offset(120, 90);
    await _pump(
      tester,
      RaceHud(race: race, track: track, showShortcutHint: false),
    );

    expect(find.byType(MiniMap), findsOneWidget);
    final map = tester.getRect(find.byType(MiniMap));
    final size = tester.getSize(find.byType(RaceHud));
    expect(map.top, lessThan(size.height * 0.25));
    expect(map.right, greaterThan(size.width * 0.75));

    // The standings stay on screen, underneath the map.
    final ranking = tester.getRect(find.text('RANKING'));
    expect(ranking.top, greaterThan(map.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the dash carries speed and gear, not a full column',
      (tester) async {
    await _pump(
      tester,
      RaceHud(race: _race(), track: track, showShortcutHint: false),
    );

    expect(find.text('0'), findsOneWidget); // speed before the first tick
    expect(find.text('KM/H'), findsOneWidget);
    expect(find.text('1'), findsWidgets); // gear
  });

  testWidgets('the dash keeps its width when the speed hits 100 km/h',
      (tester) async {
    final race = _race();
    race.tick(0.15, 99);
    await _pump(
      tester,
      RaceHud(race: race, track: track, showShortcutHint: false),
    );
    final at99 = tester.getRect(find.text('KM/H'));
    expect(find.text('99'), findsOneWidget);

    race.tick(0.15, 101);
    await tester.pump();
    final at101 = tester.getRect(find.text('KM/H'));
    expect(find.text('101'), findsOneWidget);

    // The panel is sized by its content: a wider speed must not grow it.
    expect(at101.left, at99.left);
    expect(at101.width, at99.width);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the keyboard legend is desktop only', (tester) async {
    await _pump(
      tester,
      RaceHud(race: _race(), track: track, showShortcutHint: true),
    );
    expect(find.textContaining('handbrake'), findsOneWidget);

    await _pump(
      tester,
      RaceHud(race: _race(), track: track, showShortcutHint: false),
    );
    expect(find.textContaining('handbrake'), findsNothing);
  });

  testWidgets('fits a 568 px landscape phone without an overflow',
      (tester) async {
    await _pump(
      tester,
      RaceHud(race: _race(), track: track, showShortcutHint: false),
      width: 568,
      height: 320,
    );

    expect(tester.takeException(), isNull);
    expect(find.text('KM/H'), findsOneWidget);
    expect(find.text('LAP 1/3'), findsOneWidget);
  });

  testWidgets('anchors to the corners, away from the middle', (tester) async {
    await _pump(
      tester,
      RaceHud(race: _race(), track: track, showShortcutHint: false),
    );

    final size = tester.getSize(find.byType(RaceHud));
    final pill = tester.getRect(find.text('LAP 1/3'));
    final ranking = tester.getRect(find.text('RANKING'));

    // The lap counter sits around the horizontal centre, at the top.
    expect((pill.center.dx - size.width / 2).abs(), lessThan(120));
    expect(pill.top, lessThan(size.height * 0.25));

    // The standings hug the right edge.
    expect(ranking.right, greaterThan(size.width * 0.75));
  });

  testWidgets('a corner sign appears only when a corner is close',
      (tester) async {
    final race = _race();
    final player = race.playerEntry!;
    final n = track.centreline.length;

    // Find a sample with a corner between 20 m and 60 m ahead.
    var beforeCorner = -1.0;
    for (var i = 0; i < n && beforeCorner < 0; i++) {
      final s = i * track.length / n;
      final corner = track.nextCorner(s, lookaheadMetres: 60);
      if (corner != null && corner.distanceMetres > 20) {
        beforeCorner = s;
      }
    }
    expect(beforeCorner, greaterThanOrEqualTo(0));

    player.progress = (beforeCorner - track.startS) % track.length;
    await _pump(
      tester,
      RaceHud(race: race, track: track, showShortcutHint: false),
    );

    final labels = ['FECHADA', 'MÉDIA', 'ABERTA'];
    expect(
      labels.any((label) => find.text(label).evaluate().isNotEmpty),
      isTrue,
      reason: 'a corner within 60 m must be announced',
    );

    // A straight stretch far from any corner shows nothing.
    var onStraight = -1.0;
    for (var i = 0; i < n && onStraight < 0; i++) {
      final s = i * track.length / n;
      // Same 150 m lookahead the HUD uses.
      if (track.nextCorner(s) == null) {
        onStraight = s;
      }
    }
    expect(onStraight, greaterThanOrEqualTo(0));

    player.progress = (onStraight - track.startS) % track.length;
    await _pump(
      tester,
      RaceHud(race: race, track: track, showShortcutHint: false),
    );
    expect(
      labels.any((label) => find.text(label).evaluate().isNotEmpty),
      isFalse,
    );
  });
}
