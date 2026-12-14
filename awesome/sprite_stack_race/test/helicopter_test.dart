import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/world/helicopter.dart';
import 'package:sprite_stack_race/race/track/track.dart';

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

  test('the nose points along the direction of travel', () {
    final track = Track();
    final flight = HelicopterFlight(
      track: track,
      parkedSeconds: 0,
      takeoffSeconds: 0.2,
    );

    for (var i = 0; i < 120 && flight.phase != HelicopterPhase.patrol; i++) {
      flight.update(1 / 60);
    }
    expect(flight.phase, HelicopterPhase.patrol);

    // Same convention as the car: the atlas faces down at yaw 0, so the sprite
    // gets the heading minus a quarter turn. The mapping that drew the aircraft
    // tail-first is exactly half a turn from this one.
    expect(flight.spriteYaw, closeTo(flight.heading - math.pi / 2, 1e-9));
    final tailFirst = flight.heading + math.pi / 2;
    final delta = (flight.spriteYaw - tailFirst).abs() % (2 * math.pi);
    expect(
      math.min(delta, 2 * math.pi - delta),
      closeTo(math.pi, 1e-9),
      reason: 'the nose must be half a turn away from the old mirrored yaw',
    );
  });

  test('the rotor spins faster in the air than on the pad', () {
    final flight = HelicopterFlight(
      track: Track(),
      parkedSeconds: 1,
      takeoffSeconds: 0.2,
    );

    flight.update(1 / 60);
    final parkedRate = flight.rotorRate;
    expect(flight.phase, HelicopterPhase.parked);

    // 3 s is enough for the 1 s wait plus the 0.2 s climb.
    for (var i = 0; i < 180 && flight.phase != HelicopterPhase.patrol; i++) {
      flight.update(1 / 60);
    }
    expect(flight.phase, HelicopterPhase.patrol);

    // The blades visibly speed up once the aircraft leaves the pad.
    expect(flight.rotorRate, greaterThan(parkedRate * 5));
    expect(flight.rotorRate, greaterThanOrEqualTo(4));
  });

  test('a long frame never strobes the rotor backwards', () {
    final flight = HelicopterFlight(
      track: Track(),
      parkedSeconds: 0,
      takeoffSeconds: 0.2,
    );
    for (var i = 0; i < 180 && flight.phase != HelicopterPhase.patrol; i++) {
      flight.update(1 / 60);
    }
    expect(flight.phase, HelicopterPhase.patrol);

    final before = flight.rotorTurns;
    flight.update(0.2); // a 5 fps hitch
    final advance = flight.rotorTurns - before;

    // The visual cycle is a quarter turn; less than half of it always reads as
    // forward motion, however slow the device is.
    expect(advance, greaterThan(0));
    expect(advance, lessThan(0.125));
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
