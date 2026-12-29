import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Offset, Size;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpriteStackCollisionBody.rayDistance', () {
    const box = SpriteStackCollisionBody(
      center: Offset.zero,
      halfWidth: 10,
      halfDepth: 10,
    );

    test('enters the near face of a box', () {
      expect(
        box.rayDistance(const Offset(-30, 0), const Offset(1, 0)),
        closeTo(20, 1e-9),
      );
    });

    test('misses a box behind the ray', () {
      expect(
        box.rayDistance(const Offset(-30, 0), const Offset(-1, 0)),
        isNull,
      );
    });

    test('a ray that starts inside hits at zero', () {
      expect(
        box.rayDistance(const Offset(2, 3), const Offset(1, 0)),
        closeTo(0, 1e-9),
      );
    });

    test('maxDistance clips the reach', () {
      expect(
        box.rayDistance(const Offset(-30, 0), const Offset(1, 0),
            maxDistance: 19),
        isNull,
      );
      expect(
        box.rayDistance(const Offset(-30, 0), const Offset(1, 0),
            maxDistance: 20),
        closeTo(20, 1e-9),
      );
    });

    test('a parallel ray outside the slab misses', () {
      expect(
        box.rayDistance(const Offset(20, -30), const Offset(0, 1)),
        isNull,
      );
    });

    test('respects the body yaw', () {
      // A 20 x 4 box turned a quarter turn is thin across world x and long
      // across world y, so a ray climbing +y enters at y = -10, not y = -2.
      const turned = SpriteStackCollisionBody(
        center: Offset.zero,
        halfWidth: 10,
        halfDepth: 2,
        yaw: math.pi / 2,
      );

      expect(
        turned.rayDistance(const Offset(0, -20), const Offset(0, 1)),
        closeTo(10, 1e-9),
      );
    });

    test('a degenerate body is never hit', () {
      const flat = SpriteStackCollisionBody(
        center: Offset.zero,
        halfWidth: 10,
        halfDepth: 0,
      );

      expect(
          flat.rayDistance(const Offset(-30, 0), const Offset(1, 0)), isNull);
    });
  });

  group('SpriteStackScene.groundPointAt', () {
    test('is the inverse of projectPoint at any camera angle', () {
      const size = Size(900, 600);
      final points = [
        SpriteStackPoint.zero,
        const SpriteStackPoint(120, -80, 0),
        const SpriteStackPoint(-250, 310, 0),
        const SpriteStackPoint(40, 40, 0),
      ];

      for (final yaw in [0.0, 0.8, 2.1, -1.3]) {
        for (final pitch in [0.25, 0.6, 1.2]) {
          final scene = SpriteStackScene(
            camera: SpriteStackCamera.orbit(
              yaw: yaw,
              pitch: pitch,
              distance: 900,
            ),
            zoom: 2.4,
          );

          for (final point in points) {
            final screen = scene.projectPoint(point, size);
            expect(screen, isNotNull, reason: 'yaw $yaw pitch $pitch');

            final back = scene.groundPointAt(screen!, size);
            expect(back, isNotNull, reason: 'yaw $yaw pitch $pitch');
            expect(back!.x, closeTo(point.x, 1e-6));
            expect(back.y, closeTo(point.y, 1e-6));
            expect(back.z, 0);
          }
        }
      }
    });

    test('returns null above the horizon', () {
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6),
        zoom: 2.4,
      );

      // Far above the frame the ray climbs away from the ground.
      expect(
          scene.groundPointAt(const Offset(450, -100000), const Size(900, 600)),
          isNull);
    });

    test('returns null for an empty canvas', () {
      final scene = SpriteStackScene();

      expect(scene.groundPointAt(Offset.zero, Size.zero), isNull);
    });
  });

  group('SpriteStackScene.objectAt', () {
    late SpriteStack stack;

    setUp(() async {
      stack = await _stackFromSlices(
        [_solidMask(width: 4, depth: 4)],
        width: 4,
        depth: 4,
      );
    });

    tearDown(() => stack.dispose());

    test('finds the prop under the pointer', () {
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6),
        zoom: 2.4,
      );
      final prop = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(120, -60, 0),
        scale: 8,
      );
      scene.objects.add(prop);

      const size = Size(900, 600);
      final projection = scene.projectObject(prop, size)!;

      expect(scene.objectAt(projection.position, size), same(prop));
    });

    test('returns null over empty ground', () {
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6),
        zoom: 2.4,
      );
      scene.objects.add(
        SpriteStackSceneObject(
          stack: stack,
          position: const SpriteStackPoint(120, -60, 0),
          scale: 8,
        ),
      );

      expect(scene.objectAt(const Offset(2, 2), const Size(900, 600)), isNull);
    });

    test('picks the nearer prop when their bounds overlap', () {
      const size = Size(900, 600);
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6),
        zoom: 2.4,
      );
      // A huge prop at the orbit target covers most of the frame; a small one
      // sits a few units towards the camera, so its bounds overlap the huge
      // one's but it is closer to the eye.
      final far = SpriteStackSceneObject(stack: stack, scale: 40);
      final near = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(5, -5, 0),
      );
      scene.objects.addAll([far, near]);

      final farProjection = scene.projectObject(far, size)!;
      final nearProjection = scene.projectObject(near, size)!;
      expect(nearProjection.depth, lessThan(farProjection.depth));
      expect(farProjection.bounds.contains(nearProjection.position), isTrue);

      expect(scene.objectAt(nearProjection.position, size), same(near));
    });

    test('padding grows the pick rectangle', () {
      const size = Size(900, 600);
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6),
        zoom: 2.4,
      );
      final prop = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(120, -60, 0),
        scale: 8,
      );
      scene.objects.add(prop);

      final projection = scene.projectObject(prop, size)!;
      // A few pixels above the top edge: outside the bare rectangle, well
      // inside one padded by a single art pixel (scale 8 makes that ~19 px).
      final above = Offset(
        projection.bounds.center.dx,
        projection.bounds.top - 4,
      );
      expect(projection.bounds.contains(above), isFalse);
      expect(scene.objectAt(above, size), isNull);
      expect(scene.objectAt(above, size, padding: 1), same(prop));

      // The per-prop knob composes with the scene-wide value.
      prop.pickPadding = 1;
      expect(scene.objectAt(above, size), same(prop));
      prop.pickPadding = 0;
    });

    test('negative padding shrinks the pick rectangle', () {
      const size = Size(900, 600);
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6),
        zoom: 2.4,
      );
      final prop = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(120, -60, 0),
        scale: 8,
      );
      scene.objects.add(prop);

      final projection = scene.projectObject(prop, size)!;
      final inside = Offset(
        projection.bounds.center.dx,
        projection.bounds.top + 3,
      );
      expect(projection.bounds.contains(inside), isTrue);

      expect(scene.objectAt(inside, size, pixelPerfect: false), same(prop));
      expect(scene.objectAt(inside, size, padding: -1), isNull);
    });

    test('a rectangle shrunk to nothing is not pickable', () {
      const size = Size(900, 600);
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6),
        zoom: 2.4,
      );
      final prop = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(120, -60, 0),
        scale: 8,
      );
      scene.objects.add(prop);

      final projection = scene.projectObject(prop, size)!;

      expect(scene.objectAt(projection.position, size), same(prop));
      expect(scene.objectAt(projection.position, size, padding: -1000), isNull);
    });

    test('ignore skips a prop', () {
      const size = Size(900, 600);
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6),
        zoom: 2.4,
      );
      final prop = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(120, -60, 0),
        scale: 8,
      );
      scene.objects.add(prop);

      final projection = scene.projectObject(prop, size)!;

      expect(scene.objectAt(projection.position, size), same(prop));
      expect(
        scene.objectAt(projection.position, size, ignore: prop),
        isNull,
      );
    });
  });

  group('SpriteStackScene.raycastGround', () {
    late SpriteStack stack;

    setUp(() async {
      stack = await _stackFromSlices(
        [_solidMask(width: 4, depth: 4)],
        width: 4,
        depth: 4,
      );
    });

    tearDown(() => stack.dispose());

    SpriteStackSceneObject prop({
      required SpriteStackPoint at,
      double height = 10,
      Size size = const Size(20, 20),
      double yaw = 0,
    }) =>
        SpriteStackSceneObject(
          stack: stack,
          position: at,
          yaw: yaw,
          collider: SpriteStackCollider(size: size, height: height),
        );

    test('hits the nearest collider in front', () {
      final near = prop(at: const SpriteStackPoint(100, 0, 0));
      final far = prop(at: const SpriteStackPoint(300, 0, 0));
      final scene = SpriteStackScene(objects: [far, near]);

      final hit = scene.raycastGround(
        SpriteStackPoint.zero,
        const Offset(1, 0),
      );

      expect(hit, isNotNull);
      expect(hit!.object, same(near));
      expect(hit.distance, closeTo(90, 1e-9));
      expect(hit.point.x, closeTo(90, 1e-9));
      expect(hit.point.y, closeTo(0, 1e-9));
      expect(hit.point.z, 0);
    });

    test('respects maxDistance', () {
      final scene = SpriteStackScene(
        objects: [prop(at: const SpriteStackPoint(100, 0, 0))],
      );

      expect(
        scene.raycastGround(
          SpriteStackPoint.zero,
          const Offset(1, 0),
          maxDistance: 89,
        ),
        isNull,
      );
      expect(
        scene.raycastGround(
          SpriteStackPoint.zero,
          const Offset(1, 0),
          maxDistance: 90,
        ),
        isNotNull,
      );
    });

    test('skips the ignored prop', () {
      final near = prop(at: const SpriteStackPoint(100, 0, 0));
      final far = prop(at: const SpriteStackPoint(300, 0, 0));
      final scene = SpriteStackScene(objects: [near, far]);

      final hit = scene.raycastGround(
        SpriteStackPoint.zero,
        const Offset(1, 0),
        ignore: near,
      );

      expect(hit!.object, same(far));
      expect(hit.distance, closeTo(290, 1e-9));
    });

    test('skips bodies no taller than stepHeight', () {
      final low = prop(at: const SpriteStackPoint(100, 0, 0), height: 4);
      final tall = prop(at: const SpriteStackPoint(300, 0, 0), height: 40);
      final scene = SpriteStackScene(objects: [low, tall]);

      expect(
        scene
            .raycastGround(
              SpriteStackPoint.zero,
              const Offset(1, 0),
              stepHeight: 5,
            )!
            .distance,
        closeTo(290, 1e-9),
      );
      expect(
        scene.raycastGround(
          SpriteStackPoint.zero,
          const Offset(1, 0),
          stepHeight: 50,
        ),
        isNull,
      );
    });

    test('returns null for a zero direction', () {
      final scene = SpriteStackScene(
        objects: [prop(at: const SpriteStackPoint(100, 0, 0))],
      );

      expect(
        scene.raycastGround(SpriteStackPoint.zero, Offset.zero),
        isNull,
      );
    });

    test('a ray that starts inside hits at zero', () {
      final scene = SpriteStackScene(
        objects: [prop(at: const SpriteStackPoint(100, 0, 0))],
      );

      final hit = scene.raycastGround(
        const SpriteStackPoint(100, 0, 0),
        const Offset(1, 0),
      );

      expect(hit!.distance, closeTo(0, 1e-9));
    });

    test('respects the prop yaw', () {
      // 20 x 4 turned a quarter turn: thin across world x, long across world y.
      final scene = SpriteStackScene(
        objects: [
          prop(
            at: const SpriteStackPoint(0, 0, 0),
            size: const Size(20, 4),
            yaw: math.pi / 2,
          ),
        ],
      );

      final hit = scene.raycastGround(
        const SpriteStackPoint(0, -20, 0),
        const Offset(0, 1),
      );

      expect(hit!.distance, closeTo(10, 1e-9));
    });

    test('a non-normalised direction gives the same distance', () {
      final scene = SpriteStackScene(
        objects: [prop(at: const SpriteStackPoint(100, 0, 0))],
      );

      final hit = scene.raycastGround(
        SpriteStackPoint.zero,
        const Offset(7, 0),
      );

      expect(hit!.distance, closeTo(90, 1e-9));
    });
  });
}

