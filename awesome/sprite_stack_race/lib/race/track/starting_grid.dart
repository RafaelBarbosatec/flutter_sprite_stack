import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';

import 'track.dart';

/// Where the cars line up behind the start/finish line.
///
/// Every slot is expressed along the track's own centreline — arc length `s`
/// for the row, the tangent at `s` for the heading. Nothing here knows which
/// way the circuit runs: flip the route and the grid turns with it, cars
/// facing down the straight in the new direction of travel.
class StartingGrid {
  const StartingGrid({
    this.first = -42,
    this.gap = 30,
    this.side = 22,
  });

  /// Distance from the line to pole, in pixels (negative = behind it).
  ///
  /// 4 px = 1 m, so 30 px rows are ~7.5 m apart — close enough to see the
  /// car in front, like a real start.
  final double first;

  /// Gap between rows, in pixels.
  final double gap;

  /// Lateral offset from the centreline, in pixels.
  final double side;

  /// Arc length of grid slot [slot]; `0` is pole, closest to the line.
  double sOf(Track track, int slot) => track.startS + first - slot * gap;

  /// World position of grid slot [slot]. Slots alternate sides of the
  /// centreline so no car spawns on top of another.
  Vector2 slot(Track track, int slot) {
    final s = sOf(track, slot);
    final point = track.pointAt(s);
    final tangent = track.tangentAtS(s);
    final sign = slot.isEven ? -1.0 : 1.0;
    return point + Vector2(-tangent.y, tangent.x) * (side * sign);
  }

  /// Heading (radians) of grid slot [slot], along the direction of travel.
  double heading(Track track, int slot) {
    final tangent = track.tangentAtS(sOf(track, slot));
    return math.atan2(tangent.y, tangent.x);
  }
}
