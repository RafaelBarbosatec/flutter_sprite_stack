import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/fx/smoke.dart';
import 'package:sprite_stack_race/race/track/track.dart';

void main() {
  test('the smoke component owns the map rect so Bonfire never culls it', () {
    final track = Track();
    final trail = SmokeTrail(track);
    // A zero-size component has a zero culling rect and is never rendered.
    expect(trail.size.x, track.mapSize.x);
    expect(trail.size.y, track.mapSize.y);
    // And it has to paint above the cars (30 + their y in the map) and above
    // the ground layer (MAP + 1): the map layer is 20s, so priority 1 made the
    // smoke invisible under the tarmac.
    expect(
      trail.priority,
      greaterThan(LayerPriority.getComponentPriority(track.mapSize.y.floor())),
    );
    expect(trail.priority, greaterThan(LayerPriority.MAP + 2));
  });

  test('the smoke pool stays bounded and recycles dead puffs', () {
    final trail = SmokeTrail(Track(), capacity: 3);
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
