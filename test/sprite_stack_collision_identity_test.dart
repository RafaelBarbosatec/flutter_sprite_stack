import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Offset;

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
    required double y,
    double size = 20,
    double? height,
    Object? userData,
  }) {
    return SpriteStackSceneObject(
      stack: stack,
      position: SpriteStackPoint(x, y, 0),
      userData: userData,
      collider: SpriteStackCollider(
        size: ui.Size(size, size),
        height: height,
      ),
    );
  }

  group('collision identity', () {
    test('collisionBodyOf carries the object it came from', () {
      final scene = SpriteStackScene();
      final house = prop(x: 0, y: 0, userData: 'house');
      scene.objects.add(house);

      final body = scene.collisionBodyOf(house);

      expect(body, isNotNull);
      expect(identical(body!.object, house), isTrue);
      expect(body.object!.userData, 'house');
    });

    test('collisionBodies tags every body with its own prop', () {
      final scene = SpriteStackScene();
      final a = prop(x: 0, y: 0);
      final b = prop(x: 100, y: 0);
      scene.objects.addAll([a, b]);

      final bodies = scene.collisionBodies();

      expect(bodies.length, 2);
      expect(identical(bodies[0].object, a), isTrue);
      expect(identical(bodies[1].object, b), isTrue);
    });

    test('ignore removes exactly one prop, by identity', () {
      final scene = SpriteStackScene();
      final a = prop(x: 0, y: 0);
      final b = prop(x: 100, y: 0);
      scene.objects.addAll([a, b]);

      final bodies = scene.collisionBodies(ignore: a);

      expect(bodies.length, 1);
      expect(identical(bodies.single.object, b), isTrue);
    });

    test('two props with identical fields stay distinct', () {
      final scene = SpriteStackScene();
      // Same position, size and height: only identity tells them apart.
      final first = prop(x: 0, y: 0);
      final second = prop(x: 0, y: 0);
      scene.objects.addAll([first, second]);

      final bodies = scene.collisionsAt(const SpriteStackPoint(0, 0, 0));

      expect(bodies.length, 2);
      expect(identical(bodies[0].object, first), isTrue);
      expect(identical(bodies[1].object, second), isTrue);
    });
  });

  group('collisionsAt', () {
    test('returns every prop the circle touches', () {
      final scene = SpriteStackScene();
      final a = prop(x: 0, y: 0); // -10..10
      final b = prop(x: 8, y: 0); // -2..18, overlaps a
      final far = prop(x: 200, y: 0);
      scene.objects.addAll([a, b, far]);

      final bodies = scene.collisionsAt(const SpriteStackPoint(0, 0, 0));

      expect(bodies.map((body) => body.object), [a, b]);
    });

    test('radius grows the contact without moving the query point', () {
      final scene = SpriteStackScene();
      final a = prop(x: 0, y: 0); // -10..10
      final b = prop(x: 40, y: 0); // 30..50
      scene.objects.addAll([a, b]);

      // 12 units from a's face and 8 from b's.
      const point = SpriteStackPoint(22, 0, 0);
      expect(scene.collisionsAt(point), isEmpty);

      final wide = scene.collisionsAt(point, radius: 9);
      expect(wide.map((body) => body.object), [b]);
    });

    test('stepHeight skips bodies that move() would walk over', () {
      final scene = SpriteStackScene();
      final curb = prop(x: 0, y: 0, height: 4);
      final wall = prop(x: 100, y: 0, height: 40);
      scene.objects.addAll([curb, wall]);

      final flat = scene.collisionsAt(
        const SpriteStackPoint(0, 0, 0),
        stepHeight: 6,
      );
      expect(flat, isEmpty);

      final tall = scene.collisionsAt(const SpriteStackPoint(100, 0, 0));
      expect(tall.map((body) => body.object), [wall]);
    });

    test('agrees with blocks()', () {
      final scene = SpriteStackScene();
      final a = prop(x: 0, y: 0);
      scene.objects.add(a);

      const inside = SpriteStackPoint(0, 0, 0);
      const outside = SpriteStackPoint(500, 0, 0);

      expect(scene.blocks(inside), isTrue);
      expect(scene.collisionsAt(inside), isNotEmpty);
      expect(scene.blocks(outside), isFalse);
      expect(scene.collisionsAt(outside), isEmpty);
    });
  });

  group('move reports the prop it hit', () {
    test('hits carry the object and firstHit is the nearest contact', () {
      final scene = SpriteStackScene();
      final wall = prop(x: 0, y: 0, size: 40); // -20..20
      scene.objects.add(wall);

      final result = scene.move(
        const SpriteStackPoint(-60, 0, 0),
        delta: const Offset(50, 0),
        radius: 6,
      );

      expect(result.collided, isTrue);
      expect(result.hits, isNotEmpty);
      expect(result.hitObjects, [wall]);
      expect(identical(result.firstHit, wall), isTrue);
      // The character stopped before the wall's face, not inside it.
      expect(result.position.x, lessThan(-20));
    });

    test('a free move reports no object', () {
      final scene = SpriteStackScene();
      scene.objects.add(prop(x: 400, y: 0));

      final result = scene.move(
        const SpriteStackPoint(0, 0, 0),
        delta: const Offset(10, 0),
        radius: 6,
      );

      expect(result.collided, isFalse);
      expect(result.hitObjects, isEmpty);
      expect(result.firstHit, isNull);
    });
  });

  group('SpriteStackCollisionTracker', () {
    test('reports enter, stay and exit across updates', () {
      final scene = SpriteStackScene();
      final house = prop(x: 0, y: 0, size: 40);
      scene.objects.add(house);

      final tracker = SpriteStackCollisionTracker();
      const inside = SpriteStackPoint(0, 0, 0);
      const outside = SpriteStackPoint(200, 0, 0);

      final entering = tracker.updateAt(scene, inside);
      expect(entering.entered, [house]);
      expect(entering.stayed, isEmpty);
      expect(entering.exited, isEmpty);
      expect(entering.started, isTrue);

      final staying = tracker.updateAt(scene, inside);
      expect(staying.entered, isEmpty);
      expect(staying.stayed, [house]);
      expect(staying.started, isFalse);
      expect(staying.collided, isTrue);

      final leaving = tracker.updateAt(scene, outside);
      expect(leaving.entered, isEmpty);
      expect(leaving.exited, [house]);
      expect(leaving.collided, isFalse);
      expect(leaving.ended, isTrue);

      final stillGone = tracker.updateAt(scene, outside);
      expect(stillGone.isEmpty, isTrue);
    });

    test('a prop touched twice in the same update is reported once', () {
      final scene = SpriteStackScene();
      final house = prop(x: 0, y: 0, size: 40);
      scene.objects.add(house);
      final tracker = SpriteStackCollisionTracker();

      // Two bodies for the same prop, as a swept move can produce.
      final first = scene.collisionBodyOf(house)!;
      final second = scene.collisionBodyOf(house)!;
      final report = tracker.update([first, second]);

      expect(report.entered, [house]);
      expect(tracker.touching.length, 1);
    });

    test('bodies without an object are ignored', () {
      final tracker = SpriteStackCollisionTracker();

      final report = tracker.update(const [
        SpriteStackCollisionBody(
          center: Offset.zero,
          halfWidth: 10,
          halfDepth: 10,
        ),
      ]);

      expect(report.isEmpty, isTrue);
      expect(tracker.collided, isFalse);
    });

    test('reset makes the next contact a new enter', () {
      final scene = SpriteStackScene();
      final house = prop(x: 0, y: 0, size: 40);
      scene.objects.add(house);
      final tracker = SpriteStackCollisionTracker();
      const inside = SpriteStackPoint(0, 0, 0);

      tracker.updateAt(scene, inside);
      tracker.reset();
      final report = tracker.updateAt(scene, inside);

      expect(report.entered, [house]);
      expect(report.stayed, isEmpty);
    });

    test('updateMove turns a blocked move into an enter event', () {
      final scene = SpriteStackScene();
      final wall = prop(x: 0, y: 0, size: 40);
      scene.objects.add(wall);
      final tracker = SpriteStackCollisionTracker();

      final move = scene.move(
        const SpriteStackPoint(-60, 0, 0),
        delta: const Offset(50, 0),
        radius: 6,
      );
      final report = tracker.updateMove(move);

      expect(report.entered, [wall]);
      expect(tracker.touching, {wall});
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
  final stack = SpriteStack.fromImage(image, sliceCount: 1);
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
