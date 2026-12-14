import 'package:flutter/painting.dart' show Color;
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/track/interlagos.dart';
import 'package:sprite_stack_race/race/track/silverstone.dart';
import 'package:sprite_stack_race/race/track/spa.dart';
import 'package:sprite_stack_race/race/track/track.dart';
import 'package:sprite_stack_race/race/track/track_layout.dart';
import 'package:sprite_stack_race/race/track/tracks.dart';
import 'package:sprite_stack_race/race/track/upcoming_corner.dart';

/// A plain rectangle: easy to reason about, and nothing like Interlagos.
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
  palette: TrackPalette(grassA: Color(0xFFD9C48A)),
);

void main() {
  group('TrackLayout', () {
    test('ships at least one circuit', () {
      expect(kTracks, isNotEmpty);
      expect(kTracks.first.id, 'interlagos');
    });

    test('rejects a broken layout when a Track is built', () {
      expect(
        () => Track(
          layout: const TrackLayout(
            id: 'broken',
            name: 'Broken',
            officialName: 'Broken',
            country: 'Nowhere',
            countryCode: 'NW',
            startIndex: 0,
            route: [(0, 0), (10, 10)],
          ),
        ),
        throwsArgumentError,
      );
      expect(
        () => Track(
          layout: const TrackLayout(
            id: 'broken',
            name: 'Broken',
            officialName: 'Broken',
            country: 'Nowhere',
            countryCode: 'NW',
            startIndex: 9,
            route: [(0, 0), (10, 10), (20, 0)],
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('a Track follows its layout', () {
    test('builds any layout, not just the shipped circuit', () {
      final track = Track(layout: _square);

      // A 300 m square is 1200 m around; Chaikin rounds the four corners, so
      // the driven lap is slightly shorter.
      expect(track.lengthInMetres, inInclusiveRange(1050, 1200));
      expect(track.cornerCount, 4);
    });

    test('the same geometry in, the same track out', () {
      final a = Track(layout: _square);
      final b = Track(layout: _square);

      expect(a.lengthInMetres, closeTo(b.lengthInMetres, 1e-9));
      expect(a.centreline.length, b.centreline.length);
      expect(a.mapSize.x, b.mapSize.x);
    });

    test('a different layout produces a different circuit', () {
      final square = Track(layout: _square);
      final inter = Track(layout: interlagos);

      expect(inter.lengthInMetres, greaterThan(square.lengthInMetres));
      expect(inter.cornerCount, isNot(square.cornerCount));
    });

    test('the palette travels with the layout', () {
      final track = Track(layout: _square);

      expect(track.layout.palette.grassA, const Color(0xFFD9C48A));
    });

    test('the grass margin comes from the layout', () {
      final tight = TrackLayout(
        id: 'tight',
        name: 'Tight',
        officialName: 'Tight',
        country: 'Teste',
        countryCode: 'TT',
        startIndex: 0,
        route: _square.route,
        pad: 10,
      );
      final roomy = TrackLayout(
        id: 'roomy',
        name: 'Roomy',
        officialName: 'Roomy',
        country: 'Teste',
        countryCode: 'TT',
        startIndex: 0,
        route: _square.route,
        pad: 100,
      );

      expect(
        Track(layout: roomy).worldWidth,
        greaterThan(Track(layout: tight).worldWidth),
      );
    });

    test('Interlagos runs anti-clockwise, as the real circuit does', () {
      final track = Track(layout: interlagos);
      final points = track.centreline;

      // Shoelace with +y down: a positive area is clockwise on screen, so the
      // real circuit (which is raced anti-clockwise) must come out negative.
      // This is the only thing keeping the route from being stored backwards.
      var twiceArea = 0.0;
      for (var i = 0; i < points.length; i++) {
        final a = points[i];
        final b = points[(i + 1) % points.length];
        twiceArea += a.x * b.y - b.x * a.y;
      }

      expect(twiceArea, lessThan(0));
    });

    test('Interlagos measures its own route', () {
      final track = Track(layout: interlagos);

      // The card shows the length of the centreline the game actually drives,
      // not a catalogue number: the hand-traced route comes out ~2% longer
      // than the official 4,309 m.
      expect(track.lengthInMetres / 1000, closeTo(4.411, 0.05));
      expect(track.cornerCount, inInclusiveRange(8, 22));
    });

    test('Spa runs clockwise, as the real circuit does', () {
      final track = Track(layout: spa);
      final points = track.centreline;

      // Shoelace with +y down: positive is clockwise on screen. Spa is raced
      // clockwise, so the route must come out positive — the mirror image of
      // the Interlagos test above.
      var twiceArea = 0.0;
      for (var i = 0; i < points.length; i++) {
        final a = points[i];
        final b = points[(i + 1) % points.length];
        twiceArea += a.x * b.y - b.x * a.y;
      }

      expect(twiceArea, greaterThan(0));

      // And the lap really is driven that way: at its highest point the car
      // heads to the right, which is clockwise-looking on screen.
      var top = 0;
      for (var i = 1; i < points.length; i++) {
        if (points[i].y < points[top].y) top = i;
      }
      final next = points[(top + 10) % points.length];
      expect(next.x - points[top].x, greaterThan(0));
    });

    test('Spa measures its own route', () {
      final track = Track(layout: spa);

      // Traced from the 7,004 m lap: the game drives the traced centreline,
      // not a catalogue number.
      expect(track.lengthInMetres / 1000, closeTo(7.005, 0.06));
      expect(track.cornerCount, inInclusiveRange(10, 22));
    });

    test('Spa starts on the straight, with La Source as the first corner', () {
      final track = Track(layout: spa);

      // The line sits a third of the way down the start/finish straight, as
      // the chequered flag does on the official map, so La Source is ~345 m
      // ahead rather than right on top of the grid.
      final corner = track.nextCorner(track.startS, lookaheadMetres: 450);
      expect(corner, isNotNull);
      expect(corner!.distanceMetres, closeTo(345, 20));
      expect(corner.tightness, CornerTightness.tight);

      // ...and the last grid slot, 26 m behind the line, still has 100 m of
      // straight ahead of it: the three cars line up on asphalt.
      expect(
        track.nextCorner(track.startS - 26, lookaheadMetres: 100),
        isNull,
      );
    });

    test('Silverstone runs clockwise, as the real circuit does', () {
      final track = Track(layout: silverstone);
      final points = track.centreline;

      // Shoelace with +y down: positive is clockwise on screen.
      var twiceArea = 0.0;
      for (var i = 0; i < points.length; i++) {
        final a = points[i];
        final b = points[(i + 1) % points.length];
        twiceArea += a.x * b.y - b.x * a.y;
      }

      expect(twiceArea, greaterThan(0));

      // At the top of the lap the car heads to the right — clockwise-looking.
      var top = 0;
      for (var i = 1; i < points.length; i++) {
        if (points[i].y < points[top].y) top = i;
      }
      final next = points[(top + 10) % points.length];
      expect(next.x - points[top].x, greaterThan(0));
    });

    test('Silverstone measures its own route', () {
      final track = Track(layout: silverstone);

      // Traced from the 5,891 m lap: the game drives the traced centreline,
      // not a catalogue number.
      expect(track.lengthInMetres / 1000, closeTo(5.891, 0.06));
      expect(track.cornerCount, inInclusiveRange(12, 22));
    });

    test('Silverstone starts on the straight, with Abbey ahead', () {
      final track = Track(layout: silverstone);

      // The line is on the start/finish straight, right at the chequered flag
      // of the map, so the first corner (Abbey) is ~215 m ahead.
      final corner = track.nextCorner(track.startS, lookaheadMetres: 300);
      expect(corner, isNotNull);
      expect(corner!.distanceMetres, closeTo(214, 30));
      expect(corner.tightness, CornerTightness.medium);

      // The grid, 26 m behind the line, still has 100 m of straight: the
      // three cars line up on asphalt.
      expect(
        track.nextCorner(track.startS - 26, lookaheadMetres: 100),
        isNull,
      );
    });
  });
}
