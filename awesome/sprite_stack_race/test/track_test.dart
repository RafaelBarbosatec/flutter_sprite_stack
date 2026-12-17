import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/track/interlagos.dart';
import 'package:sprite_stack_race/race/track/silverstone.dart';
import 'package:sprite_stack_race/race/track/spa.dart';
import 'package:sprite_stack_race/race/track/track.dart';

/// Counts pairs of segments of [ring] that properly cross each other.
///
/// Segments that share a vertex (and their neighbours) are skipped: the point
/// is a ring that folds over itself, not the corners of a closed polyline.
int _selfIntersections(List<Vector2> ring) {
  const cell = 200.0;
  final n = ring.length;
  final grid = <int, List<int>>{};

  int key(int r, int c) => r * 100003 + c;

  for (var i = 0; i < n; i++) {
    final a = ring[i];
    final b = ring[(i + 1) % n];
    final c0 = (math.min(a.x, b.x) / cell).floor();
    final c1 = (math.max(a.x, b.x) / cell).floor();
    final r0 = (math.min(a.y, b.y) / cell).floor();
    final r1 = (math.max(a.y, b.y) / cell).floor();
    for (var r = r0; r <= r1; r++) {
      for (var c = c0; c <= c1; c++) {
        (grid[key(r, c)] ??= []).add(i);
      }
    }
  }

  bool cross(Vector2 a, Vector2 b, Vector2 c, Vector2 d) {
    const eps = 1e-6;
    // Parameters of a + t·(b−a) = c + u·(d−c): both must be strictly inside.
    final rx = b.x - a.x, ry = b.y - a.y;
    final sx = d.x - c.x, sy = d.y - c.y;
    final den = rx * sy - ry * sx;
    if (den.abs() < 1e-9) return false;
    final qx = c.x - a.x, qy = c.y - a.y;
    final t = (qx * sy - qy * sx) / den;
    final u = (qx * ry - qy * rx) / den;
    return t > eps && t < 1 - eps && u > eps && u < 1 - eps;
  }

  var hits = 0;
  final seen = <int>{};
  for (final segments in grid.values) {
    for (var x = 0; x < segments.length; x++) {
      for (var y = x + 1; y < segments.length; y++) {
        final i = segments[x];
        final j = segments[y];
        if ((i - j).abs() <= 2 || (i - j).abs() >= n - 2) continue;
        final pair = i < j ? i * n + j : j * n + i;
        if (!seen.add(pair)) continue;
        if (cross(ring[i], ring[(i + 1) % n], ring[j], ring[(j + 1) % n])) {
          hits++;
        }
      }
    }
  }
  return hits;
}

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

  test('barrier rings are finite and keep nearly every sample', () {
    final track = Track();

    for (final side in <int>[1, -1]) {
      final ring = track.barrierPoints(side);
      // A few vertices are dropped where the ring used to fold over itself.
      expect(ring.length, lessThanOrEqualTo(track.centreline.length));
      expect(ring.length, greaterThan(track.centreline.length * 0.9));
      for (final point in ring) {
        expect(point.x.isFinite, isTrue);
        expect(point.y.isFinite, isTrue);
      }
    }
  });

  test('barrier rings do not cross themselves on any circuit', () {
    for (final layout in const [interlagos, spa, silverstone]) {
      final track = Track(layout: layout);
      for (final side in <int>[1, -1]) {
        final ring = track.barrierPoints(side);
        expect(
          _selfIntersections(ring),
          0,
          reason: '${layout.id} side $side folds over itself',
        );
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
