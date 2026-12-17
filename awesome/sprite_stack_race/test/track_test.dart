import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/track/track.dart';

void main() {
  test('kerbs are track, not run-off', () {
    expect(Track.isRacingSurface(TrackCell.asphalt), isTrue);
    expect(Track.isRacingSurface(TrackCell.kerb), isTrue);
    expect(Track.isRacingSurface(TrackCell.grass), isFalse);
    expect(Track.isRacingSurface(TrackCell.wall), isFalse);
  });

  // Regression guard: the barrier fields are `late final`, so a second
  // assignment inside the relaxation loop throws LateInitializationError while
  // `Track` is being constructed. In a release build that surfaces as a blank
  // grey screen, and `flutter analyze` / `build web` cannot see it.
  test('Track builds without throwing', () {
    final track = Track();

    expect(track.centreline.length, greaterThan(1000));
    expect(track.length, greaterThan(0));
    expect(track.mapSize.x, greaterThan(0));
    expect(track.mapSize.y, greaterThan(0));
  });

  test('barrier rings are finite and cover one sample per centreline point',
      () {
    final track = Track();

    for (final side in <int>[1, -1]) {
      final ring = track.barrierPoints(side);
      expect(ring.length, track.centreline.length);
      for (final point in ring) {
        expect(point.x.isFinite, isTrue);
        expect(point.y.isFinite, isTrue);
      }
    }
  });

  test('the car starts on the asphalt at the start/finish line', () {
    final track = Track();
    final start = track.startPosition;

    expect(track.nearest(start).distance, lessThan(1));
    expect(track.cellAt(start), TrackCell.asphalt);
    expect(track.startHeading.isFinite, isTrue);
  });

  // The run-off used to be a different width at every one of the ~2,900
  // samples, so no two stretches of barrier ever matched. It now snaps to a
  // small set of modules; smoothing still blends one module into the next.
  test('the run-off is built from a few reusable modules', () {
    final track = Track();
    final modules = Track.runOffModules;
    final used = <double>{};
    final ceiling = modules.last + 0.01;

    for (var i = 0; i < track.centreline.length; i++) {
      final module = track.runOffModuleAt(i);
      expect(modules, contains(module), reason: 'sample $i chose $module m');
      used.add(module);

      // The drawn wall can be pulled in by the fold cap and by clearance from
      // another part of the circuit. The 2 m floor is measured to the wall
      // centre, so the run-off itself bottoms out at 2 m minus half the wall.
      final floor = 2 - Track.wallWidth / 2 / Track.pxPerMetre;
      final drawn = track.runOffAt(i);
      expect(drawn, greaterThanOrEqualTo(floor - 0.01), reason: 'sample $i');
      expect(drawn, lessThanOrEqualTo(ceiling), reason: 'sample $i');
    }

    expect(
      used.length,
      greaterThanOrEqualTo(2),
      reason: 'the circuit should use more than one module',
    );
  });
}
