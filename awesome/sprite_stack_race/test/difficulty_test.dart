import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/bot_controller.dart';
import 'package:sprite_stack_race/race/car_spec.dart';
import 'package:sprite_stack_race/race/difficulty.dart';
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

  double targetAt(
    Track track, {
    required double s,
    required double speed,
    double skill = 0.85,
    double pace = 1,
  }) {
    final controller = BotController(
      track: track,
      spec: CarSpec.f1,
      skill: skill,
      pace: pace,
    );
    controller.update(
      position: track.pointAt(s),
      heading: _headingAt(track, s),
      speed: speed,
      dt: 1 / 60,
    );
    return controller.targetSpeed;
  }

  group('presets', () {
    test('normal is the tuning the game shipped with', () {
      // If these change, the race the user tuned by hand changes with them.
      expect(BotDifficulty.normal.quickSkill, 0.85);
      expect(BotDifficulty.normal.slowSkill, 0.68);
      expect(BotDifficulty.normal.pace, 1);
      expect(BotDifficulty.normal.rubberBand, 1);
      expect(kBotDifficulty, BotDifficulty.normal);
    });

    test('levels are ordered from relaxed to hard', () {
      expect(
        BotDifficulty.relaxed.quickSkill,
        lessThan(BotDifficulty.normal.quickSkill),
      );
      expect(
        BotDifficulty.normal.quickSkill,
        lessThan(BotDifficulty.hard.quickSkill),
      );
      expect(
        BotDifficulty.relaxed.slowSkill,
        lessThan(BotDifficulty.normal.slowSkill),
      );
      expect(
        BotDifficulty.normal.slowSkill,
        lessThan(BotDifficulty.hard.slowSkill),
      );
    });

    test('every preset brakes earlier than the car it drives', () {
      for (final difficulty in BotDifficulty.values) {
        expect(difficulty.pace, greaterThan(0));
        expect(difficulty.pace, lessThanOrEqualTo(1));
        expect(difficulty.quickSkill, inInclusiveRange(0, 1));
        expect(difficulty.slowSkill, inInclusiveRange(0, 1));
        expect(difficulty.rubberBand, greaterThanOrEqualTo(0));
      }
    });
  });

  group('pace', () {
    test('scales the target speed on a straight', () {
      final full = targetAt(track, s: straight.s, speed: 120);
      final slow = targetAt(track, s: straight.s, speed: 120, pace: 0.8);

      expect(slow, closeTo(full * 0.8, 0.5));
    });

    test('scales the target speed in a corner too', () {
      final full = targetAt(track, s: corner.s, speed: 200);
      final slow = targetAt(track, s: corner.s, speed: 200, pace: 0.8);

      expect(slow, closeTo(full * 0.8, 0.5));
    });

    test('the easy preset is slower than the default one', () {
      final normal = targetAt(
        track,
        s: corner.s,
        speed: 200,
        skill: BotDifficulty.normal.quickSkill,
        pace: BotDifficulty.normal.pace,
      );
      final relaxed = targetAt(
        track,
        s: corner.s,
        speed: 200,
        skill: BotDifficulty.relaxed.quickSkill,
        pace: BotDifficulty.relaxed.pace,
      );

      expect(relaxed, lessThan(normal));
    });

    test('a bot cannot be given more than the car own pace', () {
      expect(
        () => BotController(
          track: track,
          spec: CarSpec.f1,
          pace: 1.2,
        ),
        throwsAssertionError,
      );
    });
  });
}
