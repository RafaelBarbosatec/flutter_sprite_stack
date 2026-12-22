import 'dart:ui';

import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SolidQuadBatch', () {
    test('a quad is six vertices of seven floats', () {
      final batch = SolidQuadBatch()
        ..addQuad(
          const Offset(10, 20),
          const Offset(30, 20),
          const Offset(30, 40),
          const Offset(10, 40),
          const Color(0xFF112233),
          depth: 0.25,
        );

      expect(batch.vertexCount, 6);
      expect(batch.triangleCount, 2);
      expect(batch.vertices.length, 6 * kSolidVertexFloats);

      // TL, TR, BR and TL, BR, BL.
      expect(_point(batch, 0), const Offset(10, 20));
      expect(_point(batch, 1), const Offset(30, 20));
      expect(_point(batch, 2), const Offset(30, 40));
      expect(_point(batch, 3), const Offset(10, 20));
      expect(_point(batch, 4), const Offset(30, 40));
      expect(_point(batch, 5), const Offset(10, 40));

      for (var i = 0; i < 6; i++) {
        expect(_depth(batch, i), 0.25);
        _expectColor(batch, i, const Color(0xFF112233));
      }
    });

    test('a rectangle carries its corners and colour', () {
      final batch = SolidQuadBatch()
        ..addRect(
          const Rect.fromLTRB(0, 0, 100, 50),
          const Color(0x80FF8800),
          depth: 0.5,
        );

      expect(batch.vertexCount, 6);
      expect(_point(batch, 0), const Offset(0, 0));
      expect(_point(batch, 1), const Offset(100, 0));
      expect(_point(batch, 2), const Offset(100, 50));
      _expectColor(batch, 0, const Color(0x80FF8800));
      expect(_depth(batch, 0), 0.5);
    });

    test('a vertical gradient ramps between the two edge colours', () {
      final batch = SolidQuadBatch()
        ..addVerticalGradient(
          left: 0,
          right: 200,
          top: 10,
          bottom: 110,
          topColor: const Color(0xFF000000),
          bottomColor: const Color(0xFFFFFFFF),
        );

      expect(batch.vertexCount, 6);
      expect(_point(batch, 0), const Offset(0, 10));
      expect(_point(batch, 1), const Offset(200, 10));
      expect(_point(batch, 2), const Offset(200, 110));
      _expectColor(batch, 0, const Color(0xFF000000));
      _expectColor(batch, 1, const Color(0xFF000000));
      _expectColor(batch, 2, const Color(0xFFFFFFFF));
      _expectColor(batch, 3, const Color(0xFF000000));
      _expectColor(batch, 4, const Color(0xFFFFFFFF));
      _expectColor(batch, 5, const Color(0xFFFFFFFF));
    });

    test('a polygon becomes a fan of triangles', () {
      final batch = SolidQuadBatch()
        ..addPolygon(
          const [
            Offset(0, 0),
            Offset(10, 0),
            Offset(10, 10),
            Offset(5, 15),
            Offset(0, 10),
          ],
          const Color(0xFF00FF00),
          depth: 0.1,
        );

      expect(batch.vertexCount, 9);
      expect(batch.triangleCount, 3);
      // Every triangle starts at the first point of the fan.
      expect(_point(batch, 0), const Offset(0, 0));
      expect(_point(batch, 3), const Offset(0, 0));
      expect(_point(batch, 6), const Offset(0, 0));
      _expectColor(batch, 8, const Color(0xFF00FF00));
    });

    test('a polygon with fewer than three points writes nothing', () {
      final batch = SolidQuadBatch()
        ..addPolygon(
            const [Offset.zero, Offset(1, 1)], const Color(0xFF000000));
      expect(batch.isEmpty, isTrue);
      expect(batch.vertexCount, 0);
    });

    test('clear resets the stream and keeps the buffer', () {
      final batch = SolidQuadBatch()
        ..addRect(const Rect.fromLTWH(0, 0, 1, 1), const Color(0xFF000000));
      expect(batch.isEmpty, isFalse);
      final buffer = batch.vertices.buffer;
      final capacity = buffer.lengthInBytes;
      batch.clear();
      expect(batch.isEmpty, isTrue);
      expect(batch.vertexCount, 0);
      expect(batch.vertices, isEmpty);
      batch.addRect(const Rect.fromLTWH(0, 0, 1, 1), const Color(0xFF000000));
      expect(batch.vertexCount, 6);
      expect(batch.vertices.buffer.hashCode, buffer.hashCode);
      expect(batch.vertices.buffer.lengthInBytes, capacity);
    });

    test('the stream grows for a large batch', () {
      final batch = SolidQuadBatch();
      for (var i = 0; i < 1000; i++) {
        batch.addRect(
          Rect.fromLTWH(i.toDouble(), 0, 1, 1),
          const Color(0xFF000000),
        );
      }
      expect(batch.vertexCount, 6000);
      expect(_point(batch, 5999), const Offset(999, 1));
    });
  });
}

Offset _point(SolidQuadBatch batch, int vertex) {
  final v = batch.vertices;
  final at = vertex * kSolidVertexFloats;
  return Offset(v[at + 4], v[at + 5]);
}

double _depth(SolidQuadBatch batch, int vertex) =>
    batch.vertices[vertex * kSolidVertexFloats + 6];

void _expectColor(SolidQuadBatch batch, int vertex, Color expected) {
  final v = batch.vertices;
  final at = vertex * kSolidVertexFloats;
  expect(v[at], closeTo(expected.r, 1e-3), reason: 'red of vertex $vertex');
  expect(v[at + 1], closeTo(expected.g, 1e-3),
      reason: 'green of vertex $vertex');
  expect(v[at + 2], closeTo(expected.b, 1e-3),
      reason: 'blue of vertex $vertex');
  expect(v[at + 3], closeTo(expected.a, 1e-3),
      reason: 'alpha of vertex $vertex');
}
