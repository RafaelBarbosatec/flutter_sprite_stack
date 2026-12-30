import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'footprint_atlas.dart';
import 'gpu_backdrop_batch.dart';
import 'slice_quad_builder.dart';
import 'scene_depth_projection.dart';
import 'solid_quad_batch.dart';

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
    this.particles = 0,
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

  /// Particles written, pixel and stack kinds together (`0` without a
  /// [SpriteStackScene.particles] system).
  final int particles;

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
        particles: particles,
      );

  @override
  String toString() => 'drawn $drawn, culled $culled, '
      'behind $behindCamera, too small $tooSmall, '
      'slices $slicesDrawn/$slicesTotal, ink $outlined props/$inkQuads quads, '
      'shadow $shadowed props, cut $cutouts, '
      'ground $groundCells cells + $groundTextured textured quads + '
      '$groundPatches patches + $groundLines lines'
      '${sky ? ', sky' : ''}'
      '${particles > 0 ? ', $particles particles' : ''}';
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
/// the scene's stacks in it. Where the light throws it is the prop's
/// `shadowOffset`, falling back to the scene's (art pixels, the core's own
/// rule), handed to the quad builder as `shadowOffset`.
///
/// The per-prop effects the core scene owns — `scene.cutout`, `object.cut`,
/// `object.motion` / `object.time` and `object.roll` / `object.rollPivot` —
/// are forwarded to the same quad builders, so the GPU scene cuts, sways and
/// tilts exactly like the CPU one. A prop with a `SpriteStackGroup`
/// ([SpriteStackSceneObject.group]) goes through [SliceQuadBatch.addGroup],
/// [SliceQuadBatch.addGroupInk] and [SliceQuadBatch.addGroupFootprint]: the
/// parent and its children share one outline and one
/// union shadow, and the group's projected bounds are what the culling, the
/// picking and the cutout window see.
///
/// Particles (`scene.particles`, the core `SpriteStackParticleSystem`) are
/// projected with the same camera maths as the core painter and placed in the
/// same painter order: a pixel particle is one solid quad written to the
/// `particles` batch (the renderer draws that stream after the bodies and the
/// depth test hides the ones a prop stands in front of), a stack particle is a
/// tiny prop written into the body stream between the props it sits between,
/// its fade-out the core's slice dissolve ([SliceCut]).
///
/// One caveat follows from the two pipelines: pixel particles and stack
/// particles cannot interleave *with each other* (a pixel particle always
/// blends over a stack particle at the same depth). Props are unaffected —
/// both kinds are depth-tested against them.
class GpuSceneBatch {
  GpuSceneBatch(this.atlas, {this.footprints});

  /// The atlas every stack in the scene must be packed in.
  final SpriteStackAtlas atlas;

  /// Masks for the ground shadows. With none, no shadow is emitted.
  final SpriteStackFootprintAtlas? footprints;

  /// Paired body and ink ranges. Disjoint consecutive objects share a mask.
  final outlineRanges =
      <({int bodyStart, int bodyEnd, int inkStart, int inkEnd})>[];

  /// Outline and shadow slots for the flat renderer's painter bands.
  /// Scene slices use geometric depth instead.
  static const double inkBandFraction = 0.1;
  static const double shadowBandFraction = 0.04;

