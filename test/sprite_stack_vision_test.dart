import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SpriteStack stack;

  setUpAll(() async {
    stack = await _solidStack(0xFFFF00FF);
  });

  tearDownAll(() {
    stack.dispose();
  });

  SpriteStackSceneObject prop({
    required double x,
    double y = 0,
    double size = 20,
    double height = 50,
    double yaw = 0,
    Object? userData,
  }) {
    return SpriteStackSceneObject(
      stack: stack,
      position: SpriteStackPoint(x, y, 0),
      yaw: yaw,
      userData: userData,
      collider: SpriteStackCollider(
        size: ui.Size(size, size),
        height: height,
      ),
    );
  }

  group('SpriteStackCollisionBody.rayDistance3D', () {
    const box = SpriteStackCollisionBody(
      center: ui.Offset.zero,
      halfWidth: 10,
      halfDepth: 10,
      height: 40,
    );

    test('a level ray at chest height enters the near face', () {
      final distance = box.rayDistance3D(
        const SpriteStackPoint(-100, 0, 20),
        const SpriteStackPoint(1, 0, 0),
      );

      expect(distance, closeTo(90, 1e-9));
    });

    test('a ray above the box passes over it', () {
      expect(
        box.rayDistance3D(
          const SpriteStackPoint(-100, 0, 41),
          const SpriteStackPoint(1, 0, 0),
        ),
        isNull,
      );
    });

    test('a ray below the ground plane misses', () {
      expect(
        box.rayDistance3D(
          const SpriteStackPoint(-100, 0, -1),
          const SpriteStackPoint(1, 0, 0),
        ),
        isNull,
      );
    });

    test('a ray that starts inside returns zero', () {
      expect(
        box.rayDistance3D(
          const SpriteStackPoint(0, 0, 20),
          const SpriteStackPoint(1, 0, 0),
        ),
        0,
      );
    });

    test('a downward ray stops on the top face', () {
      final distance = box.rayDistance3D(
        const SpriteStackPoint(0, 0, 100),
        const SpriteStackPoint(0, 0, -1),
      );

      expect(distance, closeTo(60, 1e-9));
    });

    test('the height is honoured with the body rotated', () {
      const rotated = SpriteStackCollisionBody(
        center: ui.Offset.zero,
        halfWidth: 10,
        halfDepth: 10,
        yaw: 1.5707963267948966, // pi / 2
        height: 40,
      );

      expect(
        rotated.rayDistance3D(
          const SpriteStackPoint(0, -100, 20),
          const SpriteStackPoint(0, 1, 0),
        ),
        closeTo(90, 1e-9),
      );
    });

    test('maxDistance caps the reach', () {
      expect(
        box.rayDistance3D(
          const SpriteStackPoint(-100, 0, 20),
          const SpriteStackPoint(1, 0, 0),
          maxDistance: 80,
        ),
        isNull,
      );
      expect(
        box.rayDistance3D(
          const SpriteStackPoint(-100, 0, 20),
          const SpriteStackPoint(1, 0, 0),
          maxDistance: 90,
        ),
        closeTo(90, 1e-9),
      );
    });

    test('an unlimited height blocks every elevation', () {
      const tall = SpriteStackCollisionBody(
        center: ui.Offset.zero,
        halfWidth: 10,
        halfDepth: 10,
      );

      expect(
        tall.rayDistance3D(
          const SpriteStackPoint(-100, 0, 5000),
          const SpriteStackPoint(1, 0, 0),
        ),
        closeTo(90, 1e-9),
      );
    });
  });

  group('SpriteStackScene.raycast', () {
    test('returns the nearest body with its height on the point', () {
      final scene = SpriteStackScene()
        ..objects.addAll([prop(x: 100), prop(x: 300)]);

      final hit = scene.raycast(
        const SpriteStackPoint(0, 0, 25),
        const SpriteStackPoint(1, 0, 0),
      );

      expect(hit, isNotNull);
      expect(hit!.distance, closeTo(90, 1e-9));
      expect(hit.point.z, closeTo(25, 1e-9));
      expect(identical(hit.object, scene.objects.first), isTrue);
    });

    test('same shot above the props finds nothing', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 100));

      expect(
        scene.raycast(
          const SpriteStackPoint(0, 0, 60),
          const SpriteStackPoint(1, 0, 0),
        ),
        isNull,
      );
    });

    test('ignore skips the caster, ignoreAll skips several', () {
      final scene = SpriteStackScene();
      final near = prop(x: 100);
      final far = prop(x: 300);
      scene.objects.addAll([near, far]);

      final pastNear = scene.raycast(
        const SpriteStackPoint(0, 0, 25),
        const SpriteStackPoint(1, 0, 0),
        ignore: near,
      );
      expect(pastNear!.distance, closeTo(290, 1e-9));

      final pastBoth = scene.raycast(
        const SpriteStackPoint(0, 0, 25),
        const SpriteStackPoint(1, 0, 0),
        ignoreAll: [near, far],
      );
      expect(pastBoth, isNull);
    });

    test('ignoreAll matches by identity, not by geometry', () {
      final scene = SpriteStackScene();
      final twinA = prop(x: 100, userData: 'a');
      final twinB = prop(x: 100, userData: 'b');
      scene.objects.addAll([twinA, twinB]);

      final hit = scene.raycast(
        const SpriteStackPoint(0, 0, 25),
        const SpriteStackPoint(1, 0, 0),
        ignoreAll: [twinA],
      );

      expect(hit, isNotNull);
      expect(hit!.object!.userData, 'b');
    });

    test('stepHeight leaves out what the character walks over', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 100, height: 15));

      expect(
        scene.raycast(
          const SpriteStackPoint(0, 0, 10),
          const SpriteStackPoint(1, 0, 0),
          stepHeight: 15,
        ),
        isNull,
      );
    });

    test('a zero direction is a miss', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 100));

      expect(
        scene.raycast(
          const SpriteStackPoint(0, 0, 25),
          SpriteStackPoint.zero,
        ),
        isNull,
      );
    });
  });

  group('SpriteStackScene.hasLineOfSight', () {
    const eye = SpriteStackPoint(-100, 0, 25);

    test('an empty scene is clear', () {
      expect(
        SpriteStackScene()
            .hasLineOfSight(eye, const SpriteStackPoint(100, 0, 25)),
        isTrue,
      );
    });

    test('a body in the way breaks the line', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 0, height: 50));

      expect(
        scene.hasLineOfSight(eye, const SpriteStackPoint(100, 0, 25)),
        isFalse,
      );
    });

    test('a high eye sees over a low wall', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 0, height: 30));

      expect(
        scene.hasLineOfSight(
          const SpriteStackPoint(-100, 0, 50),
          const SpriteStackPoint(100, 0, 50),
        ),
        isTrue,
      );
    });

    test('a rising line clears a wall the level one does not', () {
      final scene = SpriteStackScene()..objects.add(prop(x: 0, height: 30));

      expect(
        scene.hasLineOfSight(eye, const SpriteStackPoint(100, 0, 25)),
        isFalse,
      );
      // At x = 0 the line is already at z = 35, above the wall.
      expect(
        scene.hasLineOfSight(
          const SpriteStackPoint(-100, 0, 10),
          const SpriteStackPoint(100, 0, 60),
        ),
        isTrue,
      );
    });

    test('the observer ignores its own body', () {
      final scene = SpriteStackScene();
      final guard = prop(x: -100);
      scene.objects.add(guard);

      expect(
        scene.hasLineOfSight(
          eye,
          const SpriteStackPoint(100, 0, 25),
          ignore: guard,
        ),
        isTrue,
      );
      expect(
        scene.hasLineOfSight(eye, const SpriteStackPoint(100, 0, 25)),
        isFalse,
      );
    });

    test('the target has to be ignored too, because its body is solid', () {
      final scene = SpriteStackScene();
      final target = prop(x: 100, height: 50);
      scene.objects.add(target);

      expect(
        scene.hasLineOfSight(eye, const SpriteStackPoint(100, 0, 25)),
        isFalse,
      );
      expect(
        scene.hasLineOfSight(
          eye,
          const SpriteStackPoint(100, 0, 25),
          ignoreAll: [target],
        ),
        isTrue,
      );
    });

    test('a line to the same point is trivially clear', () {
      expect(
        SpriteStackScene().hasLineOfSight(eye, eye),
        isTrue,
      );
    });
  });

  group('SpriteStackScene.inFieldOfView', () {
    const origin = SpriteStackPoint.zero;
    const forward = SpriteStackPoint(1, 0, 0);

    test('a target straight ahead is inside', () {
      expect(
        SpriteStackScene().inFieldOfView(
          origin,
          forward,
          const SpriteStackPoint(100, 0, 0),
        ),
        isTrue,
      );
    });

    test('a target beside the cone is outside', () {
      expect(
        SpriteStackScene().inFieldOfView(
          origin,
          forward,
          const SpriteStackPoint(50, 100, 0),
        ),
        isFalse,
      );
    });

    test('maxDistance caps the range', () {
      expect(
        SpriteStackScene().inFieldOfView(
          origin,
          forward,
          const SpriteStackPoint(100, 0, 0),
          maxDistance: 50,
        ),
        isFalse,
      );
    });

    test('a cone can look up, so a flyer scans in 3D', () {
      const upForward = SpriteStackPoint(1, 0, 1);
      final scene = SpriteStackScene();

      expect(
        scene.inFieldOfView(
          origin,
          upForward,
          const SpriteStackPoint(100, 0, 100),
          halfAngle: 0.5,
        ),
        isTrue,
      );
      expect(
        scene.inFieldOfView(
          origin,
          upForward,
          const SpriteStackPoint(100, 0, 0),
          halfAngle: 0.5,
        ),
        isFalse,
      );
    });

    test('a target on the observer is inside every cone', () {
      expect(
        SpriteStackScene().inFieldOfView(origin, forward, origin),
        isTrue,
      );
    });

    test('a zero direction sees nothing', () {
      expect(
        SpriteStackScene().inFieldOfView(
          origin,
          SpriteStackPoint.zero,
          const SpriteStackPoint(100, 0, 0),
        ),
        isFalse,
      );
    });

    test('a full turn sees behind', () {
      expect(
        SpriteStackScene().inFieldOfView(
          origin,
          forward,
          const SpriteStackPoint(-100, 0, 0),
          halfAngle: 3.141592653589793,
        ),
        isTrue,
      );
    });
  });

  test('field of view and line of sight compose into aggro', () {
    final scene = SpriteStackScene();
    final guard = prop(x: 0);
    final crate = prop(x: 100, y: 0, height: 60);
    final player = prop(x: 200);
    scene.objects.addAll([guard, crate, player]);

    const eye = SpriteStackPoint(0, 0, 40);
    const body = SpriteStackPoint(200, 0, 20);

    // The player is within the cone, but the crate is in the way.
    expect(
      scene.inFieldOfView(
        eye,
        const SpriteStackPoint(1, 0, 0),
        body,
        halfAngle: 0.7,
        maxDistance: 300,
      ),
      isTrue,
    );
    expect(
      scene.hasLineOfSight(
        eye,
        body,
        ignore: guard,
        ignoreAll: [player],
      ),
      isFalse,
    );

    // Step aside and the same check passes.
    expect(
      scene.hasLineOfSight(
        const SpriteStackPoint(0, 200, 40),
        const SpriteStackPoint(200, 200, 20),
        ignore: guard,
        ignoreAll: [player],
      ),
      isTrue,
    );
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
