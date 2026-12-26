import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_test/flutter_test.dart';

/// An extruded stack is an ordinary stack, so the GPU geometry path has to
/// take it like one: the slice atlas and the footprint atlas read its
/// `rgbaPixels` and `footprintMaskFor`, which `SpriteStack.fromPixels` fills.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final camera = SpriteStackCamera.orbit(
    yaw: 0.6,
    pitch: 0.55,
    distance: 900,
  );

  test('an extruded box feeds the GPU batcher like an authored stack',
      () async {
    final stack = await SpriteStack.box(
      width: 24,
      depth: 6,
      height: 12,
      material: const SpriteStackMaterial(front: ui.Color(0xFFB07A4A)),
    );
    final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
    final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });

    expect(stack.rgbaPixels, isNotNull);
    expect(stack.footprintMaskFor(), isNotNull);
    expect(atlas.contains(stack), isTrue);
    expect(footprints.contains(stack), isTrue);

    final scene = SpriteStackScene(
      camera: camera,
      objects: [SpriteStackSceneObject(stack: stack)],
    );
    const size = ui.Size(200, 200);
    final batch = SliceQuadBatch(atlas);
    final ink = SliceQuadBatch(atlas);
    final shadows = SliceQuadBatch(atlas);
    final stats = GpuSceneBatch(atlas, footprints: footprints).addScene(
      scene,
      size,
      batch,
      ink: ink,
      shadows: shadows,
    );

    expect(stats.drawn, 1);
    expect(stats.culled, 0);
    expect(stats.slicesTotal, 12);
    expect(stats.slicesDrawn, stats.slicesTotal);
    expect(stats.outlined, 1);
    expect(stats.inkQuads, greaterThan(0));
    expect(stats.shadowed, 1);
    expect(batch.vertexCount, greaterThan(0));
    expect(ink.vertexCount, greaterThan(0));
    expect(shadows.vertexCount, greaterThan(0));

    // The footprint of a box is its plan, full width by full depth.
    expect(stack.footprintFor(), const ui.Rect.fromLTRB(0, 0, 24, 6));
  });

  test('an extruded L feeds the footprint atlas with the plan mask', () async {
    final stack = await SpriteStack.extrude(
      SpriteStackPlan.path(
        const [ui.Offset(0, 0), ui.Offset(30, 0), ui.Offset(30, 20)],
        width: 4,
      ),
      height: 8,
      material: const SpriteStackMaterial(front: ui.Color(0xFFB07A4A)),
    );
    final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
    final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });

    final scene = SpriteStackScene(
      camera: camera,
      objects: [SpriteStackSceneObject(stack: stack)],
    );
    const size = ui.Size(200, 200);
    final batch = SliceQuadBatch(atlas);
    final shadows = SliceQuadBatch(atlas);
    final stats = GpuSceneBatch(atlas, footprints: footprints).addScene(
      scene,
      size,
      batch,
      shadows: shadows,
    );

    expect(stats.drawn, 1);
    expect(stats.slicesTotal, 8);
    expect(stats.slicesDrawn, stats.slicesTotal);
    expect(stats.shadowed, 1);
    expect(footprints.contains(stack), isTrue);
    expect(
      stack.footprintFor(),
      const ui.Rect.fromLTRB(0, 0, 34, 24),
      reason: 'the stroke bounds: 30 + 2 * 2 by 20 + 2 * 2',
    );
  });
}