  /// Projects [scene] for a viewport of [size] and appends one quad set per
  /// visible prop to [batch].
  ///
  /// Draws use the core scene's bounds-aware back-to-front ordering. Each
  /// slice carries a camera-space depth plane for the GPU depth test.
  ///
  /// Pass [ink] to also get the outline quads of the props that draw one
  /// (`scene.drawOutlines`, `object.outline` and `scene.outlineMinimumPixels`,
  /// exactly as the core scene decides it). [ink] is a second batch drawn in a
  /// pass after [batch], with its own pipeline.
  GpuSceneStats addScene(
    SpriteStackScene scene,
    Size size,
    SliceQuadBatch batch, {
    SliceQuadBatch? ink,
    SliceQuadBatch? shadows,
    SolidQuadBatch? particles,
  }) {
    outlineRanges.clear();
    final maskBounds = <Rect>[];
    final drawables = <_SceneDraw>[];
    var behindCamera = 0;
    var culled = 0;
    var tooSmall = 0;
    var slicesDrawn = 0;
    var slicesTotal = 0;

    final minPixels = scene.minimumProjectedPixels;
    final shadowFloor = scene.shadowMinimumPixels;
    final footprintAtlas = footprints;
    var propsDrawn = 0;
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
      propsDrawn++;
      // A ground-anchored shadow of a lifted prop is its own entry, sorted by
      // the depth of the ground point exactly like the core scene's — so a
      // nearer prop still covers it however high the body flies.
      if (shadows != null &&
          footprintAtlas != null &&
          _castsGroundShadow(object) &&
          _wantsShadow(
            scene,
            object,
            projection,
            shadowFloor,
            footprintAtlas,
          )) {
        final ground = scene.projectGroundShadow(object, size);
        if (ground != null) {
          drawables.add(
            _SceneDraw(index, object, ground, step, groundShadow: true),
          );
        }
      }
    }

    // Keep painter order for depth ties and translucent effects.
    drawables.sort((a, b) {
      final byDepth = b.projection.depth.compareTo(a.projection.depth);
      if (byDepth != 0) return byDepth;
      if (a.index != b.index) return a.index.compareTo(b.index);
      // Same prop: the ground shadow is the farther of the two.
      if (a.groundShadow != b.groundShadow) return a.groundShadow ? -1 : 1;
      return 0;
    });
    sortSpriteStackDepth(
      drawables,
      eye: scene.camera.eye,
      objectOf: (entry) => entry.object,
      projectionOf: (entry) => entry.projection,
      groundShadowOf: (entry) => entry.groundShadow,
    );

    final count = drawables.length;
    final stride = count == 0 ? 0.0 : 0.96 / count;
    final camera = scene.camera;
    final depthProjection = SceneDepthProjection(
      basis: camera.basis,
      viewport: size,
      focalLength: scene.zoom * camera.distance,
      near: camera.near,
    );
    // One camera-space range for every prop. Bounds include slice height and
    // group children so depth remains comparable across all submitted quads.
    var nearDepth = double.infinity, farDepth = camera.near + 1;
    for (final draw in drawables) {
      final object = draw.object;
      final stack = object.stack;
      var radius = stack.sliceWidth +
          stack.sliceHeight +
          stack.sliceCount * object.spacing.abs();
      final group = object.group;
      if (group != null) {
        for (final child in group.children) {
          radius += child.offset.distance +
              child.elevation.abs() * object.spacing.abs() +
              child.scale.abs() *
                  (child.stack.sliceWidth +
                      child.stack.sliceHeight +
                      child.stack.sliceCount * object.spacing.abs());
        }
      }
      radius = (radius * object.scale.abs() + 4) * 2;
      nearDepth = math.min(nearDepth, draw.projection.depth - radius);
      farDepth = math.max(farDepth, draw.projection.depth + radius);
    }
    final projected = _projectParticles(scene, size);
    for (final particle in projected) {
      final radius = particle.stack == null
          ? 1.0
          : (particle.stack!.sliceWidth +
                      particle.stack!.sliceHeight +
                      particle.stack!.sliceCount) *
                  particle.size *
                  2 +
              4;
      nearDepth = math.min(nearDepth, particle.depth - radius);
      farDepth = math.max(farDepth, particle.depth + radius);
    }
    nearDepth =
        math.max(camera.near, nearDepth.isFinite ? nearDepth : camera.near);
    farDepth = math.max(nearDepth + 1, farDepth);
    final inverseNear = 1 / nearDepth, inverseFar = 1 / farDepth;
    var particleCount = 0;
    final stackParticles = <_ParticleDraw>[];
    if (projected.isNotEmpty) {
      // Far to near, exactly like the props, and each one gets a depth just
      // under the prop it is behind: `sliceStep`-free `bandFor` below.
      projected.sort((a, b) => b.depth.compareTo(a.depth));
      for (final particle in projected) {
        particle.band = 0.02 +
            0.96 *
                ((1 / particle.depth - inverseFar) /
                    (inverseNear - inverseFar));
        particleCount++;
        if (particle.stack != null) {
          stackParticles.add(particle);
        } else if (particles != null) {
          _emitPixelParticle(particles, particle);
        }
      }
    }
    var stackCursor = 0;
    var outlined = 0;
    var inkQuads = 0;
    var shadowed = 0;
    var cutouts = 0;
    // The cutout window, resolved once: the renderer binds the same window to
    // the shader, and the quads of the props it cuts carry the flag.
    final cutout = scene.cutout;
    final window = cutout?.resolve(scene, size);

