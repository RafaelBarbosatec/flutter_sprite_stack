import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/fx/smoke.dart';

void main() {
  test('the smoke pool stays bounded and recycles dead puffs', () {
    final trail = SmokeTrail(capacity: 3);
    final rnd = math.Random(1);

    for (var i = 0; i < 5; i++) {
      trail.puff(x: 0, y: 0, vx: 0, vy: 0, random: rnd);
      expect(trail.puffCount, lessThanOrEqualTo(3));
    }
    expect(trail.puffCount, 3);

    // A puff lives at most a second: after 1.4 s none of them is alive and no
    // slot was kept around.
    for (var i = 0; i < 84; i++) {
      trail.update(1 / 60);
    }
    expect(trail.puffCount, 0);

    // The pool keeps working after draining.
    trail.puff(x: 0, y: 0, vx: 0, vy: 0, random: rnd);
    expect(trail.puffCount, 1);
  });
}
