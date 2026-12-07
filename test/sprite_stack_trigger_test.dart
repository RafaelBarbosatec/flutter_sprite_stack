import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SpriteStack stack;

  setUpAll(() async {
    stack = await _solidStack(0xFFFF0000);
  });

  tearDownAll(() {
    stack.dispose();
  });

  SpriteStackSceneObject prop({
    required double x,
    double y = 0,
    double size = 40,
    double? height,
    bool trigger = false,
    Object? userData,
  }) {
    return SpriteStackSceneObject(
      stack: stack,
      position: SpriteStackPoint(x, y, 0),
      userData: userData,
      collider: SpriteStackCollider(
        size: ui.Size(size, size),
        height: height,
        trigger: trigger,
      ),
    );
  }

  group('trigger colliders', () {
    test('collisionBodyOf marks the body as a trigger', () {
      final scene = SpriteStackScene();
      final pad = prop(x: 0, trigger: true);
      scene.objects.add(pad);

      final body = scene.collisionBodyOf(pad);

      expect(body, isNotNull);
      expect(body!.trigger, isTrue);
      expect(identical(body.object, pad), isTrue);
    });

    test('move passes straight through a trigger', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 50, trigger: true));

      final result = scene.move(
        SpriteStackPoint.zero,
        delta: const ui.Offset(100, 0),
        radius: 4,
      );

      expect(result.collided, isFalse);
      expect(result.hits, isEmpty);
      expect(result.position.x, closeTo(100, 1e-9));
    });

    test('blocks ignores a trigger', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 0, trigger: true));

      expect(scene.blocks(SpriteStackPoint.zero, radius: 2), isFalse);
    });

    test('collisionsAt reports the trigger, with the flag set', () {
      final scene = SpriteStackScene();
      final pad = prop(x: 0, trigger: true, userData: 'boost');
      scene.objects.add(pad);

      final hits = scene.collisionsAt(SpriteStackPoint.zero, radius: 2);

      expect(hits, hasLength(1));
      expect(hits.single.trigger, isTrue);
      expect(hits.single.object!.userData, 'boost');
    });

    test('the rays and line of sight ignore triggers', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 50, trigger: true));

      expect(
        scene.raycastGround(
          SpriteStackPoint.zero,
          const ui.Offset(1, 0),
          maxDistance: 200,
        ),
        isNull,
      );
      expect(
        scene.raycast(
          const SpriteStackPoint(0, 0, 10),
          const SpriteStackPoint(1, 0, 0),
          maxDistance: 200,
        ),
        isNull,
      );
      expect(
        scene.hasLineOfSight(
          const SpriteStackPoint(0, 0, 10),
          const SpriteStackPoint(100, 0, 10),
        ),
        isTrue,
      );
    });

    test('stepHeight never hides a trigger, because it is meant to be crossed',
        () {
      final scene = SpriteStackScene()
        ..objects.add(prop(x: 0, height: 2, trigger: true));

      expect(
        scene.collisionsAt(SpriteStackPoint.zero, radius: 2, stepHeight: 10),
        hasLength(1),
      );
    });

    test('stepHeight still hides a short wall', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 0, height: 2));

      expect(
        scene.collisionsAt(SpriteStackPoint.zero, radius: 2, stepHeight: 10),
        isEmpty,
      );
    });

    test('a normal collider still blocks, as before', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 50));

      final result = scene.move(
        SpriteStackPoint.zero,
        delta: const ui.Offset(100, 0),
        radius: 4,
      );

      expect(result.collided, isTrue);
      expect(result.position.x, lessThan(100));
    });

    test('collisionBodies leaves triggers out unless asked', () {
      final scene = SpriteStackScene()
        ..objects.addAll([prop(x: 0, trigger: true), prop(x: 200)]);

      expect(scene.collisionBodies(), hasLength(1));
      expect(
        scene.collisionBodies(includeTriggers: true),
        hasLength(2),
      );
    });

    test('the tracker reports entered and exited for a trigger', () {
      final scene = SpriteStackScene();
      final pad = prop(x: 0, trigger: true);
      scene.objects.add(pad);
      final tracker = SpriteStackCollisionTracker();

      final inside = tracker.updateAt(scene, SpriteStackPoint.zero, radius: 1);
      expect(inside.entered, contains(pad));
      expect(inside.stayed, isEmpty);

      final still = tracker.updateAt(scene, SpriteStackPoint.zero, radius: 1);
      expect(still.stayed, contains(pad));

      final away =
          tracker.updateAt(scene, const SpriteStackPoint(500, 0, 0), radius: 1);
      expect(away.exited, contains(pad));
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