    for (var i = 0; i < count; i++) {
      // Stack particles that sit behind this prop go into the body stream
      // before it, the same place the core painter flushes them.
      while (stackCursor < stackParticles.length &&
          stackParticles[stackCursor].depth >= drawables[i].projection.depth) {
        _emitStackParticle(batch, stackParticles[stackCursor], camera,
            depthProjection, inverseNear, inverseFar);
        stackCursor++;
      }
      final draw = drawables[i];
      final object = draw.object;
      final projection = draw.projection;
      final bandLow = kGpuPropDepthLow + i * stride;
      final bodyLow = bandLow + stride * inkBandFraction;
      final bodyHigh = bandLow + stride;
      // The ground shadow of a lifted prop: one footprint quad, at the ground
      // point, in its own band. The core scene never cuts it and draws it with
      // the ground's pitch, so the quad carries no cutout flag. Its footprint
      // lies on z = 0, so the depth plane is the ground one.
      if (draw.groundShadow) {
        final shadowBatch = shadows!;
        shadowBatch.setSceneDepth(
          depthProjection,
          baseZ: 0,
          zScale: 0,
          inverseNear: inverseNear,
          inverseFar: inverseFar,
        );
        _emitGroundShadow(
          shadowBatch,
          object,
          projection,
          0.01,
          scene,
          footprintAtlas!,
        );
        shadowBatch.setSceneDepth(null);
        shadowed++;
        continue;
      }
      // The core scene's cut condition: a prop nearer than the subject whose
      // projected bounds touch the window, never the subject itself.
      final cut = window != null &&
          !identical(object, cutout!.subject) &&
          projection.depth <= window.depth + 1e-3 &&
          window.touches(projection.bounds);
      if (cut) cutouts++;

      if (shadows != null &&
          footprintAtlas != null &&
          !_castsGroundShadow(object) &&
          _wantsShadow(
            scene,
            object,
            projection,
            shadowFloor,
            footprintAtlas,
          )) {
        // Where the light throws this prop's shadow, art pixels: the prop's
        // own offset wins over the scene's, exactly like the core scene.
        final shadowOffset = object.shadowOffset ?? scene.shadowOffset;
        final group = object.group;
        // A prop-anchored footprint travels with the prop, so its plane is the
        // one at the prop's own height (`zScale` zero: a footprint is flat).
        shadows.setSceneDepth(
          depthProjection,
          baseZ: object.position.z,
          zScale: 0,
          inverseNear: inverseNear,
          inverseFar: inverseFar,
        );
        if (group == null) {
          shadows.addFootprint(
            object.stack,
            position: projection.position,
            uvRect: footprintAtlas.uvRectFor(object.stack, frame: object.frame),
            color: object.shadowColor,
            depth: 0.01,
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
            shadowOffset: shadowOffset,
          );
        } else {
          shadows.addGroupFootprint(
            group,
            position: projection.position,
            footprints: footprintAtlas,
            color: object.shadowColor,
            depth: 0.01,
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
            shadowOffset: shadowOffset,
          );
        }
        shadows.setSceneDepth(null);
        shadowed++;
      }

      // `shadow: only` draws the shadow and nothing else, like the core.
      if (object.shadow == SpriteStackShadowMode.only) continue;

      // Body and ink use the same geometric depth. The ink is biased
      // behind its surface by a small amount to avoid self-occlusion.
      batch.setSceneDepth(depthProjection,
          baseZ: object.position.z,
          zScale: object.scale * object.spacing,
          inverseNear: inverseNear,
          inverseFar: inverseFar);
      ink?.setSceneDepth(depthProjection,
          baseZ: object.position.z,
          zScale: object.scale * object.spacing,
          inverseNear: inverseNear,
          inverseFar: inverseFar,
          bias: -0.00001);
      final bodyStart = batch.vertexCount;
      final inkStart = ink?.vertexCount ?? 0;
      final wantsInk = ink != null && _wantsOutline(scene, object, projection);
      if (wantsInk) {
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
      if (wantsInk &&
          ink.vertexCount > inkStart &&
          batch.vertexCount > bodyStart) {
        // Preserve submission order. A gap could include a particle or an
        // unoutlined body, which must never contribute to this mask.
        final bodyRect = instanceBounds(batch, bodyStart);
        final inkRect = instanceBounds(ink, inkStart);
        final rect = bodyRect == null || inkRect == null
            ? null
            : bodyRect.expandToInclude(inkRect);
        final previous = outlineRanges.lastOrNull;
        final merge = previous != null &&
            previous.bodyEnd == bodyStart &&
            previous.inkEnd == inkStart &&
            rect != null &&
            maskBounds.isNotEmpty &&
            maskBounds.length < 32 &&
            !maskBounds.any(rect.overlaps);
        if (merge) {
          outlineRanges.removeLast();
        } else {
          maskBounds.clear();
        }
        if (rect != null) maskBounds.add(rect);
        outlineRanges.add((
          bodyStart: merge ? previous.bodyStart : bodyStart,
          bodyEnd: batch.vertexCount,
          inkStart: merge ? previous.inkStart : inkStart,
          inkEnd: ink.vertexCount
        ));
      }
      batch.setSceneDepth(null);
      ink?.setSceneDepth(null);
    }

    while (stackCursor < stackParticles.length) {
      _emitStackParticle(batch, stackParticles[stackCursor], camera,
          depthProjection, inverseNear, inverseFar);
      stackCursor++;
    }

    return GpuSceneStats(
      drawn: propsDrawn,
      culled: culled,
      behindCamera: behindCamera,
      tooSmall: tooSmall,
      slicesDrawn: slicesDrawn,
      slicesTotal: slicesTotal,
      outlined: outlined,
      inkQuads: inkQuads,
      shadowed: shadowed,
      cutouts: cutouts,
      particles: particleCount,
    );
  }

