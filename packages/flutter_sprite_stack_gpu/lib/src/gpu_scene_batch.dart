import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'footprint_atlas.dart';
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
    this.outlined = 0,
    this.inkQuads = 0,
    this.shadowed = 0,
    this.cutouts = 0,
    this.groundCells = 0,
    this.groundTextured = 0,
    this.groundPatches = 0,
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

  /// Props that got an outline pass.
  final int outlined;

  /// Outline quads written: one per drawn cross-section of an outlined prop.
  /// The renderer draws the ink stream four times (one per shift direction),
  /// so each of these quads is painted four times by the GPU.
  final int inkQuads;

  /// Props that got a ground-shadow quad.
  final int shadowed;

  /// Props the scene's cutout window cut in this frame.
  final int cutouts;

  /// Ground cells the backdrop pass wrote.
  final int groundCells;

  /// Quads of the perspective ground texture the backdrop pass wrote (zero
  /// unless the scene's ground is in `SpriteStackGroundTextureMode.perspective`).
  final int groundTextured;

  /// Ground patches the backdrop pass wrote (`renderScene(ground: ...)`).
  final int groundPatches;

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
        outlined: outlined,
        inkQuads: inkQuads,
        shadowed: shadowed,
        cutouts: cutouts,
        groundCells: backdrop.cells,
        groundTextured: backdrop.textured,
        groundPatches: backdrop.patches,
        groundLines: backdrop.lines,
        sky: backdrop.sky,
      );

  @override
  String toString() => 'drawn $drawn, culled $culled, '
      'behind $behindCamera, too small $tooSmall, '
      'slices $slicesDrawn/$slicesTotal, ink $outlined props/$inkQuads quads, '
      'shadow $shadowed props, cut $cutouts, '
      'ground $groundCells cells + $groundTextured textured quads + '
      '$groundPatches patches + $groundLines lines'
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
/// The outline of a prop is the core rasteriser's four-connected ring: one
/// quad per slice in the `ink` batch, carrying the shift in its `shift`
/// attribute (see [SliceQuadBatch.addInk]); the renderer draws that stream four
/// times, once per shift direction, and the vertex shader applies it.
///
/// The ground shadow is the stack's footprint mask — the union of every
/// slice's alpha — drawn as one flat, masked quad under the prop (see
/// [SliceQuadBatch.addFootprint]); it needs a [SpriteStackFootprintAtlas] with
/// the scene's stacks in it.
///
/// The per-prop effects the core scene owns — `scene.cutout`, `object.cut`,
/// `object.motion` / `object.time` and `object.roll` / `object.rollPivot` —
/// are forwarded to the same quad builders, so the GPU scene cuts, sways and
/// tilts exactly like the CPU one. A prop with a `SpriteStackGroup`
/// ([SpriteStackSceneObject.group]) goes through [SliceQuadBatch.addGroup],
/// [SliceQuadBatch.addGroupInk] and [SliceQuadBatch.addGroupFootprint]: the
/// parent and its children are merged into one depth band, one outline and one
/// union shadow, and the group's projected bounds are what the culling, the
/// picking and the cutout window see.
class GpuSceneBatch {
  GpuSceneBatch(this.atlas, {this.footprints});

  /// The atlas every stack in the scene must be packed in.
  final SpriteStackAtlas atlas;

  /// Masks for the ground shadows. With none, no shadow is emitted.
  final SpriteStackFootprintAtlas? footprints;

  /// Share of a prop's depth band reserved for its outline, under the body:
  /// the ink quads sit in the middle of this slot, the body slices above it.
  ///
  /// Reserving it on every prop keeps the bands stable frame to frame and
  /// leaves ink of a nearer prop above the body of a farther one, which is the
  /// painter order the CPU scene gives the ring.
  static const double inkBandFraction = 0.1;

  /// Share of a prop's depth band reserved for its ground shadow, under the
  /// outline slot: the shadow quad sits in the middle of this slot.
  static const double shadowBandFraction = 0.04;

  /// Projects [scene] for a viewport of [size] and appends one quad set per
  /// visible prop to [batch].
  ///
  /// Draws are sorted back to front by camera depth and each one gets a depth
  /// band from that order, so the depth buffer resolves overlapping props the
  /// same way the core scene's painter order does.
  ///
  /// Pass [ink] to also get the outline quads of the props that draw one
  /// (`scene.drawOutlines`, `object.outline` and `scene.outlineMinimumPixels`,
  /// exactly as the core scene decides it). [ink] is a second batch drawn in a
  /// pass before [batch], with its own pipeline.
  GpuSceneStats addScene(
    SpriteStackScene scene,
    Size size,
    SliceQuadBatch batch, {
    SliceQuadBatch? ink,
    SliceQuadBatch? shadows,
  }) {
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
      final group = object.group;
      if (group == null) {
        final count = object.stack.sliceCount;
        slicesTotal += count;
        slicesDrawn += drawnSliceCount(count, step, cut: object.cut);
      } else {
        slicesTotal += _groupSliceCount(group);
        slicesDrawn += _groupDrawnSliceCount(group, step, cut: object.cut);
      }
      drawables.add(_SceneDraw(index, object, projection, step));
    }

