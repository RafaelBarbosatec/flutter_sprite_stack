import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Offset, Rect;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // A playable 0..100 square.
  final field = Rect.fromLTWH(0, 0, 100, 100);

  group('rect bounds', () {
    test('a point inside is contained and has no penetration', () {
      const bounds = SpriteStackWorldBounds.rect(Rect.fromLTWH(0, 0, 100, 100));

      expect(bounds.contains(const Offset(50, 50)), isTrue);
      expect(bounds.penetrationOf(const Offset(50, 50)), 0);

      final result = bounds.constrain(const Offset(50, 50));
      expect(result.position, const Offset(50, 50));
      expect(result.outside, isFalse);
      expect(result.clamped, isFalse);
    });

    test('penetration is the distance past the edge', () {
      final bounds = SpriteStackWorldBounds.rect(field);

      expect(bounds.penetrationOf(const Offset(110, 50)), closeTo(10, 1e-9));
      expect(bounds.penetrationOf(const Offset(-4, 50)), closeTo(4, 1e-9));
      expect(bounds.contains(const Offset(110, 50)), isFalse);
    });

    test('the body radius pulls the effective edge in', () {
      final bounds = SpriteStackWorldBounds.rect(field);

      // Centre at 95 with radius 10 sticks out by 5.
      expect(
        bounds.penetrationOf(const Offset(95, 50), radius: 10),
        closeTo(5, 1e-9),
      );
      expect(bounds.contains(const Offset(95, 50), radius: 4), isTrue);
    });

    test('a corner penetrates radially', () {
      final bounds = SpriteStackWorldBounds.rect(field);

      // 5 out on both axes: the nearest valid centre is the radial distance.
      expect(
        bounds.penetrationOf(const Offset(105, 105)),
        closeTo(7.0710678, 1e-6),
      );
    });

    test('a hard edge clamps to the boundary', () {
      final bounds = SpriteStackWorldBounds.rect(field);

      final result = bounds.constrain(const Offset(130, 50));

      expect(result.position.dx, closeTo(100, 1e-9));
      expect(result.position.dy, closeTo(50, 1e-9));
      expect(result.penetration, closeTo(30, 1e-9));
      expect(result.outside, isTrue);
      expect(result.clamped, isTrue);
      expect(result.pushDirection, const Offset(-1, 0));
    });

    test('the soft band is reported but left untouched', () {
      const bounds = SpriteStackWorldBounds.rect(
        Rect.fromLTWH(0, 0, 100, 100),
        softMargin: 20,
      );

      final result = bounds.constrain(const Offset(110, 50));

      expect(result.position, const Offset(110, 50));
      expect(result.penetration, closeTo(10, 1e-9));
      expect(result.outside, isTrue);
      expect(result.clamped, isFalse);
      expect(result.band, closeTo(10, 1e-9));
    });

    test('past the soft margin the clamp stops at the soft edge', () {
      const bounds = SpriteStackWorldBounds.rect(
        Rect.fromLTWH(0, 0, 100, 100),
        softMargin: 20,
      );

      final result = bounds.constrain(const Offset(150, 50));

      expect(result.position.dx, closeTo(120, 1e-9));
      expect(result.penetration, closeTo(50, 1e-9));
      expect(result.clamped, isTrue);
      expect(result.band, closeTo(20, 1e-9));
    });

    test('a bounds smaller than the body collapses to its centre', () {
      const bounds = SpriteStackWorldBounds.rect(Rect.fromLTWH(0, 0, 10, 10));

      final result = bounds.constrain(const Offset(40, 40), radius: 30);

      expect(result.position.dx, closeTo(5, 1e-9));
      expect(result.position.dy, closeTo(5, 1e-9));
    });
  });

  group('circle bounds', () {
    const bounds = SpriteStackWorldBounds.circle(
      SpriteStackPoint(0, 0, 0),
      50,
      softMargin: 10,
    );

    test('inside and outside are measured from the centre', () {
      expect(bounds.contains(const Offset(40, 0)), isTrue);
      expect(bounds.penetrationOf(const Offset(60, 0)), closeTo(10, 1e-9));
      expect(
        bounds.penetrationOf(const Offset(0, 70), radius: 5),
        closeTo(25, 1e-9),
      );
    });

    test('the clamp pushes along the radius', () {
      final result = bounds.constrain(const Offset(90, 0));

      expect(result.position.dx, closeTo(60, 1e-9));
      expect(result.position.dy, closeTo(0, 1e-9));
      expect(result.pushDirection, const Offset(-1, 0));
      expect(result.clamped, isTrue);
    });

    test('a body larger than the region is pulled back by the soft margin', () {
      // `radius: 80` exceeds the region's 50, so the only valid centre is the
      // centre itself (allowed == 0).
      final result = bounds.constrain(const Offset(40, 0), radius: 80);

      expect(result.penetration, closeTo(40, 1e-9));
      expect(result.clamped, isTrue);
      // The clamp leaves it on the soft edge, 10 units out from the centre.
      expect(result.position.dx, closeTo(10, 1e-9));
      expect(result.pushDirection, const Offset(-1, 0));
    });
  });

  group('move with bounds', () {
    test('a free move inside the region is unchanged', () {
      final scene = SpriteStackScene();
      const bounds = SpriteStackWorldBounds.rect(
        Rect.fromLTWH(0, 0, 1000, 1000),
      );

      final result = scene.move(
        const SpriteStackPoint(100, 100, 0),
        delta: const Offset(50, 0),
        bounds: bounds,
      );

      expect(result.position.x, closeTo(150, 1e-9));
      expect(result.leftBounds, isFalse);
      expect(result.clampedToBounds, isFalse);
      expect(result.bounds, isNotNull);
    });

    test('a long move is clamped at the hard edge', () {
      final scene = SpriteStackScene();
      const bounds = SpriteStackWorldBounds.rect(
        Rect.fromLTWH(0, 0, 100, 100),
      );

      final result = scene.move(
        const SpriteStackPoint(90, 50, 7),
        delta: const Offset(400, 0),
        radius: 6,
        bounds: bounds,
      );

      expect(result.position.x, closeTo(94, 1e-9));
      expect(result.position.z, 7);
      expect(result.leftBounds, isTrue);
      expect(result.clampedToBounds, isTrue);
      expect(result.applied.dx, closeTo(4, 1e-9));
    });

    test('a move inside the soft band is not clamped', () {
      final scene = SpriteStackScene();
      const bounds = SpriteStackWorldBounds.rect(
        Rect.fromLTWH(0, 0, 100, 100),
        softMargin: 20,
      );

      final result = scene.move(
        const SpriteStackPoint(90, 50, 0),
        delta: const Offset(15, 0),
        bounds: bounds,
      );

      expect(result.position.x, closeTo(105, 1e-9));
      expect(result.leftBounds, isTrue);
      expect(result.clampedToBounds, isFalse);
      expect(result.bounds!.penetration, closeTo(5, 1e-9));
    });

    test('no bounds means the old behaviour, reported as null', () {
      final scene = SpriteStackScene();

      final result = scene.move(
        const SpriteStackPoint(90, 50, 0),
        delta: const Offset(400, 0),
      );

      expect(result.position.x, closeTo(490, 1e-9));
      expect(result.bounds, isNull);
      expect(result.leftBounds, isFalse);
    });
  });

  group('move with bounds and props', () {
    late SpriteStack stack;

    setUpAll(() async {
      stack = await _solidStack(0xFFFF0000);
    });

    tearDownAll(() {
      stack.dispose();
    });

    test('bounds are applied inside the substep loop', () {
      // A prop sits outside the playable area. The bound must stop the circle
      // before it ever reaches the prop, on the swept path, not just at the end.
      final scene = SpriteStackScene()
        ..objects.add(
          SpriteStackSceneObject(
            stack: stack,
            position: const SpriteStackPoint(150, 50, 0),
            collider: const SpriteStackCollider(size: ui.Size(30, 30)),
          ),
        );
      const bounds = SpriteStackWorldBounds.rect(
        Rect.fromLTWH(0, 0, 100, 100),
      );

      final result = scene.move(
        const SpriteStackPoint(10, 50, 0),
        delta: const Offset(300, 0),
        radius: 5,
        bounds: bounds,
      );

      expect(result.position.x, closeTo(95, 1e-9));
      expect(result.hits, isEmpty);
      expect(result.clampedToBounds, isTrue);
    });

    test('a prop still resolves after the bound clamps', () {
      // The prop straddles the edge: the circle is clamped into it, and the
      // prop wins on the next resolution pass.
      final scene = SpriteStackScene()
        ..objects.add(
          SpriteStackSceneObject(
            stack: stack,
            position: const SpriteStackPoint(92, 50, 0),
            collider: const SpriteStackCollider(size: ui.Size(30, 30)),
          ),
        );
      const bounds = SpriteStackWorldBounds.rect(
        Rect.fromLTWH(0, 0, 100, 100),
      );

      final result = scene.move(
        const SpriteStackPoint(10, 50, 0),
        delta: const Offset(300, 0),
        radius: 5,
        bounds: bounds,
      );

      expect(result.hits, isNotEmpty);
      // The region has the last word even against a prop that straddles it, so
      // the body may overlap the prop but never leaves the playable area.
      expect(result.position.x, lessThanOrEqualTo(95 + 1e-6));
    });
  });
}

Future<SpriteStack> _solidStack(int argb) async {
  const sliceHeight = 4;
  const sliceWidth = 4;
  final pixels = Uint8List(sliceWidth * sliceHeight * 4);
  for (var i = 0; i < sliceWidth * sliceHeight; i++) {
    final offset = i * 4;
    pixels[offset] = (argb >> 16) & 0xFF;
    pixels[offset + 1] = (argb >> 8) & 0xFF;
    pixels[offset + 2] = argb & 0xFF;
    pixels[offset + 3] = (argb >> 24) & 0xFF;
  }
  final image = await _decodeImage(pixels, sliceWidth, sliceHeight);
  return SpriteStack.fromImage(image, sliceCount: 1);
}

Future<ui.Image> _decodeImage(Uint8List pixels, int width, int height) {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}
