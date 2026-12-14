import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/world/scenery.dart';
import 'package:sprite_stack_race/race/track/track.dart';

void main() {
  final track = Track();
  final stands = Scenery.planGrandstands(track);

  test('a row of grandstands fills the start/finish straight', () {
    expect(stands.length, greaterThanOrEqualTo(2));
    for (final stand in stands) {
      expect(stand.center.x.isFinite, isTrue);
      expect(stand.center.y.isFinite, isTrue);
      expect(stand.yaw.isFinite, isTrue);
    }
  });

  test('every bay stands on scenery with its front row off the wall', () {
    for (final stand in stands) {
      expect(track.cellAt(stand.center), TrackCell.scenery);

      // Walk from the ground-slice centre to the front row (half the 20 m
      // depth) and check the 6 m walkway is really there.
      final near = track.nearest(stand.center);
      final dx = near.x - stand.center.x;
      final dy = near.y - stand.center.y;
      final length = math.sqrt(dx * dx + dy * dy);
      final frontRow = Vector2(
        stand.center.x + dx / length * (20 * Track.pxPerMetre / 2),
        stand.center.y + dy / length * (20 * Track.pxPerMetre / 2),
      );

      expect(track.cellAt(frontRow), TrackCell.scenery);
      expect(track.distanceToWall(frontRow), greaterThan(20));
    }
  });

  test('the seating faces the circuit', () {
    for (final stand in stands) {
      final near = track.nearest(stand.center);
      final dx = near.x - stand.center.x;
      final dy = near.y - stand.center.y;
      final length = math.sqrt(dx * dx + dy * dy);

      // Model front at yaw 0 is +y, exactly like the car's nose.
      final frontX = -math.sin(stand.yaw);
      final frontY = math.cos(stand.yaw);
      expect(
        (frontX * dx + frontY * dy) / length,
        greaterThan(0.95),
        reason: 'the stand should look at the track, not away from it',
      );
    }
  });

  test('the row stays on one side and tiles the straight in 24 m bays', () {
    final sides = <double>{};
    for (var i = 0; i < stands.length; i++) {
      final stand = stands[i];
      final near = track.nearest(stand.center);
      final tangent = track.tangentAtS(near.s);
      sides.add(
        (tangent.x * (stand.center.y - near.y) -
                tangent.y * (stand.center.x - near.x))
            .sign,
      );

      if (i == 0) continue;
      final step = stand.center.distanceTo(stands[i - 1].center);
      final modules = step / (24 * Track.pxPerMetre);
      expect(
        (modules - modules.round()).abs(),
        lessThan(0.2),
        reason: 'bays are $step px apart, not a multiple of 96 px',
      );
    }

    expect(sides.length, 1, reason: 'the row swapped sides mid-straight');
  });
}
