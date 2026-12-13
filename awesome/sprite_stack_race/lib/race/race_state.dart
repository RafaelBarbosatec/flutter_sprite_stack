import 'package:flutter/foundation.dart';

import 'race_entry.dart';
import 'telemetry.dart';

/// Shared state between the game world and the Flutter HUD.
class RaceState extends ChangeNotifier {
  RaceState({double maxSpeed = 480})
      : telemetry = DriveTelemetry(maxSpeed: maxSpeed);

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

  double _sinceNotify = 0;

  /// The car the camera follows, or `null` before it is built.
  RaceEntry? get playerEntry {
    for (final entry in entries) {
      if (entry.isPlayer) return entry;
    }
    return null;
  }

  /// Cars sorted by distance covered: the timing board.
  List<RaceEntry> get standings {
    final sorted = List<RaceEntry>.of(entries)
      ..sort((a, b) => b.raceDistance.compareTo(a.raceDistance));
    return sorted;
  }

  /// `1`-based position of [entry] on the timing board.
  int positionOf(RaceEntry entry) => standings.indexOf(entry) + 1;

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
    if (started) currentLap += dt;
    _sinceNotify += dt;
    if (_sinceNotify >= 0.1) {
      _sinceNotify = 0;
      notifyListeners();
    }
  }

  void startRace() {
    started = true;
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
}
