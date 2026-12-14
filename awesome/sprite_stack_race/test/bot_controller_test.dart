import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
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

double _headingAt(Track track, double s) {
  final tangent = track.tangentAtS(s);
  return math.atan2(tangent.y, tangent.x);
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
}
