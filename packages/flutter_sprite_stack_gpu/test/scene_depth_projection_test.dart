import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/src/scene_depth_projection.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('slice depth agrees with world projection at different camera angles',
      () {
    const size = Size(480, 300);
    for (final pitch in [0.25, 0.65, 1.2]) {
      for (final yaw in [0.0, 0.7, 1.8, math.pi, 5.4]) {
        final camera = SpriteStackCamera.orbit(
          yaw: yaw,
          pitch: pitch,
          distance: 1800,
          target: const SpriteStackPoint(0, 0, 24),
        );
        const zoom = 1.0;
        final scene = SpriteStackScene(camera: camera, zoom: zoom);
        final basis = camera.basis;
        final projection = SceneDepthProjection(
          basis: basis,
          viewport: size,
          focalLength: zoom * camera.distance,
          near: camera.near,
        );
        for (final z in [0.0, 12.0, 24.0, 40.0]) {
          for (final x in [-70.0, -42.0, 0.0]) {
            final point = SpriteStackPoint(x, 35, z);
            final screen = scene.projectPoint(point, size)!;
            final expected = basis.depthOf(point);
            expect(projection.depthAt(screen, z), closeTo(expected, 1e-7));
            final plane = projection.inverseDepthPlane(z)!;
            expect(plane.x * screen.dx + plane.y * screen.dy + plane.constant,
                closeTo(1 / expected, 1e-10));
          }
        }
      }
    }
  });

  test('scene emits geometric depth planes for each slice', () async {
    const material = SpriteStackMaterial(front: Color(0xFFAA7744));
    final stack = await SpriteStack.box(
      width: 20,
      depth: 12,
      height: 8,
      material: material,
    );
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    const size = Size(480, 300);
    final camera = SpriteStackCamera.orbit(
      yaw: 0.8,
      pitch: 0.65,
      distance: 1800,
      target: const SpriteStackPoint(0, 0, 0),
    );
    final scene = SpriteStackScene(camera: camera, objects: [
      SpriteStackSceneObject(stack: stack),
    ]);
    final batch = SliceQuadBatch(atlas);
    GpuSceneBatch(atlas).addScene(scene, size, batch);
    final radius =
        (stack.sliceWidth + stack.sliceHeight + stack.sliceCount + 4) * 2;
    final near = 1800 - radius, far = 1800 + radius;
    for (var slice = 0; slice < stack.sliceCount; slice++) {
      final at = slice * 6 * kSpriteStackVertexFloats;
      expect(batch.vertices[at + 27], 1);
      final z = slice + 0.5;
      final point = SpriteStackPoint(0, 0, z);
      final screen = scene.projectPoint(point, size)!;
      final inverseDepth = 1 / camera.basis.depthOf(point);
      final expected =
          0.02 + 0.96 * (inverseDepth - 1 / far) / (1 / near - 1 / far);
      final actual = batch.vertices[at + 24] * screen.dx +
          batch.vertices[at + 25] * screen.dy +
          batch.vertices[at + 26];
      expect(actual, closeTo(expected, 1e-5));
    }
  });

  test('rejects a parallel ray and a plane through the eye', () {
    final camera = SpriteStackCamera.orbit(pitch: 0, distance: 100);
    final projection = SceneDepthProjection(
      basis: camera.basis,
      viewport: const Size(100, 100),
      focalLength: 100,
      near: 1,
    );
    expect(projection.depthAt(const Offset(50, 50), 0), isNull);
    expect(projection.inverseDepthPlane(camera.eye.z), isNull);
  });
}