  /// Writes a pixel particle as one quad: a square of `size * scale` target
  /// pixels around the projected point, snapped to whole pixels and
  /// axis-aligned unless it spins — the core painter's rule.
  void _emitPixelParticle(SolidQuadBatch batch, _ParticleDraw particle) {
    final pixels = math.max(1.0, particle.size * particle.scale);
    if (particle.angle == 0) {
      final w = pixels.roundToDouble();
      batch.addRect(
        Rect.fromLTWH(
          (particle.x - w / 2).roundToDouble(),
          (particle.y - w / 2).roundToDouble(),
          w,
          w,
        ),
        particle.color,
        depth: particle.band,
      );
      return;
    }
    final half = pixels / 2;
    final cos = math.cos(particle.angle);
    final sin = math.sin(particle.angle);
    Offset corner(double lx, double ly) => Offset(
        particle.x + lx * cos - ly * sin, particle.y + lx * sin + ly * cos);
    batch.addQuad(
      corner(-half, -half),
      corner(half, -half),
      corner(half, half),
      corner(-half, half),
      particle.color,
      depth: particle.band,
    );
  }

  /// Writes a stack particle into [batch] as a tiny prop: camera yaw plus the
  /// particle's own spin, the particle's size as the art scale, and its
  /// fade-out as the core's slice dissolve.
  void _emitStackParticle(
    SliceQuadBatch batch,
    _ParticleDraw particle,
    SpriteStackCamera camera,
    SceneDepthProjection projection,
    double inverseNear,
    double inverseFar,
  ) {
    final stack = particle.stack;
    if (stack == null) return;
    final sliceCount = stack.sliceCount;
    if (sliceCount == 0) return;
    SliceCut? cut;
    final fadeOut = particle.fadeOut;
    if (fadeOut > 0 && particle.progress > 1 - fadeOut) {
      final remaining = ((1 - particle.progress) / fadeOut).clamp(0.0, 1.0);
      cut = SliceCut(top: sliceCount * remaining);
    }
    batch.setSceneDepth(projection,
        baseZ: particle.worldZ,
        zScale: particle.size,
        inverseNear: inverseNear,
        inverseFar: inverseFar);
    batch.addStack(
      stack,
      position: Offset(particle.x, particle.y),
      yaw: camera.yaw + math.pi + particle.angle,
      pitch: camera.pitch,
      scale: particle.scale * particle.size,
      frame: particle.frame,
      pixelSnap: true,
      anchor: SpriteStackAnchor.footprintCentre,
      depthLow: particle.band,
      depthHigh: particle.band + particle.bandWidth,
      cut: cut,
    );
    batch.setSceneDepth(null);
  }