/// All-opaque mask of [width] x [depth].
List<int> _solidMask({required int width, required int depth}) =>
    List<int>.filled(width * depth, 255);

/// RGBA atlas with one frame and the given alpha per slice.
Uint8List _atlas({
  required int sliceWidth,
  required int sliceHeight,
  required List<List<int>> slices,
}) {
  final stripWidth = sliceWidth * slices.length;
  final pixels = Uint8List(stripWidth * sliceHeight * 4);
  for (var slice = 0; slice < slices.length; slice++) {
    for (var y = 0; y < sliceHeight; y++) {
      for (var x = 0; x < sliceWidth; x++) {
        final offset = (y * stripWidth + slice * sliceWidth + x) * 4;
        final alpha = slices[slice][y * sliceWidth + x];
        pixels[offset] = 255;
        pixels[offset + 1] = 255;
        pixels[offset + 2] = 255;
        pixels[offset + 3] = alpha;
      }
    }
  }
  return pixels;
}

Future<SpriteStack> _stackFromSlices(
  List<List<int>> slices, {
  required int width,
  required int depth,
}) async {
  final pixels = _atlas(
    sliceWidth: width,
    sliceHeight: depth,
    slices: slices,
  );
  final image = await _decodeImage(
    pixels,
    width * slices.length,
    depth,
  );
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final stack = await SpriteStack.decode(
    png!.buffer.asUint8List(),
    sliceCount: slices.length,
  );
  image.dispose();
  return stack;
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
