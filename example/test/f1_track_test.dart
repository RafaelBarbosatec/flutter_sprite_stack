import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_sprite_stack_example/f1_game/track.dart';

void main() {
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
}
