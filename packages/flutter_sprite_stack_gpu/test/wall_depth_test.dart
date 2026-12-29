import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('GPU bands put the outer wall in front of the counter', () async {
    const material = SpriteStackMaterial(front: Color(0xFFAA7744));
    final wall = await SpriteStack.box(
        width: 186, depth: 7, height: 57, material: material);
    final counter = await SpriteStack.box(
        width: 68, depth: 24, height: 24, material: material);
    final atlas = await SpriteStackAtlas.pack([wall, counter]);
    addTearDown(() {
      atlas.dispose();
      wall.dispose();
      counter.dispose();
    });
    final scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
          yaw: 4,
          pitch: .65,
          distance: 1800,
          target: const SpriteStackPoint(0, 0, 24)),
      objects: [
        SpriteStackSceneObject(
            stack: wall, position: const SpriteStackPoint(0, 67, 0)),
        SpriteStackSceneObject(
            stack: counter, position: const SpriteStackPoint(-42, 34, 0)),
      ],
    );
    final batch = SliceQuadBatch(atlas);
    GpuSceneBatch(atlas).addScene(scene, const Size(480, 300), batch);
    final wallRect = atlas.sliceRect(wall, slice: 0);
    final counterRect = atlas.sliceRect(counter, slice: 0);
    bool belongsTo(int vertex, Rect rect) {
      final u =
          batch.vertices[vertex * kSpriteStackVertexFloats + 6] * atlas.width;
      final v =
          batch.vertices[vertex * kSpriteStackVertexFloats + 7] * atlas.height;
      return u >= rect.left - .01 &&
          u <= rect.right + .01 &&
          v >= rect.top - .01 &&
          v <= rect.bottom + .01;
    }

    expect(belongsTo(0, counterRect), isTrue);
    expect(belongsTo(counter.sliceCount * 6, wallRect), isTrue);
  });

  test('GPU draws a supported prop after its counter at an oblique angle',
      () async {
    const material = SpriteStackMaterial(front: Color(0xFFAA7744));
    final counter = await SpriteStack.box(
        width: 68, depth: 24, height: 24, material: material);
    final machine = await SpriteStack.box(
        width: 23, depth: 16, height: 18, material: material);
    final atlas = await SpriteStackAtlas.pack([counter, machine]);
    addTearDown(() {
      atlas.dispose();
      counter.dispose();
      machine.dispose();
    });
    final scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
          yaw: 76 * math.pi / 180,
          pitch: .65,
          distance: 1800,
          target: const SpriteStackPoint(0, 0, 24)),
      objects: [
        SpriteStackSceneObject(stack: counter),
        SpriteStackSceneObject(
            stack: machine, position: const SpriteStackPoint(-20, 0, 24)),
      ],
    );
    final batch = SliceQuadBatch(atlas);
    GpuSceneBatch(atlas).addScene(scene, const Size(480, 300), batch);
    final counterRects = [
      for (var i = 0; i < counter.sliceCount; i++)
        atlas.sliceRect(counter, slice: i)
    ];
    final machineRects = [
      for (var i = 0; i < machine.sliceCount; i++)
        atlas.sliceRect(machine, slice: i)
    ];
    var lastCounter = -1, firstMachine = -1;
    for (var v = 0; v < batch.vertexCount; v += 6) {
      final uv = Offset(
          batch.vertices[v * kSpriteStackVertexFloats + 6] * atlas.width,
          batch.vertices[v * kSpriteStackVertexFloats + 7] * atlas.height);
      if (counterRects.any((r) => r.contains(uv))) lastCounter = v;
      if (firstMachine < 0 && machineRects.any((r) => r.contains(uv))) {
        firstMachine = v;
      }
    }
    expect(lastCounter, greaterThanOrEqualTo(0));
    expect(firstMachine, greaterThan(lastCounter));
  });
}
