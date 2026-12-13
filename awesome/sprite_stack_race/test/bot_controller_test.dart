import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:sprite_stack_race/race/bot_controller.dart';
import 'package:sprite_stack_race/race/track.dart';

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

({double x, double y, double heading}) _pose(Track track, double s) {
  final point = track.pointAt(s);
  final tangent = track.tangentAtS(s);
  return (
    x: point.x,
    y: point.y,
    heading: math.atan2(tangent.y, tangent.x),
  );
}

void main() {
  final track = Track();
  final straight = _extreme(track, tightest: false);
  final corner = _extreme(track, tightest: true);

  BotController bot({double skill = 0.85, double lane = 0}) => BotController(
        track: track,
        maxSpeed: 480,
        skill: skill,
        lane: lane,
      );

  group('steering', () {
    test('drives straight down a straight', () {
      final controller = bot();
      final pose = _pose(track, straight.s);

      controller.update(
        position: track.pointAt(straight.s),
        heading: pose.heading,
        speed: 200,
        dt: 1 / 60,
      );

      expect(controller.steer.abs(), lessThan(0.35));
    });

    test('turns hard when the car points the wrong way', () {
      final controller = bot();
      final pose = _pose(track, straight.s);

      controller.update(
        position: track.pointAt(straight.s),
        heading: pose.heading + math.pi,
        speed: 120,
        dt: 1 / 60,
      );

      expect(controller.steer.abs(), greaterThan(0.5));
    });

    test('a lane offset aims off the centreline', () {
      final centre = bot();
      final offset = bot(lane: 18);
      final pose = _pose(track, straight.s);

      for (final controller in [centre, offset]) {
        controller.update(
          position: track.pointAt(straight.s),
          heading: pose.heading,
          speed: 200,
          dt: 1 / 60,
        );
      }

      expect(offset.steer, isNot(centre.steer));
      // It wants its own line, so it steers off the centreline — hard at this
      // speed, because the aim point is only ~64 px ahead.
      expect(offset.steer.abs(), greaterThan(0.2));
      expect(offset.steer.abs(), lessThanOrEqualTo(1.0));
    });
  });

  group('speed', () {
    test('brakes for a corner and stays off the cap on a straight', () {
      final controller = bot();
      // 120 px before the tightest sample: inside the 40..260 px window the
      // bot uses to look for the next corner.
      final entryS = corner.s - 120;
      final pose = _pose(track, entryS);

      controller.update(
        position: track.pointAt(entryS),
        heading: pose.heading,
        speed: 200,
        dt: 1 / 60,
      );
      final cornerSpeed = controller.targetSpeed;

      final straightPose = _pose(track, straight.s);
      controller.update(
        position: track.pointAt(straight.s),
        heading: straightPose.heading,
        speed: 200,
        dt: 1 / 60,
      );

      expect(corner.radius, lessThan(straight.radius));
      expect(cornerSpeed, lessThan(controller.targetSpeed));
      expect(controller.targetSpeed, lessThanOrEqualTo(480));
    });

    test('full throttle when slow, brake when way over the target', () {
      final controller = bot();
      final pose = _pose(track, straight.s);
      final position = track.pointAt(straight.s);

      controller.update(
        position: position,
        heading: pose.heading,
        speed: 0,
        dt: 1 / 60,
      );
      expect(controller.throttle, 1);

      final target = controller.targetSpeed;
      controller.update(
        position: position,
        heading: pose.heading,
        speed: target + 120,
        dt: 1 / 60,
      );
      expect(controller.throttle, -1);
    });

    test('a better driver aims higher', () {
      final slow = bot(skill: 0.4);
      final fast = bot(skill: 1);
      final entryS = corner.s - 120;
      final pose = _pose(track, entryS);
      final position = track.pointAt(entryS);

      for (final controller in [slow, fast]) {
        controller.update(
          position: position,
          heading: pose.heading,
          speed: 100,
          dt: 1 / 60,
        );
      }

      expect(fast.targetSpeed, greaterThan(slow.targetSpeed));
    });

    test('the rubber-band boost scales the target and never the physics', () {
      final controller = bot();
      final pose = _pose(track, straight.s);
      final position = track.pointAt(straight.s);

      controller.update(
        position: position,
        heading: pose.heading,
        speed: 100,
        dt: 1 / 60,
      );
      final plain = controller.targetSpeed;

      controller.boost = 0.1;
      controller.update(
        position: position,
        heading: pose.heading,
        speed: 100,
        dt: 1 / 60,
      );

      expect(controller.targetSpeed, closeTo(plain * 1.1, 0.01));
    });
  });
}
