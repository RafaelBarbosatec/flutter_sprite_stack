import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprite_stack_race/race/car/bot_controller.dart';
import 'package:sprite_stack_race/garage/car_spec.dart';
import 'package:sprite_stack_race/race/difficulty.dart';
import 'package:sprite_stack_race/race/track/silverstone.dart';
import 'package:sprite_stack_race/race/track/spa.dart';
import 'package:sprite_stack_race/race/track/track.dart';

/// Arc length of the straightest or tightest sample of the lap.
({double s, double radius}) _extreme(Track track, {required bool tightest}) {
  final count = track.centreline.length;
  var bestIndex = 0;
  var best = tightest ? double.infinity : 0.0;
  for (var i = 0; i < count; i++) {
    final radius = track.radiusAt(i);
    if (tightest ? radius < best : radius > best) {
      best = radius;
      bestIndex = i;
    }
  }
  return (s: bestIndex * track.length / count, radius: best);
}

double _headingAt(Track track, double s) {
  final tangent = track.tangentAtS(s);
  return math.atan2(tangent.y, tangent.x);
}

/// Drives [controller] around one lap with a copy of F1Car's longitudinal and
/// steering integration, and reports the worst excursion from the centreline.
///
/// Driving the controller around the real lap is the only way to prove the
/// corner entry works: a speed number can look sane and still put the car in
/// the grass 200 px later.
({double worst, double travelled}) _driveLap(
  Track track,
  BotController controller, {
  int seconds = 90,
}) {
  const dt = 1 / 60;
  const spec = CarSpec.f1;

  var position = track.pointAt(track.startS);
  var heading = track.startHeading;
  var speed = 0.0;
  var worst = 0.0;
  var travelled = 0.0;

  for (var frame = 0; frame < 60 * seconds; frame++) {
    controller.update(
      position: position,
      heading: heading,
      speed: speed,
      dt: dt,
    );

    if (controller.throttle > 0) {
      speed += spec.accelAt(speed) * controller.throttle * dt;
    } else if (controller.throttle < 0) {
      speed += (speed > 5 ? spec.brakeRate : spec.accelRate * 0.6) *
          controller.throttle *
          dt;
    } else {
      speed -= speed * 0.45 * dt;
    }

    final grip = (speed / 140).clamp(0.0, 1.0).toDouble();
    final lock = 1 - CarSpec.speedLockLoss * (speed.abs() / spec.maxSpeed);
    heading += controller.steer * spec.turnRate * lock * grip * dt;
    final step = Vector2(math.cos(heading), math.sin(heading)) * speed * dt;
    position += step;
    travelled += step.length;

    worst = math.max(worst, track.nearest(position).distance);

    if (travelled > track.length * 1.15) break;
  }

  return (worst: worst, travelled: travelled);
}

