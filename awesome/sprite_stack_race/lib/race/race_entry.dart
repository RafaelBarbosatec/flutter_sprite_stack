import 'package:flutter/painting.dart' show Color;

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

  /// Completed laps.
  int laps = 0;

  /// Arc length from the start/finish line, in world pixels.
  double progress = 0;

  /// Total distance covered since the start, in world pixels.
  double get raceDistance => laps * lapLength + progress;

  /// Position on the timing board, `1`-based.
  int positionIn(List<RaceEntry> standings) => standings.indexOf(this) + 1;

  @override
  String toString() =>
      'RaceEntry($name, laps: $laps, progress: ${progress.toStringAsFixed(0)})';
}
