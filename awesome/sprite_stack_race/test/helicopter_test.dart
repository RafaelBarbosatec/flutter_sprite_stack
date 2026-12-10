import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/helicopter.dart';
import 'package:sprite_stack_race/race/track.dart';

void main() {
  test('the helicopter parks, patrols and lands back on the pad', () {
    final track = Track();
    final flight = HelicopterFlight(
      track: track,
      parkedSeconds: 2,
      takeoffSeconds: 1,
      patrolDistance: 400,
      speed: 400,
    );

    expect(flight.phase, HelicopterPhase.parked);
    expect(flight.altitude, 0);
    expect(flight.position.distanceTo(track.helipad), lessThan(0.01));

    var maxAltitude = 0.0;
    var sawPatrol = false;
    var sawApproach = false;
    var wasAirborne = false;
    final frames = <int>{};

    // Run until the first flight has landed again (the cycle length follows
    // the patrol distance, so the loop is bounded by the state, not a guess).
    for (var i = 0; i < 60 * 40; i++) {
      flight.update(1 / 60);
      maxAltitude = math.max(maxAltitude, flight.altitude);
      frames.add(flight.frame);
      if (flight.phase == HelicopterPhase.patrol) sawPatrol = true;
      if (flight.phase == HelicopterPhase.approach) sawApproach = true;
      if (flight.altitude > 1) wasAirborne = true;
      if (sawPatrol && flight.phase == HelicopterPhase.parked) break;
    }

    expect(sawPatrol, isTrue, reason: 'the flight never patrolled the track');
    expect(sawApproach, isTrue, reason: 'the flight never came back to land');
    expect(wasAirborne, isTrue);
    expect(maxAltitude, greaterThan(80));
    // The rotor atlas reached several distinct frames, not a still image.
    expect(frames.length, greaterThan(3));

    // It ends parked, back on the pad and on the ground.
    expect(flight.phase, HelicopterPhase.parked);
    expect(flight.altitude, 0);
    expect(flight.position.distanceTo(track.helipad), lessThan(0.5));
  });

  test('the pad is clear of the track and of the map edge', () {
    final track = Track();

    expect(track.cellAt(track.helipad), TrackCell.scenery);
    expect(
      track.distanceToWall(track.helipad),
      greaterThan(Track.helipadRadius),
    );
    expect(
      track.areaIs(
        track.helipad,
        Track.helipadRadius,
        Track.helipadRadius,
        TrackCell.scenery,
      ),
      isTrue,
    );
    expect(track.helipadHeading.isFinite, isTrue);
  });
}