void main() {
  final track = Track();
  final straight = _extreme(track, tightest: false);
  final corner = _extreme(track, tightest: true);

  BotController bot({
    double skill = 0.85,
    double lane = 0,
    double pace = 1,
  }) =>
      BotController(
        track: track,
        spec: CarSpec.f1,
        skill: skill,
        lane: lane,
        pace: pace,
      );

  /// Holds the pose fixed while the steering rate limit settles.
  void settle(
    BotController controller, {
    required double s,
    double? heading,
    double speed = 200,
    int frames = 30,
    double lateralOffset = 0,
  }) {
    final tangent = track.tangentAtS(s);
    final right = Vector2(-tangent.y, tangent.x);
    final position = track.pointAt(s) + right * lateralOffset;
    for (var i = 0; i < frames; i++) {
      controller.update(
        position: position,
        heading: heading ?? _headingAt(track, s),
        speed: speed,
        dt: 1 / 60,
      );
    }
  }

  group('Stanley steering', () {
    test('drives straight down a straight', () {
      final controller = bot();

      settle(controller, s: straight.s);

      expect(controller.steer.abs(), lessThan(0.1));
    });

    test('turns hard when the car points the wrong way', () {
      final controller = bot();

      settle(
        controller,
        s: straight.s,
        heading: _headingAt(track, straight.s) + math.pi,
      );

      expect(controller.steer.abs(), greaterThan(0.8));
    });

    test('pulls back to the line when the car drifts right', () {
      final controller = bot();

      // 30 px to the right of the centreline, still pointing down the track.
      settle(controller, s: straight.s, lateralOffset: 30);

      expect(controller.steer, lessThan(-0.1));
    });

    test('the lane offset aims at that line, on the correct side', () {
      final controller = bot(lane: 18);

      settle(controller, s: straight.s);

      // A lane on the right of the centreline steers right.
      expect(controller.steer, greaterThan(0.05));
      expect(controller.steer, lessThan(0.6));
    });

    test('does not snap the wheel from lock to lock in one frame', () {
      final controller = bot();

      controller.update(
        position: track.pointAt(straight.s),
        heading: _headingAt(track, straight.s) + math.pi,
        speed: 120,
        dt: 1 / 60,
      );

      expect(controller.steer.abs(), lessThanOrEqualTo(0.14));
    });

    test('holds lock through a corner with nothing to correct', () {
      final controller = bot();
      final index =
          ((corner.s / track.length) * track.centreline.length).floor() %
              track.centreline.length;

      // Perfectly on the line, perfectly aligned: every Stanley term is zero.
      // Without the curvature feedforward the wheel would sit at centre here
      // and the car would drive straight off the outside of the corner.
      settle(controller, s: corner.s, speed: 200);

      expect(controller.steer.abs(), greaterThan(0.3));
      expect(controller.steer.sign, track.turnAt(index));
    });
  });

  group('speed', () {
    test('brakes for a corner and stays off the cap on a straight', () {
      final controller = bot();
      // 120 px before the tightest sample: inside the 40..260 px window the
      // bot uses to look for the next corner.
      final entryS = corner.s - 120;

      controller.update(
        position: track.pointAt(entryS),
        heading: _headingAt(track, entryS),
        speed: 200,
        dt: 1 / 60,
      );
      final cornerSpeed = controller.targetSpeed;

      controller.update(
        position: track.pointAt(straight.s),
        heading: _headingAt(track, straight.s),
        speed: 200,
        dt: 1 / 60,
      );

      expect(corner.radius, lessThan(straight.radius));
      expect(cornerSpeed, lessThan(controller.targetSpeed));
      expect(controller.targetSpeed, lessThanOrEqualTo(480));
    });

    test('full throttle when slow, brake when way over the target', () {
      final controller = bot();
      final position = track.pointAt(straight.s);

      controller.update(
        position: position,
        heading: _headingAt(track, straight.s),
        speed: 0,
        dt: 1 / 60,
      );
      expect(controller.throttle, 1);

      final target = controller.targetSpeed;
      controller.update(
        position: position,
        heading: _headingAt(track, straight.s),
        speed: target + 120,
        dt: 1 / 60,
      );
      expect(controller.throttle, -1);
    });

    test('a better driver aims higher', () {
      final slow = bot(skill: 0.4);
      final fast = bot(skill: 1);
      final entryS = corner.s - 120;
      final position = track.pointAt(entryS);

      for (final controller in [slow, fast]) {
        controller.update(
          position: position,
          heading: _headingAt(track, entryS),
          speed: 100,
          dt: 1 / 60,
        );
      }

      expect(fast.targetSpeed, greaterThan(slow.targetSpeed));
    });

    test('the rubber-band boost scales the target and never the physics', () {
      final controller = bot();
      final position = track.pointAt(straight.s);

      controller.update(
        position: position,
        heading: _headingAt(track, straight.s),
        speed: 100,
        dt: 1 / 60,
      );
      final plain = controller.targetSpeed;

      controller.boost = 0.1;
      controller.update(
        position: position,
        heading: _headingAt(track, straight.s),
        speed: 100,
        dt: 1 / 60,
      );

      expect(controller.targetSpeed, closeTo(plain * 1.1, 0.01));
    });
  });

  group('corner speed matches the car', () {
    // The car steers at turnRate·lock·steer rad/s and loses `speedLockLoss` of
    // its lock at top speed. That is the ceiling the bot must respect.
    double geometricLimit(double radiusPx, {double lockUse = 0.907}) {
      const loss = CarSpec.speedLockLoss;
      final k = CarSpec.f1.turnRate * lockUse;
      return k * radiusPx / (1 + k * radiusPx * loss / CarSpec.f1.maxSpeed);
    }

    test('the target never asks for more than the steering can hold', () {
      final controller = bot();
      final radiusPx = corner.radius * Track.pxPerMetre;

      controller.update(
        position: track.pointAt(corner.s),
        heading: _headingAt(track, corner.s),
        speed: 480,
        dt: 1 / 60,
      );

      expect(
        controller.targetSpeed,
        lessThanOrEqualTo(geometricLimit(radiusPx) + 1),
      );
    });

    test('lifts before the corner instead of at it', () {
      final controller = bot();
      // 10 m before the tightest point, still doing top speed.
      final entryS = corner.s - 40;

      controller.update(
        position: track.pointAt(entryS),
        heading: _headingAt(track, entryS),
        speed: 480,
        dt: 1 / 60,
      );

      // The old model was so optimistic that this stayed pinned at the cap
      // and the car arrived wide; the car can only carry ~300 px/s here.
      expect(controller.targetSpeed, lessThan(400));
      expect(controller.throttle, lessThan(0));
    });

    test('rubber-banding never lifts the corner limit', () {
      final controller = bot();
      final position = track.pointAt(corner.s);

      void sample() => controller.update(
            position: position,
            heading: _headingAt(track, corner.s),
            speed: 300,
            dt: 1 / 60,
          );

      sample();
      final plain = controller.targetSpeed;

      controller.boost = 0.15;
      sample();

      // Boost buys straight-line speed, not cornering grip.
      expect(controller.targetSpeed, closeTo(plain, 0.01));
    });

    test('braking starts early enough to reach the corner speed', () {
      final controller = bot();
      const brake = 650 * 0.92;
      final entryS = corner.s - 220;
      final radiusPx = corner.radius * Track.pxPerMetre;
      final cornerSpeed = geometricLimit(radiusPx);

      controller.update(
        position: track.pointAt(entryS),
        heading: _headingAt(track, entryS),
        speed: 480,
        dt: 1 / 60,
      );

      // Speed the bot is willing to carry 55 m out, plus the speed that
      // distance can scrub — it must already be at or under that.
      final allowed = math.sqrt(cornerSpeed * cornerSpeed + 2 * brake * 220);
      expect(controller.targetSpeed, lessThanOrEqualTo(allowed + 1));
    });
  });

  group('closed loop', () {
    // Asphalt ends at 68 px from the centreline; allow the kerb (14 px more)
    // for a wheel on the outside of a corner, but never the grass.
    for (final entry in const [
      (skill: 0.85, lane: -14.0, label: 'the quick bot'),
      (skill: 0.68, lane: 14.0, label: 'the slow bot'),
    ]) {
      test('${entry.label} stays on the asphalt for a full lap', () {
        final lap = _driveLap(
          track,
          bot(skill: entry.skill, lane: entry.lane),
        );

        expect(lap.travelled, greaterThan(track.length));
        // The line itself sits `lane` off the centre, so measure against the
        // line the bot was asked to drive.
        expect(
          lap.worst,
          lessThan(Track.halfWidth + Track.kerbWidth + entry.lane.abs()),
        );
      });
    }

    for (final difficulty in BotDifficulty.values) {
      test('a ${difficulty.label} bot stays on the asphalt', () {
        // The hardest preset leans on the tyres more than normal, and the
        // easiest still has to drive the same circuit: both must hold the road.
        final lap = _driveLap(
          track,
          bot(skill: difficulty.quickSkill, pace: difficulty.pace),
        );

        expect(lap.travelled, greaterThan(track.length));
        expect(lap.worst, lessThan(Track.halfWidth + Track.kerbWidth));
      });
    }

    test('the bots hold the road on the 7 km Spa lap too', () {
      final spaTrack = Track(layout: spa);
      final lap = _driveLap(
        spaTrack,
        BotController(
          track: spaTrack,
          spec: CarSpec.f1,
          skill: 0.85,
          lane: -14,
        ),
        // Seven kilometres is more than Interlagos: give the simulation time
        // to close the lap.
        seconds: 200,
      );

      expect(lap.travelled, greaterThan(spaTrack.length));
      expect(lap.worst, lessThan(Track.halfWidth + Track.kerbWidth + 14));
    });

    test('the bots hold the road on the 5.9 km Silverstone lap too', () {
      final silverstoneTrack = Track(layout: silverstone);
      final lap = _driveLap(
        silverstoneTrack,
        BotController(
          track: silverstoneTrack,
          spec: CarSpec.f1,
          skill: 0.85,
          lane: -14,
        ),
        seconds: 200,
      );

      expect(lap.travelled, greaterThan(silverstoneTrack.length));
      expect(lap.worst, lessThan(Track.halfWidth + Track.kerbWidth + 14));
    });
  });

  group('traffic', () {
    /// Drives the car at a stopped car [gap] px ahead and reports how close it
    /// got and whether it got past, using the same integration as [_driveLap].
    ({double closest, bool passed}) approach(
      BotController controller, {
      required double fromLateral,
      required double gap,
      required double carLateral,
    }) {
      const dt = 1 / 60;
      const spec = CarSpec.f1;
      final s = straight.s;
      final tangent = track.tangentAtS(s);
      final right = Vector2(-tangent.y, tangent.x);

      final obstacle = track.pointAt(s + gap) + right * carLateral;
      var position = track.pointAt(s) + right * fromLateral;
      var heading = _headingAt(track, s);
      var speed = 260.0;
      var closest = double.infinity;
      var passed = false;

      for (var frame = 0; frame < 60 * 6; frame++) {
        controller.update(
          position: position,
          heading: heading,
          speed: speed,
          dt: dt,
          traffic: [obstacle],
        );

        if (controller.throttle > 0) {
          speed += spec.accelAt(speed) * controller.throttle * dt;
        } else if (controller.throttle < 0) {
          speed += (speed > 5 ? spec.brakeRate : spec.accelRate * 0.6) *
              controller.throttle *
              dt;
        } else {
          speed -= speed * 0.45 * dt;
        }
        final grip = (speed / 140).clamp(0.0, 1.0).toDouble();
        final lock = 1 - CarSpec.speedLockLoss * (speed.abs() / spec.maxSpeed);
        heading += controller.steer * spec.turnRate * lock * grip * dt;
        position += Vector2(math.cos(heading), math.sin(heading)) * speed * dt;

        closest = math.min(closest, (position - obstacle).length);
        if ((position - obstacle).dot(tangent) > 200) {
          passed = true;
          break;
        }
      }
      return (closest: closest, passed: passed);
    }

    test('goes around a stopped car instead of pushing it', () {
      final lap = approach(
        bot(lane: -14),
        fromLateral: -14,
        gap: 420,
        carLateral: 0,
      );

      expect(lap.passed, isTrue, reason: 'the bot must find its way past');
      // Two bodies are 36 px wide: anything less than that is contact.
      expect(lap.closest, greaterThan(36));
    });

    test('lifts when a car appears right in front', () {
      final controller = bot(lane: 0);
      final s = straight.s;
      final position = track.pointAt(s);

      controller.update(
        position: position,
        heading: _headingAt(track, s),
        speed: 300,
        dt: 1 / 60,
        traffic: [track.pointAt(s + 60)],
      );

      expect(controller.throttle, lessThan(0));
      expect(controller.targetSpeed, lessThan(160));
    });

    test('does not dodge a car that is already alongside', () {
      final s = straight.s;
      final tangent = track.tangentAtS(s);
      final right = Vector2(-tangent.y, tangent.x);
      final position = track.pointAt(s) + right * -14;
      final alongside = position + right * 44 + tangent * 20;

      final withTraffic = bot(lane: -14);
      withTraffic.update(
        position: position,
        heading: _headingAt(track, s),
        speed: 300,
        dt: 1 / 60,
        traffic: [alongside],
      );

      final alone = bot(lane: -14);
      alone.update(
        position: position,
        heading: _headingAt(track, s),
        speed: 300,
        dt: 1 / 60,
      );

      expect(withTraffic.targetSpeed, closeTo(alone.targetSpeed, 0.5));
      expect(withTraffic.steer, closeTo(alone.steer, 0.01));
    });
  });
}
