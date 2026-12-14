import 'package:flutter/foundation.dart';

import 'race_entry.dart';
import 'hud/telemetry.dart';

/// Shared state between the game world and the Flutter HUD.
class RaceState extends ChangeNotifier {
  RaceState({double maxSpeed = 480, this.totalLaps = 3})
      : assert(totalLaps > 0, 'A race needs at least one lap.'),
        telemetry = DriveTelemetry(maxSpeed: maxSpeed);

  /// Laps the race is run over, picked on the home screen.
  final int totalLaps;

  /// Acceleration trace and gearbox, painted by the HUD.
  final DriveTelemetry telemetry;

  /// Every car on the grid, player and bots. Cars register themselves when
  /// they are built; the order here is the grid order, not the standings.
  final List<RaceEntry> entries = <RaceEntry>[];

  double speedKmh = 0;
  int lap = 0;
  double currentLap = 0;
  double? lastLap;
  double? bestLap;
  bool started = false;

  /// Set once the race is over: the player has finished, or every opponent has.
  bool finished = false;

  /// Seconds since the start lights went out. Frozen when [finished].
  double elapsed = 0;

  double _sinceNotify = 0;

  /// The car the camera follows, or `null` before it is built.
  RaceEntry? get playerEntry {
    for (final entry in entries) {
      if (entry.isPlayer) return entry;
    }
    return null;
  }

  /// Cars sorted the way a timing board reads: finishers by time, then the
  /// rest by distance covered.
  List<RaceEntry> get standings {
    final sorted = List<RaceEntry>.of(entries)..sort(_compare);
    return sorted;
  }

  int _compare(RaceEntry a, RaceEntry b) {
    final aTime = a.finishTime;
    final bTime = b.finishTime;
    if (aTime != null && bTime != null) return aTime.compareTo(bTime);
    if (aTime != null) return -1;
    if (bTime != null) return 1;
    return b.raceDistance.compareTo(a.raceDistance);
  }

  /// `1`-based position of [entry] on the timing board.
  int positionOf(RaceEntry entry) => standings.indexOf(entry) + 1;

  /// Whether the player has completed every lap.
  bool get playerFinished => playerEntry?.finished ?? false;

  /// Whether every opponent has completed every lap.
  bool get opponentsFinished {
    final bots = entries.where((entry) => !entry.isPlayer).toList();
    return bots.isNotEmpty && bots.every((entry) => entry.finished);
  }

  /// The race ends when the player finishes — no reason to make him wait for
  /// the bots — or when every bot is done and only the player is still out.
  bool get shouldFinish => playerFinished || opponentsFinished;

  /// Registers a car on the timing board.
  ///
  /// No `notifyListeners` here: cars are built while the game is being mounted
  /// and the HUD does not exist yet.
  void addEntry(RaceEntry entry) {
    entries.add(entry);
  }

  /// [dt] in seconds; [signedSpeedPx] is the car's velocity along its heading,
  /// negative in reverse. It feeds the acceleration trace and the gearbox.
  void tick(double dt, double speedKmh, {double signedSpeedPx = 0}) {
    this.speedKmh = speedKmh;
    telemetry.update(dt, signedSpeedPx);
    if (started && !finished) {
      elapsed += dt;
      currentLap += dt;
    }
    _sinceNotify += dt;
    if (_sinceNotify >= 0.1) {
      _sinceNotify = 0;
      notifyListeners();
    }
  }

  void startRace() {
    started = true;
    finished = false;
    elapsed = 0;
    lap = 1;
    currentLap = 0;
    notifyListeners();
  }

  void completeLap() {
    lastLap = currentLap;
    if (bestLap == null || currentLap < bestLap!) bestLap = currentLap;
    currentLap = 0;
    lap++;
    notifyListeners();
  }

  /// Called by every car after it crosses the line: ends the race as soon as
  /// the end condition is met.
  void checkFinish() {
    if (finished || !started || !shouldFinish) return;
    finished = true;
    notifyListeners();
  }
}
