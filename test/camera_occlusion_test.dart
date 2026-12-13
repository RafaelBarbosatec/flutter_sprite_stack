import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SpriteStack stack;
  late SpriteStackScene scene;
  late SpriteStackSceneObject wall;

  setUp(() async {
    stack = SpriteStack.fromImage(await _solidImage(4, 4), sliceCount: 1);
    scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0.55, distance: 400),
    );
    wall = SpriteStackSceneObject(
      stack: stack,
      position: const SpriteStackPoint(0, -150, 0),
      // A wide, tall box between the subject (origin) and the camera, which
      // sits behind it on -Y.
      collider: const SpriteStackCollider(
        size: ui.Size(400, 40),
        height: 300,
      ),
    );
    scene.objects.add(wall);
  });

  tearDown(() => stack.dispose());

  group('SpriteStackCameraOcclusion', () {
    test('pulls the camera in front of a blocking prop', () {
      final occlusion = SpriteStackCameraOcclusion(desiredDistance: 400);

      final result = occlusion.update(
        scene,
        scene.camera,
        subject: SpriteStackPoint.zero,
      );

      expect(result.occluded, isTrue);
      expect(result.occluder, same(wall));
      expect(result.requestedDistance, 400);
      expect(result.distance, lessThan(400));
      expect(result.distance, greaterThanOrEqualTo(48));
      expect(scene.camera.distance, closeTo(result.distance, 1e-9));

      // The eye ends up on the subject's side of the wall (near face y=-130).
      expect(scene.camera.eye.y, greaterThan(-130));
    });

    test('leaves the boom alone when the line is clear', () {
      scene.objects.remove(wall);
      final occlusion = SpriteStackCameraOcclusion(desiredDistance: 400);

      final result = occlusion.update(
        scene,
        scene.camera,
        subject: SpriteStackPoint.zero,
      );

      expect(result.occluded, isFalse);
      expect(result.hit, isNull);
      expect(result.distance, closeTo(400, 1e-9));
    });

    test('snaps in but recovers smoothly', () {
      final occlusion = SpriteStackCameraOcclusion(
        desiredDistance: 400,
        recoveryRate: 6,
      );

      final pulled = occlusion.update(
        scene,
        scene.camera,
        subject: SpriteStackPoint.zero,
      );
      expect(pulled.distance, lessThan(400));

      // Once the wall is gone, the first frame only moves part of the way.
      scene.objects.remove(wall);
      final partial = occlusion.update(
        scene,
        scene.camera,
        subject: SpriteStackPoint.zero,
        dt: 0.05,
      );
      expect(partial.distance, greaterThan(pulled.distance));
      expect(partial.distance, lessThan(400));

      final recovered = occlusion.update(
        scene,
        scene.camera,
        subject: SpriteStackPoint.zero,
        dt: 2,
      );
      expect(recovered.distance, closeTo(400, 1));
    });

    test('ignores bodies the character can step over', () {
      wall.collider = const SpriteStackCollider(
        size: ui.Size(400, 40),
        height: 10,
      );
      final occlusion = SpriteStackCameraOcclusion(
        desiredDistance: 400,
        stepHeight: 20,
      );

      final result = occlusion.update(
        scene,
        scene.camera,
        subject: SpriteStackPoint.zero,
      );

      expect(result.occluded, isFalse);
      expect(result.distance, closeTo(400, 1e-9));
    });

    test('ignores the subject own body', () {
      scene.objects.remove(wall);
      final player = SpriteStackSceneObject(
        stack: stack,
        position: SpriteStackPoint.zero,
        collider: const SpriteStackCollider(
          size: ui.Size(30, 30),
          height: 100,
        ),
      );
      scene.objects.add(player);

      final occlusion = SpriteStackCameraOcclusion(
        desiredDistance: 400,
        ignore: player,
      );

      final result = occlusion.update(
        scene,
        scene.camera,
        subject: SpriteStackPoint.zero,
      );
      expect(result.occluded, isFalse);
      expect(result.distance, closeTo(400, 1e-9));

      // Without the ignore the ray starts inside the player and the camera
      // would be pushed all the way to minDistance.
      final naive = SpriteStackCameraOcclusion(desiredDistance: 400);
      final blocked = naive.update(
        scene,
        scene.camera,
        subject: SpriteStackPoint.zero,
      );
      expect(blocked.occluded, isTrue);
      expect(blocked.distance, closeTo(48, 1e-9));
    });

    test('never gets closer than minDistance', () {
      final occlusion = SpriteStackCameraOcclusion(
        desiredDistance: 400,
        minDistance: 120,
      );

      final result = occlusion.update(
        scene,
        scene.camera,
        subject: SpriteStackPoint.zero,
      );

      expect(result.distance, greaterThanOrEqualTo(120));
      expect(scene.camera.distance, greaterThanOrEqualTo(120));
    });
  });
}

Future<ui.Image> _solidImage(int width, int height) async {
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    pixels[i * 4] = 0xFF;
    pixels[i * 4 + 1] = 0xFF;
    pixels[i * 4 + 2] = 0xFF;
    pixels[i * 4 + 3] = 0xFF;
  }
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
