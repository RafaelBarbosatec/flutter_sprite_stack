import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'gpu_backdrop_batch.dart';
import 'slice_quad_builder.dart';

/// Counters for one [GpuSceneBatch.addScene] call, the same shape as the core
/// `SpriteStackSceneStats` so a game can log both renderers with one HUD.
class GpuSceneStats {
  const GpuSceneStats({
    this.drawn = 0,
    this.culled = 0,
    this.behindCamera = 0,
    this.tooSmall = 0,
    this.slicesDrawn = 0,
    this.slicesTotal = 0,
    this.groundCells = 0,
    this.groundLines = 0,
    this.sky = false,
  });

  /// Props written into the vertex stream.
  final int drawn;

  /// Props outside the viewport.
  final int culled;

  /// Props behind the camera's near plane.
  final int behindCamera;

  /// Props drawn smaller than `minimumProjectedPixels` on both axes.
  final int tooSmall;

  /// Cross-sections written (after the slice LOD).
  final int slicesDrawn;

  /// Cross-sections the drawn props have before the LOD.
  final int slicesTotal;

  /// Ground cells the backdrop pass wrote.
  final int groundCells;

  /// Ground grid-line segments the backdrop pass wrote.
  final int groundLines;

  /// Whether the backdrop pass painted a sky gradient (or flat background).
  final bool sky;

  /// Share of the slices the LOD dropped, `0..1`.
  double get sliceLodSaving =>
      slicesTotal == 0 ? 0 : 1 - slicesDrawn / slicesTotal;

  /// The same frame stats with the backdrop counters filled in from
  /// [backdrop].
  GpuSceneStats withBackdrop(GpuBackdropStats backdrop) => GpuSceneStats(
        drawn: drawn,
        culled: culled,
        behindCamera: behindCamera,
        tooSmall: tooSmall,
        slicesDrawn: slicesDrawn,
        slicesTotal: slicesTotal,
        groundCells: backdrop.cells,
        groundLines: backdrop.lines,
        sky: backdrop.sky,
      );

  @override
  String toString() => 'drawn $drawn, culled $culled, '
      'behind $behindCamera, too small $tooSmall, '
      'slices $slicesDrawn/$slicesTotal, '
      'ground $groundCells cells + $groundLines lines'
      '${sky ? ', sky' : ''}';
}

/// Projects a core [SpriteStackScene] into a [SliceQuadBatch] for the GPU.
///
/// The projection, the culling and the slice LOD are the core scene's own:
/// [SpriteStackScene.projectObject] gives the screen position, the projected
/// scale, the yaw, the pitch and the bounds of every prop, and the thresholds
/// ([SpriteStackScene.minimumProjectedPixels], [SpriteStackScene.sliceLod],
/// [SpriteStackScene.sliceLodPixels], [SpriteStackSceneObject.sliceStep]) are
/// read straight from it. So a scene looks the same in both renderers, picking
/// keeps working through [SpriteStackScene.objectAt], and a GPU frame is only
/// a different way to paint what the core scene already decided.
///
/// The sky, the background and the ground grid are painted by
/// [GpuBackdropBatch] before the props, in the same render pass.
///
/// What it does not do yet: outline, shadow, cutout, roll, cut (dither) and
/// motion (sway). Those props are still drawn, just without those passes.
class GpuSceneBatch {
  GpuSceneBatch(this.atlas);

  /// The atlas every stack in the scene must be packed in.
  final SpriteStackAtlas atlas;

  /// Projects [scene] for a viewport of [size] and appends one quad set per
  /// visible prop to [batch].
  ///
  /// Draws are sorted back to front by camera depth and each one gets a depth
  /// band from that order, so the depth buffer resolves overlapping props the
  /// same way the core scene's painter order does.
  GpuSceneStats addScene(
    SpriteStackScene scene,
    Size size,
    SliceQuadBatch batch,
  ) {
    final drawables = <_SceneDraw>[];
    var behindCamera = 0;
    var culled = 0;
    var tooSmall = 0;
    var slicesDrawn = 0;
    var slicesTotal = 0;

    final minPixels = scene.minimumProjectedPixels;
    for (var index = 0; index < scene.objects.length; index++) {
      final object = scene.objects[index];
      final projection = scene.projectObject(object, size);
      if (projection == null) {
        behindCamera++;
        continue;
      }
      if (!projection.isVisibleIn(size)) {
        culled++;
        continue;
      }
      if (minPixels > 0 &&
          projection.bounds.width < minPixels &&
          projection.bounds.height < minPixels) {
        tooSmall++;
        continue;
      }
      final step = object.sliceStep ?? autoSliceStep(scene, object, projection);
      final count = object.stack.sliceCount;
      slicesTotal += count;
      slicesDrawn += drawnSliceCount(count, step);
      drawables.add(_SceneDraw(index, object, projection, step));
    }

    // Furthest first: the GPU draws in submission order and the depth band
    // grows with the index, so a nearer prop always wins the depth test.
    drawables.sort((a, b) {
      final byDepth = b.projection.depth.compareTo(a.projection.depth);
      return byDepth != 0 ? byDepth : a.index.compareTo(b.index);
    });

    final count = drawables.length;
    for (var i = 0; i < count; i++) {
      final draw = drawables[i];
      final object = draw.object;
      final projection = draw.projection;
      batch.addStack(
        object.stack,
        position: projection.position,
        yaw: projection.yaw,
        pitch: projection.pitch,
        scale: projection.scale,
        spacing: object.spacing,
        frame: object.frame,
        sliceStep: draw.step,
        pixelSnap: object.pixelSnap,
        anchor: SpriteStackAnchor.footprintCentre,
        depthLow: kGpuPropDepthLow + (i / count) * 0.96,
        depthHigh: kGpuPropDepthLow + ((i + 1) / count) * 0.96,
      );
    }

    return GpuSceneStats(
      drawn: count,
      culled: culled,
      behindCamera: behindCamera,
      tooSmall: tooSmall,
      slicesDrawn: slicesDrawn,
      slicesTotal: slicesTotal,
    );
  }

  /// Slice decimation for [object] at [projection], mirroring the core scene:
  /// drawn slices stay at most [SpriteStackScene.sliceLodPixels] apart.
  int autoSliceStep(
    SpriteStackScene scene,
    SpriteStackSceneObject object,
    SpriteStackSceneProjection projection,
  ) {
    if (!scene.sliceLod) return 1;
    final gap = object.spacing * projection.scale;
    if (gap <= 0) return 1;
    final step = (scene.sliceLodPixels / gap).floor();
    return step < 1 ? 1 : step;
  }

  /// How many slices `sliceStep: step` draws out of [sliceCount]: every
  /// `step`th one, plus the top slice when the stride does not land on it.
  static int drawnSliceCount(int sliceCount, int step) {
    if (step <= 1) return sliceCount;
    if (sliceCount <= 0) return 0;
    final multiples = (sliceCount - 1) ~/ step + 1;
    return (sliceCount - 1) % step == 0 ? multiples : multiples + 1;
  }
}

class _SceneDraw {
  const _SceneDraw(this.index, this.object, this.projection, this.step);

  final int index;
  final SpriteStackSceneObject object;
  final SpriteStackSceneProjection projection;
  final int step;
}