  /// Projects the scene's particles the way the core scene does: same camera
  /// basis, same depth, same scale, same 64 px cull slack. Returns them
  /// unsorted — the caller sorts and places them among the props.
  List<_ParticleDraw> _projectParticles(SpriteStackScene scene, Size size) {
    final system = scene.particles;
    final out = <_ParticleDraw>[];
    if (system == null || system.count == 0 || size.isEmpty) return out;
    final camera = scene.camera;
    final basis = camera.basis;
    final eye = basis.eye;
    final forward = basis.forward;
    final right = basis.right;
    final up = basis.up;
    final zoom = scene.zoom;
    final halfWidth = size.width / 2;
    final halfHeight = size.height / 2;
    for (var i = 0; i < system.count; i++) {
      final particle = system.particleAt(i);
      final position = particle.position;
      final rx = position.x - eye.x;
      final ry = position.y - eye.y;
      final rz = position.z - eye.z;
      final depth = rx * forward.x + ry * forward.y + rz * forward.z;
      if (depth < camera.near) continue;
      final scale = zoom * camera.distance / depth;
      final sx =
          halfWidth + (rx * right.x + ry * right.y + rz * right.z) * scale;
      final sy = halfHeight - (rx * up.x + ry * up.y + rz * up.z) * scale;
      if (sx < -64 ||
          sy < -64 ||
          sx > size.width + 64 ||
          sy > size.height + 64) {
        continue;
      }
      out.add(_ParticleDraw(
        x: sx,
        y: sy,
        scale: scale,
        depth: depth,
        worldZ: position.z,
        size: particle.size,
        color: particle.color,
        angle: particle.angle,
        stack: particle.stack,
        frame: particle.frame,
        fadeOut: particle.fadeOut,
        progress: particle.progress,
      ));
    }
    return out;
  }

  /// Whether [object]'s shadow stays on the ground instead of travelling with
  /// its body — the core scene's `_castsGroundShadow`.
  static bool _castsGroundShadow(SpriteStackSceneObject object) =>
      object.shadowAnchor == SpriteStackShadowAnchor.ground &&
      object.position.z != 0;