    // Furthest first: the GPU draws in submission order and the depth band
    // grows with the index, so a nearer prop always wins the depth test.
    drawables.sort((a, b) {
      final byDepth = b.projection.depth.compareTo(a.projection.depth);
      return byDepth != 0 ? byDepth : a.index.compareTo(b.index);
    });

    final count = drawables.length;
    final stride = count == 0 ? 0.0 : 0.96 / count;
    var outlined = 0;
    var inkQuads = 0;
    var shadowed = 0;
    var cutouts = 0;
    final shadowFloor = scene.shadowMinimumPixels;
    final footprintAtlas = footprints;
    // The cutout window, resolved once: the renderer binds the same window to
    // the shader, and the quads of the props it cuts carry the flag.
    final cutout = scene.cutout;
    final window = cutout?.resolve(scene, size);

    for (var i = 0; i < count; i++) {
      final draw = drawables[i];
      final object = draw.object;
      final projection = draw.projection;
      final bandLow = kGpuPropDepthLow + i * stride;
      final bodyLow = bandLow + stride * inkBandFraction;
      final bodyHigh = bandLow + stride;
      // The core scene's cut condition: a prop nearer than the subject whose
      // projected bounds touch the window, never the subject itself.
      final cut = window != null &&
          !identical(object, cutout!.subject) &&
          projection.depth <= window.depth + 1e-3 &&
          window.touches(projection.bounds);
      if (cut) cutouts++;

      if (shadows != null &&
          footprintAtlas != null &&
          _wantsShadow(
            scene,
            object,
            projection,
            shadowFloor,
            footprintAtlas,
          )) {
        final group = object.group;
        if (group == null) {
          shadows.addFootprint(
            object.stack,
            position: projection.position,
            uvRect: footprintAtlas.uvRectFor(object.stack, frame: object.frame),
            color: object.shadowColor,
            depth: bandLow + stride * shadowBandFraction * 0.5,
            yaw: projection.yaw,
            pitch: projection.pitch,
            scale: projection.scale,
            spacing: object.spacing,
            frame: object.frame,
            pixelSnap: object.pixelSnap,
            anchor: SpriteStackAnchor.footprintCentre,
            roll: object.roll,
            rollPivot: object.rollPivot,
            cutout: cut,
          );
        } else {
          shadows.addGroupFootprint(
            group,
            position: projection.position,
            footprints: footprintAtlas,
            color: object.shadowColor,
            depth: bandLow + stride * shadowBandFraction * 0.5,
            yaw: projection.yaw,
            pitch: projection.pitch,
            scale: projection.scale,
            spacing: object.spacing,
            frame: object.frame,
            pixelSnap: object.pixelSnap,
            anchor: SpriteStackAnchor.footprintCentre,
            roll: object.roll,
            rollPivot: object.rollPivot,
            cutout: cut,
          );
        }
        shadowed++;
      }

      if (ink != null && _wantsOutline(scene, object, projection)) {
        final group = object.group;
        if (group == null) {
          ink.addInk(
            object.stack,
            position: projection.position,
            color: object.outlineColor,
            depth: bandLow + stride * inkBandFraction * 0.5,
            shift: projection.scale,
            yaw: projection.yaw,
            pitch: projection.pitch,
            scale: projection.scale,
            spacing: object.spacing,
            frame: object.frame,
            sliceStep: draw.step,
            pixelSnap: object.pixelSnap,
            anchor: SpriteStackAnchor.footprintCentre,
            motion: object.motion,
            time: object.time,
            cut: object.cut,
            roll: object.roll,
            rollPivot: object.rollPivot,
            cutout: cut,
          );
          inkQuads += inkedSliceCount(object.stack.sliceCount, draw.step,
              cut: object.cut);
        } else {
          ink.addGroupInk(
            group,
            position: projection.position,
            color: object.outlineColor,
            depth: bandLow + stride * inkBandFraction * 0.5,
            shift: projection.scale,
            yaw: projection.yaw,
            pitch: projection.pitch,
            scale: projection.scale,
            spacing: object.spacing,
            frame: object.frame,
            sliceStep: draw.step,
            pixelSnap: object.pixelSnap,
            anchor: SpriteStackAnchor.footprintCentre,
            motion: object.motion,
            time: object.time,
            cut: object.cut,
            roll: object.roll,
            rollPivot: object.rollPivot,
            cutout: cut,
          );
          inkQuads += _groupInkedSliceCount(group, draw.step, cut: object.cut);
        }
        outlined++;
      }

      final group = object.group;
      if (group == null) {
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
          depthLow: bodyLow,
          depthHigh: bodyHigh,
          motion: object.motion,
          time: object.time,
          cut: object.cut,
          roll: object.roll,
          rollPivot: object.rollPivot,
          cutout: cut,
        );
      } else {
        batch.addGroup(
          group,
          position: projection.position,
          yaw: projection.yaw,
          pitch: projection.pitch,
          scale: projection.scale,
          spacing: object.spacing,
          frame: object.frame,
          sliceStep: draw.step,
          pixelSnap: object.pixelSnap,
          anchor: SpriteStackAnchor.footprintCentre,
          depthLow: bodyLow,
          depthHigh: bodyHigh,
          motion: object.motion,
          time: object.time,
          cut: object.cut,
          roll: object.roll,
          rollPivot: object.rollPivot,
          cutout: cut,
        );
      }
    }

    return GpuSceneStats(
      drawn: count,
      culled: culled,
      behindCamera: behindCamera,
      tooSmall: tooSmall,
      slicesDrawn: slicesDrawn,
      slicesTotal: slicesTotal,
      outlined: outlined,
      inkQuads: inkQuads,
      shadowed: shadowed,
      cutouts: cutouts,
    );
  }

  /// Whether [object] draws its ground shadow, mirroring the core scene's
  /// check: the scene and prop flags, a footprint in the mask atlas, and the
  /// `shadowMinimumPixels` size floor. A grouped prop needs its group in the
  /// atlas (`SpriteStackFootprintAtlas.pack(groups: ...)`).
  bool _wantsShadow(
    SpriteStackScene scene,
    SpriteStackSceneObject object,
    SpriteStackSceneProjection projection,
    double floor,
    SpriteStackFootprintAtlas footprints,
  ) {
    if (!scene.drawShadows || !object.shadow) return false;
    final group = object.group;
    if (group == null) {
      if (!footprints.contains(object.stack)) return false;
    } else if (!footprints.containsGroup(group)) {
      return false;
    }
    if (floor <= 0) return true;
    return !(projection.bounds.width < floor &&
        projection.bounds.height < floor);
  }

  /// Whether [object] draws its outline at this size, mirroring the core
  /// scene's tier check.
  bool _wantsOutline(
    SpriteStackScene scene,
    SpriteStackSceneObject object,
    SpriteStackSceneProjection projection,
  ) {
    if (!scene.drawOutlines || !object.outline) return false;
    final floor = scene.outlineMinimumPixels;
    if (floor <= 0) return true;
    return !(projection.bounds.width < floor &&
        projection.bounds.height < floor);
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
  /// With a [cut], the slices it hides entirely are not counted.
  static int drawnSliceCount(int sliceCount, int step, {SliceCut? cut}) =>
      _sliceCountFor(sliceCount, step, cut, false);

  /// Slices the outline pass inks: the drawn ones the cut does not dissolve
  /// (a partially visible slice has no ring of its own).
  static int inkedSliceCount(int sliceCount, int step, {SliceCut? cut}) =>
      _sliceCountFor(sliceCount, step, cut, true);

  /// Cross-sections a group has before the slice LOD: the parent's plus every
  /// visible child's.
  static int _groupSliceCount(SpriteStackGroup group) {
    var total = group.stack.sliceCount;
    for (final child in group.children) {
      if (child.visible) total += child.stack.sliceCount;
    }
    return total;
  }

  /// Cross-sections a group draws with [step]: the stride and the [cut] apply
  /// to the parent only, as in [SliceQuadBatch.addGroup].
  static int _groupDrawnSliceCount(
    SpriteStackGroup group,
    int step, {
    SliceCut? cut,
  }) {
    var total = drawnSliceCount(group.stack.sliceCount, step, cut: cut);
    for (final child in group.children) {
      if (child.visible) total += child.stack.sliceCount;
    }
    return total;
  }

  /// Cross-sections the outline pass inks for a group: the parent's inked
  /// slices plus every visible child's (a child's slices are always whole).
  static int _groupInkedSliceCount(
    SpriteStackGroup group,
    int step, {
    SliceCut? cut,
  }) {
    var total = inkedSliceCount(group.stack.sliceCount, step, cut: cut);
    for (final child in group.children) {
      if (child.visible) total += child.stack.sliceCount;
    }
    return total;
  }

  static int _sliceCountFor(
    int sliceCount,
    int step,
    SliceCut? cut,
    bool fullOnly,
  ) {
    if (sliceCount <= 0) return 0;
    if (cut == null && step <= 1) return sliceCount;
    var count = 0;
    for (var z = 0; z < sliceCount; z++) {
      if (step > 1 && z % step != 0 && z != sliceCount - 1) continue;
      if (cut != null) {
        final visibility = cut.visibilityAt(z);
        if (fullOnly ? visibility < 1 : visibility <= 0) continue;
      }
      count++;
    }
    return count;
  }
}

class _SceneDraw {
  const _SceneDraw(this.index, this.object, this.projection, this.step);

  final int index;
  final SpriteStackSceneObject object;
  final SpriteStackSceneProjection projection;
  final int step;
}
