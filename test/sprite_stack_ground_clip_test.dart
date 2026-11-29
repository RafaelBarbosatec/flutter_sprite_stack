import 'dart:ui' show Offset, Rect;

import 'package:flutter_sprite_stack/src/sprite_stack_ground_clip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const bounds = Rect.fromLTRB(0, 0, 400, 300);

  group('clipGroundPolygonToRect', () {
    test('a polygon inside the rect comes back unchanged', () {
      const polygon = [
        Offset(10, 10),
        Offset(110, 10),
        Offset(110, 60),
        Offset(10, 60),
      ];

      final clipped = clipGroundPolygonToRect(polygon, bounds);

      expect(clipped.length, 4);
      expect(clipped.toSet(), polygon.toSet());
    });

    test('a polygon outside the rect comes back empty', () {
      const polygon = [
        Offset(500, 500),
        Offset(600, 500),
        Offset(600, 600),
        Offset(500, 600),
      ];

      expect(clipGroundPolygonToRect(polygon, bounds), isEmpty);
    });

    test('a polygon covering the rect is cut down to the rect', () {
      const polygon = [
        Offset(-10000, -10000),
        Offset(10000, -10000),
        Offset(10000, 10000),
        Offset(-10000, 10000),
      ];

      final clipped = clipGroundPolygonToRect(polygon, bounds);

      expect(clipped.length, 4);
      for (final point in clipped) {
        expect(point.dx, inInclusiveRange(bounds.left, bounds.right));
        expect(point.dy, inInclusiveRange(bounds.top, bounds.bottom));
      }
      // The corners of the rect are exactly the corners of the result.
      expect(clipped.toSet(), {
        const Offset(0, 0),
        const Offset(400, 0),
        const Offset(400, 300),
        const Offset(0, 300),
      });
    });

    test('a near-plane corner millions of pixels away is bounded', () {
      // This is the shape the follow camera produces: three corners in view, one
      // just in front of the camera and kilometres to the side.
      const polygon = [
        Offset(100, 200),
        Offset(200, 200),
        Offset(200, 260),
        Offset(-5574570, 40),
      ];

      final clipped = clipGroundPolygonToRect(polygon, bounds);

      expect(clipped, isNotEmpty);
      for (final point in clipped) {
        expect(point.dx, inInclusiveRange(bounds.left, bounds.right));
        expect(point.dy, inInclusiveRange(bounds.top, bounds.bottom));
      }
    });

    test('a non-finite point drops the polygon instead of poisoning the path',
        () {
      const polygon = [
        Offset(10, 10),
        Offset(double.infinity, 10),
        Offset(10, 60),
      ];

      expect(clipGroundPolygonToRect(polygon, bounds), isEmpty);
    });
  });

  group('clipGroundSegmentToRect', () {
    test('a segment inside the rect is unchanged', () {
      final segment = clipGroundSegmentToRect(
        const Offset(10, 10),
        const Offset(390, 290),
        bounds,
      );

      expect(segment, isNotNull);
      expect(segment!.$1, const Offset(10, 10));
      expect(segment.$2, const Offset(390, 290));
    });

    test('a segment missing the rect is dropped', () {
      expect(
        clipGroundSegmentToRect(
          const Offset(500, 500),
          const Offset(600, 600),
          bounds,
        ),
        isNull,
      );
    });

    test('a segment with an endpoint millions of pixels away is bounded', () {
      // The near-plane clip leaves grid lines with endpoints at this scale when
      // the camera sits on them.
      final segment = clipGroundSegmentToRect(
        const Offset(-4967556, 150),
        const Offset(380, 150),
        bounds,
      );

      expect(segment, isNotNull);
      expect(segment!.$1.dx, closeTo(bounds.left, 1e-9));
      expect(segment.$1.dy, closeTo(150, 1e-9));
      expect(segment.$2, const Offset(380, 150));
    });

    test('a segment crossing the rect keeps the visible part', () {
      final segment = clipGroundSegmentToRect(
        const Offset(-100, 150),
        const Offset(500, 150),
        bounds,
      );

      expect(segment, isNotNull);
      expect(segment!.$1, const Offset(0, 150));
      expect(segment.$2, const Offset(400, 150));
    });
  });
}
