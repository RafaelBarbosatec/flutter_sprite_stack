import 'dart:ui' show Offset, Size;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const canvas = Size(400, 300);

  SpriteStackScene scene({double yaw = 0.4, double pitch = 1.0}) =>
      SpriteStackScene(
        camera: SpriteStackCamera.orbit(
          yaw: yaw,
          pitch: pitch,
          distance: 800,
          target: const SpriteStackPoint(0, 0, 0),
        ),
        zoom: 1.5,
      );

  group('ground homography', () {
    test('matches projectPoint across the plane', () {
      final s = scene();
      final h = s.groundHomography(canvas);

      var compared = 0;
      for (var x = -400.0; x <= 400; x += 100) {
        for (var y = -400.0; y <= 400; y += 100) {
          final projected = s.projectPoint(SpriteStackPoint(x, y, 0), canvas);
          if (projected == null) continue; // behind the near plane
          final mapped = h.apply(x, y);
          expect(mapped.dx, closeTo(projected.dx, 1e-6),
              reason: 'x at ($x, $y)');
          expect(mapped.dy, closeTo(projected.dy, 1e-6),
              reason: 'y at ($x, $y)');
          compared++;
        }
      }

      expect(compared, greaterThan(20), reason: 'nothing in front was checked');
    });

    test('the inverse comes back to the world point', () {
      final h = scene().groundHomography(canvas);
      final inverse = h.inverse();
      expect(inverse, isNotNull);

      for (final point in const [
        Offset(-200, 100),
        Offset(0, 0),
        Offset(300, -150),
      ]) {
        final screen = h.apply(point.dx, point.dy);
        final back = inverse!.apply(screen.dx, screen.dy);
        expect(back.dx, closeTo(point.dx, 1e-6));
        expect(back.dy, closeTo(point.dy, 1e-6));
      }
    });

    test('a singular matrix has no inverse', () {
      const flat = SpriteStackHomography(1, 2, 3, 2, 4, 6, 0, 0, 1);
      expect(flat.inverse(), isNull);
    });

    test('toMatrix4 lays the terms out for ImageShader', () {
      const h = SpriteStackHomography(
        1,
        2,
        3, //
        4,
        5,
        6, //
        7,
        8,
        9,
      );
      final storage = h.toMatrix4();
      // Column-major, normalised so the largest term is 1 (the raw matrix's
      // largest was 9), with the perspective row in `w` and z left as identity.
      const s = 1 / 9;
      final expected = <double>[
        1 * s, 4 * s, 0, 7 * s, //
        2 * s, 5 * s, 0, 8 * s, //
        0, 0, 1, 0, //
        3 * s, 6 * s, 0, 9 * s, //
      ];
      for (var i = 0; i < 16; i++) {
        expect(storage[i], closeTo(expected[i], 1e-12), reason: 'index $i');
      }
    });

    test('a texture-space mapping lands inside the texel it points at', () {
      final h = scene().groundHomography(canvas).inverse();
      expect(h, isNotNull);

      // A 2x2 tile of 400 world units: each texel covers 200 units, so the
      // texel at column 1 / row 0 spans x 200..400, y 0..200.
      const tileSize = 400.0;
      const kx = 2 / tileSize; // image pixels per world unit
      final worldToTexture = SpriteStackHomography(
        kx,
        0,
        0,
        0,
        kx,
        0,
        0,
        0,
        1,
      );
      final screenToTexture = worldToTexture.multiplied(h!);

      final screen = scene().groundHomography(canvas).apply(300, 100);
      final texel = screenToTexture.apply(screen.dx, screen.dy);

      expect(texel.dx.floor(), 1);
      expect(texel.dy.floor(), 0);
    });
  });
}