  /// Emits the ground shadow of a lifted, ground-anchored prop: one footprint
  /// quad at [projection] (the ground point, `projectGroundShadow`'s scale
  /// already carries `shadowHeightSpread`), with `shadowColor`'s alpha divided
  /// by the same factor — the core's `_paintGroundShadow` rule. No roll, no
  /// cut and no motion: the core does not pass those to the shadow either.
  void _emitGroundShadow(
    SliceQuadBatch targets,
    SpriteStackSceneObject object,
    SpriteStackSceneProjection projection,
    double depth,
    SpriteStackScene scene,
    SpriteStackFootprintAtlas footprintAtlas,
  ) {
    final spread = object.shadowHeightSpread;
    final z = object.position.z.abs();
    final factor = spread <= 0 || z <= 0 ? 1.0 : 1.0 + z * spread;
    final base = object.shadowColor;
    final color = factor <= 1
        ? base
        : base.withValues(alpha: (base.a / factor).clamp(0.0, 1.0));
    final shadowOffset = object.shadowOffset ?? scene.shadowOffset;
    final group = object.group;
    if (group == null) {
      targets.addFootprint(
        object.stack,
        position: projection.position,
        uvRect: footprintAtlas.uvRectFor(object.stack, frame: object.frame),
        color: color,
        depth: depth,
        yaw: projection.yaw,
        pitch: projection.pitch,
        scale: projection.scale,
        spacing: object.spacing,
        frame: object.frame,
        pixelSnap: object.pixelSnap,
        anchor: SpriteStackAnchor.footprintCentre,
        shadowOffset: shadowOffset,
      );
    } else {
      targets.addGroupFootprint(
        group,
        position: projection.position,
        footprints: footprintAtlas,
        color: color,
        depth: depth,
        yaw: projection.yaw,
        pitch: projection.pitch,
        scale: projection.scale,
        spacing: object.spacing,
        frame: object.frame,
        pixelSnap: object.pixelSnap,
        anchor: SpriteStackAnchor.footprintCentre,
        shadowOffset: shadowOffset,
      );
    }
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
    if (!scene.drawShadows || object.shadow == SpriteStackShadowMode.none) {
      return false;
    }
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

/// One particle of a scene, projected for the frame and parked at a depth
/// band between the props.
class _ParticleDraw {
  _ParticleDraw({
    required this.x,
    required this.y,
    required this.scale,
    required this.depth,
    required this.worldZ,
    required this.size,
    required this.color,
    required this.angle,
    required this.stack,
    required this.frame,
    required this.fadeOut,
    required this.progress,
  });

  final double x;
  final double y;

  /// Target pixels per world unit at [depth].
  final double scale;

  /// Camera-space depth, the key both streams are sorted by.
  final double depth;
  final double worldZ;

  /// Art pixels (pixel kind) or art scale (stack kind).
  final double size;

  /// Colour with the fade envelope already in its alpha (pixel kind).
  final Color color;

  /// Screen-space spin (pixel kind) or yaw offset (stack kind).
  final double angle;

  /// The stack drawn, or `null` for a pixel particle.
  final SpriteStack? stack;
  final int frame;
  final double fadeOut;
  final double progress;

  /// Depth buffer value: just under the prop this particle is behind.
  double band = 0;

  /// Height of the band a stack particle's slices spread across.
  double bandWidth = 0;
}

class _SceneDraw {
  const _SceneDraw(
    this.index,
    this.object,
    this.projection,
    this.step, {
    this.groundShadow = false,
  });

  final int index;
  final SpriteStackSceneObject object;
  final SpriteStackSceneProjection projection;
  final int step;

  /// True for the extra entry a `shadowAnchor: ground` prop adds for its
  /// shadow: only the footprint quad is drawn, at the ground point.
  final bool groundShadow;
}
