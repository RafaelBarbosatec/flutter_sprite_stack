import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/track/interlagos.dart';
import 'package:sprite_stack_race/race/track/track.dart';
import 'package:sprite_stack_race/race/track/track_layout.dart';
import 'package:sprite_stack_race/race/track/upcoming_corner.dart';

/// A plain rectangle: clean geometry, 300 m sides, four right turns.
const TrackLayout _square = TrackLayout(
  id: 'square',
  name: 'Square',
  officialName: 'Circuito de Teste',
  country: 'Teste',
  countryCode: 'TT',
  startIndex: 0,
  route: [
    (0, 0),
    (150, 0),
    (300, 0),
    (300, 150),
    (300, 300),
    (150, 300),
    (0, 300),
    (0, 150),
  ],
);

void main() {
  final track = Track(layout: interlagos);

  group('tightness', () {
    test('bands a radius into open, medium and tight', () {
      UpcomingCorner at(double radius) => UpcomingCorner(
            direction: 1,
            radiusMetres: radius,
            distanceMetres: 100,
          );

      expect(at(30).tightness, CornerTightness.tight);
      expect(at(60).tightness, CornerTightness.medium);
      expect(at(100).tightness, CornerTightness.open);
    });

    test('direction reads as right or left', () {
      expect(
        const UpcomingCorner(
          direction: 1,
          radiusMetres: 60,
          distanceMetres: 0,
        ).isRight,
        isTrue,
      );
      expect(
        const UpcomingCorner(
          direction: -1,
          radiusMetres: 60,
          distanceMetres: 0,
        ).isRight,
        isFalse,
      );
    });
  });

  group('nextCorner', () {
    test('names the tightest corner of the lap and how far it is', () {
      final n = track.centreline.length;

      // Sharpest sample on the lap.
      var sharpest = 0;
      for (var i = 0; i < n; i++) {
        if (track.radiusAt(i) < track.radiusAt(sharpest)) sharpest = i;
      }

      // Walk back to where that corner starts.
      var entry = sharpest;
      for (var k = 0; k < n; k++) {
        final i = (sharpest - k + n) % n;
        if (track.radiusAt(i) >= track.kerbRadius) {
          entry = (i + 1) % n;
          break;
        }
      }

      // 30 m before the entry.
      final s = (entry * track.length / n) - 30 * Track.pxPerMetre;
      final corner = track.nextCorner(s, lookaheadMetres: 100);

      expect(corner, isNotNull);
      expect(corner!.radiusMetres, closeTo(track.radiusAt(sharpest), 8));
      expect(corner.distanceMetres, inInclusiveRange(20, 40));
      expect(corner.direction, track.turnAt(sharpest));
    });

    test('says nothing on a straight', () {
      final square = Track(layout: _square);
      // Mid-way down a 300 m side: no corner within 60 m.
      final s = square.startS + 150 * Track.pxPerMetre;

      expect(square.nextCorner(s, lookaheadMetres: 30), isNull);
    });

    test('a right-hander on the square reads as a right-hander', () {
      final square = Track(layout: _square);
      // Half way down the first side: the corner at the end turns right.
      final s = square.startS + 150 * Track.pxPerMetre;
      final corner = square.nextCorner(s, lookaheadMetres: 200);

      expect(corner, isNotNull);
      expect(corner!.isRight, isTrue);
      expect(corner.distanceMetres, inInclusiveRange(60, 200));
      expect(corner.radiusMetres, lessThan(square.kerbRadius));
    });

    test('skips the corner the car is already driving through', () {
      final square = Track(layout: _square);

      // A sample inside the first corner: the sign must look past it, to the
      // next one, a full side away.
      final n = square.centreline.length;
      var inside = 0;
      for (var i = 0; i < n; i++) {
        if (square.radiusAt(i) < square.kerbRadius) {
          inside = i;
          break;
        }
      }
      final s = inside * square.length / n;

      final corner = square.nextCorner(s, lookaheadMetres: 400);
      expect(corner, isNotNull);
      expect(corner!.distanceMetres, greaterThan(150));
    });

    test('every corner on the lap can be announced from before it', () {
      final n = track.centreline.length;
      var announced = 0;

      for (var i = 0; i < n; i++) {
        final r = track.radiusAt(i);
        final previous = track.radiusAt((i - 1 + n) % n);
        if (!r.isFinite || r >= track.kerbRadius) continue;
        if (previous.isFinite && previous < track.kerbRadius) continue;

        // This sample is a corner entry: 40 m before it there is a sign.
        final s = i * track.length / n - 40 * Track.pxPerMetre;
        final corner = track.nextCorner(s, lookaheadMetres: 80);
        if (corner != null && corner.distanceMetres > 0) announced++;
      }

      expect(announced, greaterThan(4));
    });
  });
}
