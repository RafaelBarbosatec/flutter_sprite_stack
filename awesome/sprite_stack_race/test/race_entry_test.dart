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

    test('finishers rank ahead of cars still running, by time', () {
      player.finishTime = 100;
      quick.finishTime = 90;
      slow
        ..laps = 2
        ..progress = 900;

      expect(
        state.standings.map((entry) => entry.name),
        ['Quick', 'Player', 'Slow'],
      );
    });
  });

  group('RaceState finish', () {
    late RaceState state;
    late RaceEntry player;
    late RaceEntry bot;

    setUp(() {
      state = RaceState(totalLaps: 3);
      player = RaceEntry(name: 'Player', isPlayer: true, lapLength: 1000);
      bot = RaceEntry(name: 'Bot', isPlayer: false, lapLength: 1000);
      state
        ..addEntry(player)
        ..addEntry(bot)
        ..startRace();
    });

    test('the player crossing the line ends the race', () {
      player.finishTime = 120;

      state.checkFinish();

      expect(state.finished, isTrue);
      expect(state.shouldFinish, isTrue);
    });

    test('every opponent finishing ends the race too', () {
      bot.finishTime = 130;

      state.checkFinish();

      expect(state.finished, isTrue);
      expect(state.playerFinished, isFalse);
      expect(state.opponentsFinished, isTrue);
    });

    test('nothing finishes while everyone is still out', () {
      player.laps = 1;
      bot.laps = 2;

      state.checkFinish();

      expect(state.finished, isFalse);
    });

    test('the clock stops at the chequered flag', () {
      state.tick(1.5, 0);
      expect(state.elapsed, 1.5);

      player.finishTime = 1.5;
      state.checkFinish();
      state.tick(2, 0);

      expect(state.elapsed, 1.5);
    });

    test('startRace resets the clock and the finish flag', () {
      player.finishTime = 10;
      state
        ..checkFinish()
        ..startRace();

      expect(state.finished, isFalse);
      expect(state.elapsed, 0);
    });
  });
}
