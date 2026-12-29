import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a long wall occludes the counter when viewed from outside', () async {
    const material = SpriteStackMaterial(front: Color(0xFFAA7744));
    final wall = await SpriteStack.box(
        width: 186, depth: 7, height: 57, material: material);
    final counter = await SpriteStack.box(
        width: 68, depth: 24, height: 24, material: material);
    addTearDown(() {
      wall.dispose();
      counter.dispose();
    });
    const size = Size(480, 300);
    final w = SpriteStackSceneObject(
        stack: wall, position: const SpriteStackPoint(0, 67, 0));
    final c = SpriteStackSceneObject(
        stack: counter, position: const SpriteStackPoint(-42, 34, 0));
    final scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
          yaw: 4,
          pitch: .65,
          distance: 1800,
          target: const SpriteStackPoint(0, 0, 24)),
      objects: [w, c],
    );
    final wp = scene.projectObject(w, size)!;
    final cp = scene.projectObject(c, size)!;
    expect(wp.bounds.overlaps(cp.bounds), isTrue);
    // The wall's centre is farther away, but its plane is between the eye
    // and the counter. The counter must be submitted first.
    expect(wp.depth, greaterThan(cp.depth));
    final entries = [(object: w, projection: wp), (object: c, projection: cp)]
      ..sort((a, b) => b.projection.depth.compareTo(a.projection.depth));
    sortSpriteStackDepth(entries,
        eye: scene.camera.eye,
        objectOf: (e) => e.object,
        projectionOf: (e) => e.projection,
        groundShadowOf: (_) => false);
    expect(entries.map((e) => e.object), [c, w]);
    expect(
        scene.objectAt(wp.bounds.intersect(cp.bounds).center, size), same(w));

    // From the inside the same wall belongs behind the counter.
    scene.camera.yaw = 0;
    final inside = [
      (object: w, projection: scene.projectObject(w, size)!),
      (object: c, projection: scene.projectObject(c, size)!),
    ]..sort((a, b) => b.projection.depth.compareTo(a.projection.depth));
    sortSpriteStackDepth(inside,
        eye: scene.camera.eye,
        objectOf: (e) => e.object,
        projectionOf: (e) => e.projection,
        groundShadowOf: (_) => false);
    expect(inside.map((e) => e.object), [w, c]);
  });

  test('rotated separated walls retain order over an orbit', () async {
    const material = SpriteStackMaterial(front: Color(0xFFAA7744));
    final wall = await SpriteStack.box(
        width: 100, depth: 4, height: 45, material: material);
    final prop = await SpriteStack.box(
        width: 10, depth: 10, height: 15, material: material);
    addTearDown(() {
      wall.dispose();
      prop.dispose();
    });
    const angle = math.pi / 4;
    final w = SpriteStackSceneObject(stack: wall, yaw: angle);
    final p = SpriteStackSceneObject(
        stack: prop, position: const SpriteStackPoint(-12, 12, 0));
    final scene = SpriteStackScene(objects: [w, p]);
    const size = Size(480, 300);
    var checked = 0;
    for (var i = 0; i < 32; i++) {
      scene.camera.yaw = i * math.pi / 16;
      final a = scene.projectObject(w, size)!;
      final b = scene.projectObject(p, size)!;
      if (!a.bounds.overlaps(b.bounds)) continue;
      final entries = [(object: w, projection: a), (object: p, projection: b)]
        ..sort((a, b) => b.projection.depth.compareTo(a.projection.depth));
      sortSpriteStackDepth(entries,
          eye: scene.camera.eye,
          objectOf: (e) => e.object,
          projectionOf: (e) => e.projection,
          groundShadowOf: (_) => false);
      final wallIsNear = (scene.camera.eye.x * -math.sin(angle) +
              scene.camera.eye.y * math.cos(angle)) <
          0;
      expect(entries.last.object, same(wallIsNear ? w : p),
          reason: 'yaw ${scene.camera.yaw}');
      checked++;
    }
    expect(checked, greaterThan(5));
  });

  test('a prop resting on a counter stays above its top at oblique angles',
      () async {
    const material = SpriteStackMaterial(front: Color(0xFFAA7744));
    final counter = await SpriteStack.box(
        width: 68, depth: 24, height: 24, material: material);
    final machine = await SpriteStack.box(
        width: 23, depth: 16, height: 18, material: material);
    addTearDown(() {
      counter.dispose();
      machine.dispose();
    });
    final c = SpriteStackSceneObject(stack: counter);
    final m = SpriteStackSceneObject(
        stack: machine, position: const SpriteStackPoint(-20, 0, 24));
    final scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
          yaw: 76 * math.pi / 180,
          pitch: .65,
          distance: 1800,
          target: const SpriteStackPoint(0, 0, 24)),
      objects: [c, m],
    );
    const size = Size(480, 300);
    final entries = [
      (object: c, projection: scene.projectObject(c, size)!),
      (object: m, projection: scene.projectObject(m, size)!),
    ]..sort((a, b) => b.projection.depth.compareTo(a.projection.depth));
    expect(entries.first.object, same(m)); // Centre depth alone is wrong.
    sortSpriteStackDepth(entries,
        eye: scene.camera.eye,
        objectOf: (e) => e.object,
        projectionOf: (e) => e.projection,
        groundShadowOf: (_) => false);
    expect(entries.last.object, same(m));
  });
}
