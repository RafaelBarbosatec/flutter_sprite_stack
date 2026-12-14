import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprite_stack_race/race/track/interlagos.dart';
import 'package:sprite_stack_race/race/track/starting_grid.dart';
import 'package:sprite_stack_race/race/track/track.dart';
import 'package:sprite_stack_race/race/track/track_layout.dart';

const StartingGrid _grid = StartingGrid();

double _angleBetween(double a, double b) {
  var d = (a - b).abs() % (2 * math.pi);
  if (d > math.pi) d = 2 * math.pi - d;
  return d;
}

/// Interlagos with the route in the opposite order, start line kept at the
/// same physical point.
TrackLayout _reversed(TrackLayout layout) => TrackLayout(
      id: '${layout.id}-reversed',
      name: layout.name,
      officialName: layout.officialName,
      country: layout.country,
      countryCode: layout.countryCode,
      startIndex: layout.route.length - 1 - layout.startIndex,
      route: layout.route.reversed.toList(),
      palette: layout.palette,
    );

void main() {
  test('every grid slot sits behind the line, facing down the straight', () {
    final track = Track();
    final ahead = Vector2(
      math.cos(track.startHeading),
      math.sin(track.startHeading),
    );

    for (var slot = 0; slot < 3; slot++) {
      expect(
        _grid.sOf(track, slot),
        lessThan(track.startS),
        reason: 'slot $slot is behind the start/finish line',
      );

      final heading = _grid.heading(track, slot);
      final facing = Vector2(math.cos(heading), math.sin(heading));
      expect(
        facing.dot(ahead),
        greaterThan(0.95),
        reason: 'slot $slot faces the direction of travel',
      );

      final toLine = track.startPosition - _grid.slot(track, slot);
      expect(
        facing.dot(toLine),
        greaterThan(0),
        reason: 'slot $slot looks at the line, not away from it',
      );
    }
  });

  test('slots are staggered either side of the centreline', () {
    final track = Track();
    final offsets = <double>[];

    for (var slot = 0; slot < 3; slot++) {
      final s = _grid.sOf(track, slot);
      final tangent = track.tangentAtS(s);
      final lateral = Vector2(-tangent.y, tangent.x);
      final offset = _grid.slot(track, slot) - track.pointAt(s);
      offsets.add(offset.dot(lateral));
    }

    expect(offsets[0], lessThan(0));
    expect(offsets[1], greaterThan(0));
    expect(offsets[2], lessThan(0));
  });

  test('reversing the route turns every car around', () {
    final forward = Track(layout: interlagos);
    final backward = Track(layout: _reversed(interlagos));

    // Same physical start line, opposite direction of travel.
    expect(
      backward.startPosition.distanceTo(forward.startPosition),
      lessThan(1),
    );

    for (var slot = 0; slot < 3; slot++) {
      final diff = _angleBetween(
        _grid.heading(forward, slot),
        _grid.heading(backward, slot),
      );
      expect(
        diff,
        closeTo(math.pi, 0.05),
        reason: 'slot $slot faces the other way once the route is reversed',
      );
    }
  });
}
