import 'package:flutter/painting.dart' show Color, Offset;

/// One car's place in the race.
///
/// The car owns its own progress: it writes [progress] (arc length around the
/// lap, in world pixels) and bumps [laps] when it crosses the line. Ordering is
/// `laps * lapLength + progress`, so two cars on different laps sort correctly
/// even when the one behind is physically ahead of the line.
class RaceEntry {
  RaceEntry({
    required this.name,
    required this.isPlayer,
    required this.lapLength,
    this.color = const Color(0xFFFFFFFF),
  });

  /// Shown on the timing board.
  final String name;

  /// Whether this is the car the camera follows.
  final bool isPlayer;

  /// Length of one lap, in world pixels.
  final double lapLength;

  /// Dot drawn next to the name on the timing board.
  Color color;

  /// Where the car is on the map right now, in world pixels.
  ///
  /// Written by the car every frame; read by the minimap. Keeping it here
  /// means the HUD can place the dot without reaching into the game world.
  Offset position = Offset.zero;

  /// Completed laps.
  int laps = 0;

  /// Arc length from the start/finish line, in world pixels.
  double progress = 0;

  /// Race clock (seconds since the start lights went out) at the last time
  /// this car crossed the line.
  double lastLapAt = 0;

  /// Duration of the last completed lap, in seconds.
  double? lastLap;

  /// Best completed lap, in seconds.
  double? bestLap;

  /// Race clock when the car completed the last lap of the race, or `null`
  /// while it is still running.
  double? finishTime;

  /// Whether this car has seen the chequered flag.
  bool get finished => finishTime != null;

  /// Total distance covered since the start, in world pixels.
  double get raceDistance => laps * lapLength + progress;

  /// Position on the timing board, `1`-based.
  int positionIn(List<RaceEntry> standings) => standings.indexOf(this) + 1;

  @override
  String toString() => 'RaceEntry($name, laps: $laps, '
      'progress: ${progress.toStringAsFixed(0)}, finished: $finished)';
}
