import 'package:flutter_test/flutter_test.dart';
import 'package:sprite_stack_race/race/race_entry.dart';
import 'package:sprite_stack_race/race/race_state.dart';

void main() {
  group('RaceEntry', () {
    test('race distance counts laps plus progress', () {
      final entry = RaceEntry(name: 'A', isPlayer: false, lapLength: 1000)
        ..laps = 2
        ..progress = 250;

      expect(entry.raceDistance, 2250);
    });

    test('a car a lap ahead sorts ahead of one near the line', () {
      final lapped = RaceEntry(name: 'Ahead', isPlayer: false, lapLength: 1000)
        ..laps = 1
        ..progress = 10;
      final nearLine =
          RaceEntry(name: 'Behind', isPlayer: false, lapLength: 1000)
            ..progress = 990;

      expect(lapped.raceDistance, greaterThan(nearLine.raceDistance));
    });
  });

  group('RaceState standings', () {
    late RaceState state;
    late RaceEntry player;
    late RaceEntry quick;
    late RaceEntry slow;

    setUp(() {
      state = RaceState();
      player = RaceEntry(name: 'Player', isPlayer: true, lapLength: 1000);
      quick = RaceEntry(name: 'Quick', isPlayer: false, lapLength: 1000);
      slow = RaceEntry(name: 'Slow', isPlayer: false, lapLength: 1000);
      state
        ..addEntry(player)
        ..addEntry(quick)
        ..addEntry(slow);
    });

    test('orders by distance covered', () {
      player.progress = 500;
      quick
        ..laps = 1
        ..progress = 100;
      slow.progress = 800;

      expect(
        state.standings.map((entry) => entry.name),
        ['Quick', 'Slow', 'Player'],
      );
      expect(state.positionOf(quick), 1);
      expect(state.positionOf(player), 3);
    });

    test('finds the player entry', () {
      expect(state.playerEntry, same(player));
    });

    test('keeps the grid order in entries', () {
      expect(
        state.entries.map((entry) => entry.name),
        ['Player', 'Quick', 'Slow'],
      );
    });
  });
}
