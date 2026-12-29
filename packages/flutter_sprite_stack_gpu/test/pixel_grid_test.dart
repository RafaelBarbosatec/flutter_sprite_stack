import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('art grid maps zoomed shallow slices to integer core samples', () async {
    final stack = await SpriteStack.box(
      width: 23,
      depth: 16,
      height: 18,
      material: const SpriteStackMaterial(front: Color(0xFFAA7744)),
    );
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    const yaw = .7;
    const scale = 2.5;
    const position = Offset(160, 155);
    for (final pitch in [0.0, .08, .25, .65]) {
      final batch = SliceQuadBatch(atlas, pixelArt: true)
        ..addStack(stack,
            position: position, yaw: yaw, pitch: pitch, scale: scale);
      final v = batch.vertices;
      final squash = math.max(SpriteStack.squashFor(pitch), .1);
      final gx = v[20], gy = v[21], gs = v[22];
      expect(gs, closeTo(scale, 1e-6));
      expect(gx, closeTo(position.dx, 1e-6));
      expect(
          gy,
          closeTo(
              (position.dy - stack.sliceHeight * squash * scale / 2)
                  .roundToDouble(),
              1e-6));
      final sx = gx + 2 * gs, sy = gy - 3 * gs;
      final u = v[6] + v[12] * (sx - v[4]) + v[14] * (sy - v[5]);
      final t = v[7] + v[13] * (sx - v[4]) + v[15] * (sy - v[5]);
      final dx = (sx - gx) / scale, dy = (sy - gy) / (scale * squash);
      final source = atlas.sliceRect(stack, slice: 0);
      expect(
          u * atlas.width,
          closeTo(
              source.left +
                  dx * math.cos(yaw) +
                  dy * math.sin(yaw) +
                  stack.sliceWidth / 2 +
                  .001,
              .002));
      expect(
          t * atlas.height,
          closeTo(
              source.top -
                  dx * math.sin(yaw) +
                  dy * math.cos(yaw) +
                  stack.sliceHeight / 2 +
                  .001,
              .002));
    }
    final continuous = SliceQuadBatch(atlas, pixelArt: true)
      ..addStack(stack, position: position, pixelSnap: false);
    expect(continuous.vertices[22], 0);
  });
}
