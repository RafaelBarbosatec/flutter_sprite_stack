import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_sprite_stack_gpu/src/slice_quad_builder.dart'
    show instanceBatch;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GpuSceneBatch', () {
    test('projects an object with the core scene projection', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final scene = _scene([SpriteStackSceneObject(stack: stack)]);
      const size = ui.Size(200, 200);

      final batch = SliceQuadBatch(atlas);
      final stats = GpuSceneBatch(atlas).addScene(scene, size, batch);

      expect(stats.drawn, 1);
      expect(stats.culled, 0);
      expect(stats.behindCamera, 0);
      expect(stats.tooSmall, 0);
      expect(stats.slicesDrawn, 2);
      expect(stats.slicesTotal, 2);
      expect(stats.sliceLodSaving, 0);

      // The prop sits on the camera target, so it lands on the viewport centre
      // at the scene zoom (1), with the anchor shifted by the footprint centre
      // exactly as `SpriteStack.render(anchor: footprintCentre)` would.
      final projection = scene.projectObject(scene.objects.single, size)!;
      expect(projection.position.dx, closeTo(size.width / 2, 1e-6));
      expect(projection.position.dy, closeTo(size.height / 2, 1e-6));
      expect(projection.scale, closeTo(1, 1e-6));

      // One prop: it takes the whole band, whose first tenth is the outline
      // slot and the rest the body slices.
      final stride = 0.96;
      final reference = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: projection.position,
          yaw: projection.yaw,
          pitch: projection.pitch,
          scale: projection.scale,
          anchor: SpriteStackAnchor.footprintCentre,
          depthLow: kGpuPropDepthLow + stride * GpuSceneBatch.inkBandFraction,
          depthHigh: kGpuPropDepthLow + stride,
        );
      expect(batch.vertexCount, reference.vertexCount);
      for (var i = 0; i < batch.vertices.length; i++) {
        if (i % kSpriteStackVertexFloats >= 24) continue;
        expect(batch.vertices[i], closeTo(reference.vertices[i], 1e-4),
            reason: 'vertex float $i');
      }
    });

    test('the footprint anchor centres the prop on its ground point', () async {
      // A stack whose art fills only the left half of every cell: its opaque
      // footprint centre is half a cell left of the slice centre, so the
      // footprint anchor has to move the drawing.
      final stack = await _leftHalfStack();
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      // pixelSnap off so the comparison is the anchor offset itself, without
      // rounding noise.
      final bottom = SliceQuadBatch(atlas)
        ..addStack(stack,
            position: const ui.Offset(100, 100), pixelSnap: false);
      final centred = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: const ui.Offset(100, 100),
          pixelSnap: false,
          anchor: SpriteStackAnchor.footprintCentre,
        );

      expect(bottom.vertexCount, centred.vertexCount);
      expect(
        centred.vertices[4],
        closeTo(
          bottom.vertices[4] +
              stack.anchorOffset(anchor: SpriteStackAnchor.footprintCentre).dx,
          1e-4,
        ),
      );
      expect(
        centred.vertices[5],
        closeTo(
          bottom.vertices[5] +
              stack.anchorOffset(anchor: SpriteStackAnchor.footprintCentre).dy,
          1e-4,
        ),
      );
    });

    test('culls behind the camera, off screen and too small', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final basis = _camera.basis;
      // 20000 world units along the view ray: still inside the viewport, but
      // its projected bounds are a fraction of a pixel.
      final far = basis.forward * 20000;

      final scene = _scene([
        SpriteStackSceneObject(
          stack: stack,
          position: const SpriteStackPoint(0, -3000, 0),
        ),
        SpriteStackSceneObject(
          stack: stack,
          // Perpendicular to the view ray, so it is in front of the camera but
          // projects far outside the viewport.
          position: basis.right * 3000,
        ),
        SpriteStackSceneObject(stack: stack, position: far),
      ]);
      const size = ui.Size(200, 200);

      final batch = SliceQuadBatch(atlas);
      final stats = GpuSceneBatch(atlas).addScene(scene, size, batch);

      expect(stats.drawn, 0);
      expect(stats.behindCamera, 1);
      expect(stats.culled, 1);
      expect(stats.tooSmall, 1);
      expect(batch.isEmpty, isTrue);
    });

    test('slice LOD drops cross-sections the downscale would merge', () async {
      final stack = await _stack(List<int>.filled(8, 0xFFFF0000));
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      const size = ui.Size(200, 200);

      // scale 0.5 at scale 1 of the scene: slices land 0.5 px apart, so every
      // second one is enough (8 slices → 0, 2, 4, 6, 7).
      final object = SpriteStackSceneObject(stack: stack, scale: 0.5);
      final scene = _scene([object]);
      final batch = SliceQuadBatch(atlas);
      final stats = GpuSceneBatch(atlas).addScene(scene, size, batch);
      expect(stats.slicesDrawn, 5);
      expect(stats.slicesTotal, 8);
      expect(stats.sliceLodSaving, closeTo(3 / 8, 1e-9));

      // Turning the LOD off draws all eight.
      scene.sliceLod = false;
      final full =
          GpuSceneBatch(atlas).addScene(scene, size, SliceQuadBatch(atlas));
      expect(full.slicesDrawn, 8);

      // A per-object stride wins over the automatic one.
      scene.sliceLod = true;
      object.sliceStep = 3;
      final manual =
          GpuSceneBatch(atlas).addScene(scene, size, SliceQuadBatch(atlas));
      expect(manual.slicesDrawn, 4);

      expect(GpuSceneBatch.drawnSliceCount(8, 1), 8);
      expect(GpuSceneBatch.drawnSliceCount(8, 2), 5);
      expect(GpuSceneBatch.drawnSliceCount(8, 3), 4);
      expect(GpuSceneBatch.drawnSliceCount(8, 100), 2);
    });

    test('sorts far to near and bands the depth from that order', () async {
      final near = await _stack([0xFFFF0000, 0xFF00FF00]);
      final far = await _stack([0xFF0000FF]);
      final atlas = await SpriteStackAtlas.pack([near, far], padding: 0);
      addTearDown(() {
        atlas.dispose();
        near.dispose();
        far.dispose();
      });
      final basis = _camera.basis;
      // `far` sits 400 units further down the view ray: depth 500 vs 100.
      final farObject = SpriteStackSceneObject(
        stack: far,
        position: basis.forward * 400,
      );
      final nearObject = SpriteStackSceneObject(stack: near);
      // Deliberately listed near-first: the sort, not the list, sets the order.
      final scene = _scene([nearObject, farObject]);
      const size = ui.Size(200, 200);

      final batch = SliceQuadBatch(atlas);
      final stats = GpuSceneBatch(atlas).addScene(scene, size, batch);
      expect(stats.drawn, 2);

      // 1 slice (6 vertices) of `far`, then 2 slices (12 vertices) of `near`.
      expect(batch.sliceCount, 3);
      const floatPerVertex = kSpriteStackVertexFloats;
      final farDepth = batch.vertices[8];
      final nearDepth = batch.vertices[6 * floatPerVertex + 8];
      expect(farDepth, lessThan(0.5));
      expect(nearDepth, greaterThan(0.5));
      // And the far prop's band stays below the near prop's first slice.
      for (var i = 0; i < 6; i++) {
        expect(batch.vertices[i * floatPerVertex + 8], lessThan(nearDepth));
      }
    });

    test('picking keeps working through the core scene', () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(stack: stack);
      final scene = _scene([object]);
      const size = ui.Size(200, 200);

      final batch = SliceQuadBatch(atlas);
      GpuSceneBatch(atlas).addScene(scene, size, batch);
      final projection = scene.projectObject(object, size)!;

      // The same projection that placed the quads answers the tap.
      expect(scene.objectAt(projection.position, size), same(object));
    });

    test('a stack outside the atlas is rejected', () async {
      final packed = await _stack([0xFFFF0000]);
      final other = await _stack([0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([packed]);
      addTearDown(() {
        atlas.dispose();
        packed.dispose();
        other.dispose();
      });
      final scene = _scene([SpriteStackSceneObject(stack: other)]);
      expect(
        () => GpuSceneBatch(atlas)
            .addScene(scene, const ui.Size(200, 200), SliceQuadBatch(atlas)),
        throwsArgumentError,
      );
    });

    test('only disjoint contiguous outlines can share a stencil mask',
        () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack]);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final builder = GpuSceneBatch(atlas);
      for (final mode in [GpuPixelArt.off, GpuPixelArt.soft]) {
        final body = instanceBatch(atlas, mode, retain: true);
        final ink = instanceBatch(atlas, mode, retain: true);
        final camera =
            SpriteStackCamera.orbit(yaw: 0, pitch: 0.6, distance: 200);
        void draw(double x, {bool gap = false}) {
          final scene = SpriteStackScene(camera: camera, objects: [
            SpriteStackSceneObject(
                stack: stack, position: const SpriteStackPoint(-40, 0, 0)),
            if (gap) SpriteStackSceneObject(stack: stack, outline: false),
            SpriteStackSceneObject(
                stack: stack, position: SpriteStackPoint(x, 0, 0)),
          ]);
          builder.addScene(scene, const ui.Size(200, 200), body..clear(),
              ink: ink..clear());
        }

        draw(40);
        expect(builder.outlineRanges.single.bodyEnd, body.vertexCount);
        expect(builder.outlineRanges.single.inkEnd, ink.vertexCount);
        draw(-39);
        expect(builder.outlineRanges, hasLength(2));
        draw(40, gap: true);
        expect(builder.outlineRanges, hasLength(2));
      }
    });

    test('the outline is inked in the prop colour under its body', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(stack: stack);
      final scene = _scene([object]);
      const size = ui.Size(200, 200);

      final batch = SliceQuadBatch(atlas);
      final ink = SliceQuadBatch(atlas);
      final builder = GpuSceneBatch(atlas);
      final stats = builder.addScene(
        scene,
        size,
        batch,
        ink: ink,
      );

      expect(stats.outlined, 1);
      expect(builder.outlineRanges, [
        (
          bodyStart: 0,
          bodyEnd: batch.vertexCount,
          inkStart: 0,
          inkEnd: ink.vertexCount
        ),
      ]);
      // Two slices, one quad each: the four shifted copies are the pass's
      // four draws, and the shift rides in the vertex.
      expect(stats.inkQuads, 2);
      expect(ink.inkQuadCount, 2);
      expect(ink.sliceCount, 0);
      expect(batch.sliceCount, 2);

      const stride = 0.96;
      final inkDepth =
          kGpuPropDepthLow + stride * GpuSceneBatch.inkBandFraction * 0.5;
      for (var vertex = 0; vertex < ink.vertexCount; vertex++) {
        final at = vertex * kSpriteStackVertexFloats;
        expect(ink.vertices[at], closeTo(object.outlineColor.r, 1e-3));
        expect(ink.vertices[at + 1], closeTo(object.outlineColor.g, 1e-3));
        expect(ink.vertices[at + 2], closeTo(object.outlineColor.b, 1e-3));
        expect(ink.vertices[at + 3], closeTo(object.outlineColor.a, 1e-3));
        expect(ink.vertices[at + 8], closeTo(inkDepth, 1e-6));
      }

      // The ink sits under the body: every body slice is in front of it.
      for (var vertex = 0; vertex < batch.vertexCount; vertex++) {
        expect(
          batch.vertices[vertex * kSpriteStackVertexFloats + 8],
          greaterThan(inkDepth),
        );
      }

      // The quad is the body's, the shift is its last float: one art pixel of
      // the projected scale, which the vertex shader multiplies by the draw's
      // direction.
      final scale = scene.projectObject(object, size)!.scale;
      expect(ink.vertices[4], closeTo(batch.vertices[4], 1e-4));
      expect(ink.vertices[5], closeTo(batch.vertices[5], 1e-4));
      expect(ink.vertices[10], closeTo(scale, 1e-4));
      // Same source rectangle as the body slice.
      expect(ink.vertices[6], batch.vertices[6]);
      expect(ink.vertices[7], batch.vertices[7]);
    });

    test('the outline follows the scene and prop flags', () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(stack: stack);
      final scene = _scene([object]);
      const size = ui.Size(200, 200);
      final batch = GpuSceneBatch(atlas);

      // No ink batch: no outline is emitted, and the stats say so.
      final plain = batch.addScene(scene, size, SliceQuadBatch(atlas));
      expect(plain.outlined, 0);
      expect(plain.inkQuads, 0);
      expect(plain.drawn, 1);

      final ink = SliceQuadBatch(atlas);
      expect(
        batch.addScene(scene, size, SliceQuadBatch(atlas), ink: ink).outlined,
        1,
      );
      expect(ink.inkQuadCount, 1);

      // The prop turns it off.
      final offInk = SliceQuadBatch(atlas);
      object.outline = false;
      expect(
        batch
            .addScene(scene, size, SliceQuadBatch(atlas), ink: offInk)
            .outlined,
        0,
      );
      expect(offInk.isEmpty, isTrue);
      object.outline = true;

      // The scene turns it off for every prop.
      final sceneOffInk = SliceQuadBatch(atlas);
      scene.drawOutlines = false;
      expect(
        batch
            .addScene(scene, size, SliceQuadBatch(atlas), ink: sceneOffInk)
            .outlined,
        0,
      );
      expect(sceneOffInk.isEmpty, isTrue);
      scene.drawOutlines = true;

      // Below the size floor the ring is a blot, so the core skips it.
      final floorInk = SliceQuadBatch(atlas);
      scene.outlineMinimumPixels = 10000;
      expect(
        batch
            .addScene(scene, size, SliceQuadBatch(atlas), ink: floorInk)
            .outlined,
        0,
      );
      expect(floorInk.isEmpty, isTrue);
    });

    test('a nearer outline paints over the prop behind it', () async {
      final near = await _stack([0xFFFF0000, 0xFF00FF00]);
      final far = await _stack([0xFF0000FF]);
      final atlas = await SpriteStackAtlas.pack([near, far], padding: 0);
      addTearDown(() {
        atlas.dispose();
        near.dispose();
        far.dispose();
      });
      final basis = _camera.basis;
      final scene = _scene([
        SpriteStackSceneObject(stack: near),
        SpriteStackSceneObject(stack: far, position: basis.forward * 400),
      ]);
      const size = ui.Size(200, 200);

      final batch = SliceQuadBatch(atlas);
      final ink = SliceQuadBatch(atlas);
      final stats = GpuSceneBatch(atlas).addScene(
        scene,
        size,
        batch,
        ink: ink,
      );
      expect(stats.outlined, 2);
      expect(stats.inkQuads, 2 + 1);

      // Three body depths (far slice, two near slices) and two ink depths.
      List<double> depths(SliceQuadBatch source) {
        final values = <double>{};
        for (var vertex = 0; vertex < source.vertexCount; vertex++) {
          values.add(
            (source.vertices[vertex * kSpriteStackVertexFloats + 8] * 10000)
                    .round() /
                10000,
          );
        }
        return values.toList()..sort();
      }

      final bodyDepths = depths(batch);
      final inkDepths = depths(ink);
      expect(bodyDepths.length, 3);
      expect(inkDepths.length, 2);
      // far ink < far body < near ink < near body slices.
      expect(inkDepths[0], lessThan(bodyDepths[0]));
      expect(inkDepths[1], greaterThan(bodyDepths[0]));
      expect(inkDepths[1], lessThan(bodyDepths[1]));
    });

    test('the ground shadow is a footprint quad under ink and body', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(stack: stack);
      final scene = _scene([object]);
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

      expect(stats.shadowed, 1);
      expect(shadows.footprintQuadCount, 1);
      expect(shadows.sliceCount, 0);
      expect(shadows.inkQuadCount, 0);
      expect(shadows.vertexCount, 6);

      const stride = 0.96;
      const shadowDepth = 0.01;
      final inkDepth =
          kGpuPropDepthLow + stride * GpuSceneBatch.inkBandFraction * 0.5;
      for (var vertex = 0; vertex < shadows.vertexCount; vertex++) {
        final at = vertex * kSpriteStackVertexFloats;
        expect(shadows.vertices[at], closeTo(object.shadowColor.r, 1e-3));
        expect(shadows.vertices[at + 1], closeTo(object.shadowColor.g, 1e-3));
        expect(shadows.vertices[at + 2], closeTo(object.shadowColor.b, 1e-3));
        expect(shadows.vertices[at + 3], closeTo(object.shadowColor.a, 1e-3));
        expect(shadows.vertices[at + 8], closeTo(shadowDepth, 1e-6));
      }
      // shadow < ink < body, all inside the same prop band.
      expect(shadowDepth, lessThan(inkDepth));
      expect(ink.inkQuadCount, 2);
      for (var vertex = 0; vertex < batch.vertexCount; vertex++) {
        expect(
          batch.vertices[vertex * kSpriteStackVertexFloats + 8],
          greaterThan(inkDepth),
        );
      }

      // The mask quad shares the body's anchor: its centre is the slice centre
      // moved by (+2, +3) art pixels at the projected scale.
      final projection = scene.projectObject(object, size)!;
      final mask = footprints.rectFor(stack);
      expect(shadows.vertices[6], closeTo(mask.left / footprints.width, 1e-6));
      expect(shadows.vertices[7], closeTo(mask.top / footprints.height, 1e-6));
      final br = 2 * kSpriteStackVertexFloats;
      expect(shadows.vertices[br + 6],
          closeTo(mask.right / footprints.width, 1e-6));
      expect(shadows.vertices[br + 7],
          closeTo(mask.bottom / footprints.height, 1e-6));
      final scale = projection.scale;
      final centreX = (shadows.vertices[4] + shadows.vertices[br + 4]) / 2;
      final anchorX = projection.position.dx.roundToDouble();
      expect(centreX, closeTo(anchorX + kGpuShadowOffsetX * scale, 1e-4));
    });

    test('the shadow uses the same anchor as the prop body', () async {
      // Art only in the left half of the cell: the footprint anchor moves the
      // prop, and the shadow has to move with it.
      final stack = await _leftHalfStack();
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(stack: stack);
      final scene = _scene([object]);
      const size = ui.Size(200, 200);

      final shadows = SliceQuadBatch(atlas);
      GpuSceneBatch(atlas, footprints: footprints).addScene(
        scene,
        size,
        SliceQuadBatch(atlas),
        shadows: shadows,
      );

      final projection = scene.projectObject(object, size)!;
      final reference = SliceQuadBatch(atlas)
        ..addFootprint(
          stack,
          position: projection.position,
          uvRect: footprints.uvRectFor(stack),
          color: object.shadowColor,
          depth: 0.01,
          yaw: projection.yaw,
          pitch: projection.pitch,
          scale: projection.scale,
          anchor: SpriteStackAnchor.footprintCentre,
        );
      expect(shadows.vertices.length, reference.vertices.length);
      for (var i = 0; i < shadows.vertices.length; i++) {
        // The four depth-plane floats differ: the scene shadow carries the
        // footprint's plane, the reference batch is flat.
        if (i % kSpriteStackVertexFloats >= 24) continue;
        expect(shadows.vertices[i], closeTo(reference.vertices[i], 1e-4),
            reason: 'vertex float $i');
      }
    });

    test('the shadow follows scene.shadowOffset and the prop override wins',
        () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      const size = ui.Size(200, 200);

      Future<(SliceQuadBatch, double)> shadowsFor(
        SpriteStackScene scene,
        SpriteStackSceneObject object,
      ) async {
        final shadows = SliceQuadBatch(atlas);
        GpuSceneBatch(atlas, footprints: footprints).addScene(
          scene,
          size,
          SliceQuadBatch(atlas),
          shadows: shadows,
        );
        return (shadows, scene.projectObject(object, size)!.scale);
      }

      double centreX(SliceQuadBatch b) =>
          (b.vertices[4] + b.vertices[2 * kSpriteStackVertexFloats + 4]) / 2;
      double centreY(SliceQuadBatch b) =>
          (b.vertices[5] + b.vertices[2 * kSpriteStackVertexFloats + 5]) / 2;

      final plainObject = SpriteStackSceneObject(stack: stack);
      final (plain, plainScale) = await shadowsFor(
        _scene([plainObject]),
        plainObject,
      );

      // The plain shadow sits at the anchor plus the default (+2, +3) art px,
      // so the anchor itself is the plain centre minus that offset.
      final anchorX = centreX(plain) - kGpuShadowOffsetX * plainScale;
      final anchorY = centreY(plain) - kGpuShadowOffsetY * plainScale;

      // The scene's offset replaces the default and moves the shadow by
      // offset * scale screen pixels from the anchor.
      final sceneObject = SpriteStackSceneObject(stack: stack);
      final (moved, movedScale) = await shadowsFor(
        _scene([sceneObject])..shadowOffset = const ui.Offset(-4, 1),
        sceneObject,
      );
      expect(centreX(moved), closeTo(anchorX - 4 * movedScale, 1e-4));
      expect(centreY(moved), closeTo(anchorY + 1 * movedScale, 1e-4));

      // A prop's own offset beats the scene's.
      final propObject = SpriteStackSceneObject(
        stack: stack,
        shadowOffset: const ui.Offset(5, -2),
      );
      final (overridden, propScale) = await shadowsFor(
        _scene([propObject])..shadowOffset = const ui.Offset(-4, 1),
        propObject,
      );
      expect(centreX(overridden), closeTo(anchorX + 5 * propScale, 1e-4));
      expect(centreY(overridden), closeTo(anchorY - 2 * propScale, 1e-4));
    });

    test('the shadow follows the scene flags, the prop flag and the atlas',
        () async {
      final stack = await _stack([0xFFFF0000]);
      final other = await _stack([0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      final otherFootprints = SpriteStackFootprintAtlas.pack(
        [other],
        padding: 0,
      );
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
        other.dispose();
      });
      final object = SpriteStackSceneObject(stack: stack);
      const size = ui.Size(200, 200);

      final batch = GpuSceneBatch(atlas, footprints: footprints);

      // No shadow batch: nothing is emitted and the stats say so.
      final plain =
          batch.addScene(_scene([object]), size, SliceQuadBatch(atlas));
      expect(plain.shadowed, 0);

      final scene = _scene([object]);
      final shadows = SliceQuadBatch(atlas);
      expect(
          batch
              .addScene(scene, size, SliceQuadBatch(atlas), shadows: shadows)
              .shadowed,
          1);

      // The scene-wide flag.
      scene.drawShadows = false;
      expect(
          batch
              .addScene(scene, size, SliceQuadBatch(atlas),
                  shadows: SliceQuadBatch(atlas))
              .shadowed,
          0);
      scene.drawShadows = true;

      // The per-prop flag.
      object.shadow = SpriteStackShadowMode.none;
      expect(
          batch
              .addScene(scene, size, SliceQuadBatch(atlas),
                  shadows: SliceQuadBatch(atlas))
              .shadowed,
          0);
      object.shadow = SpriteStackShadowMode.cast;

      // The size floor of the detail tier.
      scene.shadowMinimumPixels = 10000;
      expect(
          batch
              .addScene(scene, size, SliceQuadBatch(atlas),
                  shadows: SliceQuadBatch(atlas))
              .shadowed,
          0);
      scene.shadowMinimumPixels = 0;

      // A mask atlas that does not hold the stack.
      final without = GpuSceneBatch(atlas, footprints: otherFootprints);
      expect(
          without
              .addScene(scene, size, SliceQuadBatch(atlas),
                  shadows: SliceQuadBatch(atlas))
              .shadowed,
          0);

      // No mask atlas at all.
      expect(
          GpuSceneBatch(atlas)
              .addScene(scene, size, SliceQuadBatch(atlas),
                  shadows: SliceQuadBatch(atlas))
              .shadowed,
          0);
    });

    test('the cutout flags the prop in front of the subject', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      const size = ui.Size(200, 200);
      final subject =
          SpriteStackSceneObject(stack: stack, position: SpriteStackPoint.zero);

      int flagged(SliceQuadBatch batch) {
        var count = 0;
        for (var vertex = 0; vertex < batch.vertexCount; vertex++) {
          if (batch.vertices[vertex * kSpriteStackVertexFloats + 9] != 0) {
            count++;
          }
        }
        return count;
      }

      // The eye sits 100 units behind the target, so -forward * 40 is 60 units
      // from the eye: nearer than the subject and on the view ray, which puts
      // its ground point in the middle of the window.
      final blocker = SpriteStackSceneObject(
        stack: stack,
        position: _camera.basis.forward * -40,
      );
      final scene = SpriteStackScene(
        camera: _camera,
        objects: [blocker],
        cutout: SpriteStackSceneCutout(subject: subject, radius: 84),
      );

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
      expect(stats.cutouts, 1);
      // The whole prop is flagged: body, outline and shadow.
      expect(batch.vertexCount, greaterThan(0));
      expect(flagged(batch), batch.vertexCount);
      expect(flagged(ink), ink.vertexCount);
      expect(flagged(shadows), shadows.vertexCount);

      // A prop behind the subject is never cut.
      final behind = SpriteStackSceneObject(
        stack: stack,
        position: _camera.basis.forward * 40,
      );
      final behindScene = SpriteStackScene(
        camera: _camera,
        objects: [behind],
        cutout: SpriteStackSceneCutout(subject: subject, radius: 84),
      );
      final behindBatch = SliceQuadBatch(atlas);
      expect(
        GpuSceneBatch(atlas).addScene(behindScene, size, behindBatch).cutouts,
        0,
      );
      expect(flagged(behindBatch), 0);

      // The subject itself is never cut, even when it sits in its own window.
      final subjectScene = SpriteStackScene(
        camera: _camera,
        objects: [subject],
        cutout: SpriteStackSceneCutout(subject: subject, radius: 84),
      );
      final subjectBatch = SliceQuadBatch(atlas);
      expect(
        GpuSceneBatch(atlas).addScene(subjectScene, size, subjectBatch).cutouts,
        0,
      );
      expect(flagged(subjectBatch), 0);

      // Disabled, the cutout resolves to nothing and flags nothing.
      scene.cutout!.enabled = false;
      final offBatch = SliceQuadBatch(atlas);
      expect(
        GpuSceneBatch(atlas).addScene(scene, size, offBatch).cutouts,
        0,
      );
      expect(flagged(offBatch), 0);

      // A window that does not reach the prop flags nothing.
      final farSubject = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(4000, 0, 0),
      );
      final missScene = SpriteStackScene(
        camera: _camera,
        objects: [blocker],
        cutout: SpriteStackSceneCutout(subject: farSubject, radius: 4),
      );
      final missBatch = SliceQuadBatch(atlas);
      expect(
        GpuSceneBatch(atlas).addScene(missScene, size, missBatch).cutouts,
        0,
      );
      expect(flagged(missBatch), 0);
    });

    test('motion, cut and roll reach the quads and the counters', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(
        stack: stack,
        motion: const StackMotion(lean: ui.Offset(2, 1)),
        cut: const SliceCut(top: 1.5),
        roll: 0.3,
        rollPivot: 0.5,
        time: 0.7,
      );
      final scene = _scene([object]);
      const size = ui.Size(200, 200);

      final batch = SliceQuadBatch(atlas);
      final ink = SliceQuadBatch(atlas);
      final stats = GpuSceneBatch(atlas).addScene(
        scene,
        size,
        batch,
        ink: ink,
      );

      // Both slices still draw (one whole, one dissolved); only the whole one
      // is inked.
      expect(stats.slicesDrawn, 2);
      expect(stats.inkQuads, 1);

      final projection = scene.projectObject(object, size)!;
      const stride = 0.96;
      final reference = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: projection.position,
          yaw: projection.yaw,
          pitch: projection.pitch,
          scale: projection.scale,
          spacing: object.spacing,
          frame: object.frame,
          anchor: SpriteStackAnchor.footprintCentre,
          depthLow: kGpuPropDepthLow + stride * GpuSceneBatch.inkBandFraction,
          depthHigh: kGpuPropDepthLow + stride,
          motion: object.motion,
          time: object.time,
          cut: object.cut,
          roll: object.roll,
          rollPivot: object.rollPivot,
        );
      expect(batch.vertices.length, reference.vertices.length);
      for (var i = 0; i < batch.vertices.length; i++) {
        if (i % kSpriteStackVertexFloats >= 24) continue;
        expect(batch.vertices[i], closeTo(reference.vertices[i], 1e-4),
            reason: 'vertex float $i');
      }

      // The counter follows the cut: with the roof down to one slice, the
      // second one is neither drawn nor counted.
      object.cut = const SliceCut(top: 1);
      final cutStats = GpuSceneBatch(atlas).addScene(
        scene,
        size,
        SliceQuadBatch(atlas),
        ink: SliceQuadBatch(atlas),
      );
      expect(cutStats.slicesDrawn, 1);
      expect(cutStats.inkQuads, 1);
    });
    test('draws a grouped prop as one merged group', () async {
      final parent = await _stack([0xFFFF0000, 0xFFFF0000]);
      final child = await _stack([0xFF0000FF, 0xFF0000FF]);
      final atlas = await SpriteStackAtlas.pack([parent, child], padding: 0);
      final group = SpriteStackGroup(
        parent,
        children: [
          SpriteStackChild(stack: child, offset: const ui.Offset(4, 0)),
        ],
      );
      final footprints = SpriteStackFootprintAtlas.pack(
        <SpriteStack>[],
        groups: [group],
        padding: 0,
      );
      addTearDown(() {
        atlas.dispose();
        parent.dispose();
        child.dispose();
      });
      final object = SpriteStackSceneObject(stack: parent, group: group);
      final scene = _scene([object]);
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

      // Parent (2) + child (2) slices: body and ink count both, shadow is one
      // union quad.
      expect(stats.drawn, 1);
      expect(stats.slicesTotal, 4);
      expect(stats.slicesDrawn, 4);
      expect(stats.outlined, 1);
      expect(stats.inkQuads, 4);
      expect(stats.shadowed, 1);
      expect(batch.sliceCount, 4);
      expect(batch.vertexCount, 24);
      expect(ink.inkQuadCount, 4);
      expect(ink.vertexCount, 24);
      expect(shadows.footprintQuadCount, 1);
      expect(shadows.vertexCount, 6);

      // Same geometry as calling the group builders directly with the core
      // projection, and the ink quads carry the projected scale as the shift.
      final projection = scene.projectObject(object, size)!;
      const stride = 0.96;
      final reference = SliceQuadBatch(atlas)
        ..addGroup(
          group,
          position: projection.position,
          yaw: projection.yaw,
          pitch: projection.pitch,
          scale: projection.scale,
          spacing: object.spacing,
          frame: object.frame,
          pixelSnap: object.pixelSnap,
          anchor: SpriteStackAnchor.footprintCentre,
          depthLow: kGpuPropDepthLow + stride * GpuSceneBatch.inkBandFraction,
          depthHigh: kGpuPropDepthLow + stride,
        );
      expect(batch.vertices.length, reference.vertices.length);
      for (var i = 0; i < batch.vertices.length; i++) {
        if (i % kSpriteStackVertexFloats >= 24) continue;
        expect(batch.vertices[i], closeTo(reference.vertices[i], 1e-4),
            reason: 'vertex float $i');
      }
      for (var vertex = 0; vertex < ink.vertexCount; vertex++) {
        expect(
          ink.vertices[vertex * kSpriteStackVertexFloats + 10],
          closeTo(projection.scale, 1e-6),
        );
      }
    });

    test('a pixel particle is one solid quad on the core projection', () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final scene = _scene([SpriteStackSceneObject(stack: stack)]);
      final system = SpriteStackParticleSystem(capacity: 4, seed: 1);
      scene.particles = system;
      const size = ui.Size(200, 200);
      system.emit(
        position: const SpriteStackPoint(0, 0, 0),
        life: 10,
        lifeJitter: 0,
        fadeIn: 0,
        fadeOut: 0,
        size: 2,
      );

      final batch = SliceQuadBatch(atlas);
      final pixels = SolidQuadBatch();
      final stats =
          GpuSceneBatch(atlas).addScene(scene, size, batch, particles: pixels);

      // One particle → one quad in the solid stream, and the prop's own slices
      // are untouched in the body stream.
      expect(stats.particles, 1);
      expect(pixels.vertexCount, kSolidVerticesPerQuad);
      expect(pixels.triangleCount, 2);
      expect(batch.sliceCount, 1);

      // The quad is the core's snapped square around the projected point.
      final particle = system.particleAt(0);
      final centre = scene.projectPoint(particle.position, size)!;
      final depth = scene.camera.basis.depthOf(particle.position);
      final scale = scene.zoom * scene.camera.distance / depth;
      final w = math.max(1.0, particle.size * scale).roundToDouble();
      final left = (centre.dx - w / 2).roundToDouble();
      final top = (centre.dy - w / 2).roundToDouble();
      final v = pixels.vertices;
      expect(v[4], closeTo(left, 1e-6));
      expect(v[5], closeTo(top, 1e-6));
      expect(v[kSolidVertexFloats + 4], closeTo(left + w, 1e-6));
      expect(v[kSolidVertexFloats + 5], closeTo(top, 1e-6));
      // White, straight through: the colour is the particle.
      expect(v[0], closeTo(1, 1e-6));
      expect(v[1], closeTo(1, 1e-6));
      expect(v[3], closeTo(1, 1e-6));
    });

    test('particles use the same camera depth as scene props', () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(stack: stack);
      final scene = _scene([object]);
      final system = SpriteStackParticleSystem(capacity: 4, seed: 1);
      scene.particles = system;
      const size = ui.Size(200, 200);
      final forward = scene.camera.basis.forward;
      // The prop stands on the camera target at depth 100 (the eye is at
      // -100 * forward): the first particle is 10 units towards the eye (depth
      // 90), the second 10 units past the target (depth 110).
      system.emit(
        position: forward * -10,
        life: 10,
        lifeJitter: 0,
        sizeJitter: 0,
        fadeIn: 0,
        fadeOut: 0,
        size: 2,
      );
      system.emit(
        position: forward * 10,
        life: 10,
        lifeJitter: 0,
        sizeJitter: 0,
        fadeIn: 0,
        fadeOut: 0,
        size: 2,
      );

      final batch = SliceQuadBatch(atlas);
      final pixels = SolidQuadBatch();
      GpuSceneBatch(atlas).addScene(scene, size, batch, particles: pixels);

      // All streams share the same inverse-camera-depth mapping.
      final farDepth = pixels.vertices[6];
      final nearDepth =
          pixels.vertices[kSolidVerticesPerQuad * kSolidVertexFloats + 6];
      final bodyDepth = batch.vertices[24] * (size.width / 2) +
          batch.vertices[25] * (size.height / 2) +
          batch.vertices[26];
      expect(farDepth, lessThan(bodyDepth));
      expect(nearDepth, greaterThan(bodyDepth));
      final propDepth = scene.projectObject(object, size)!.depth;
      expect(scene.camera.basis.depthOf(forward * 10), greaterThan(propDepth));
      expect(scene.camera.basis.depthOf(forward * -10), lessThan(propDepth));
    });

    test('a stack particle rides the body stream and dissolves by slices',
        () async {
      final stack = await _stack([
        0xFFFF0000,
        0xFF00FF00,
        0xFF0000FF,
        0xFFFFFFFF,
      ]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final scene = _scene(<SpriteStackSceneObject>[]);
      final system = SpriteStackParticleSystem(capacity: 4, seed: 1);
      scene.particles = system;
      const size = ui.Size(200, 200);
      system.emit(
        position: const SpriteStackPoint(0, 0, 0),
        life: 1,
        lifeJitter: 0,
        sizeJitter: 0,
        fadeIn: 0,
        fadeOut: 0.5,
        size: 1,
        stack: stack,
      );

      final batch = SliceQuadBatch(atlas);
      final pixels = SolidQuadBatch();
      final stats =
          GpuSceneBatch(atlas).addScene(scene, size, batch, particles: pixels);
      expect(stats.particles, 1);
      expect(pixels.isEmpty, isTrue, reason: 'a stack particle is not a quad');
      expect(batch.sliceCount, 4);
      expect(batch.vertexCount, 4 * kSpriteStackVerticesPerSlice);

      // 80% through a life that fades out over its last half: 40% of the
      // slices are left, and the top ones are gone.
      system.update(0.8);
      final fading = SliceQuadBatch(atlas);
      GpuSceneBatch(atlas)
          .addScene(scene, size, fading, particles: SolidQuadBatch());
      expect(fading.sliceCount, 2);
    });
  });

  group('ground-anchored shadow', () {
    const size = ui.Size(200, 200);

    SpriteStackScene liftedScene(List<SpriteStackSceneObject> objects) =>
        SpriteStackScene(
          camera: SpriteStackCamera.orbit(
            yaw: 0,
            pitch: 0.6,
            distance: 300,
            target: const SpriteStackPoint(0, 0, 20),
          ),
          zoom: 1,
          objects: objects,
        );

    test('a lifted prop emits its shadow at the ground point', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(0, 0, 60),
        scale: 3,
        outline: false,
        shadowAnchor: SpriteStackShadowAnchor.ground,
      );
      final scene = liftedScene([object]);
      final body = scene.projectObject(object, size)!;
      final ground = scene.projectGroundShadow(object, size)!;
      expect(ground.depth, greaterThan(body.depth),
          reason: 'the ground point is farther than the lifted body');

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
      expect(stats.shadowed, 1);
      // The body is still drawn, without its shadow; the shadow is its own
      // entry, in the band the ground depth sorts into (the farther one).
      expect(batch.sliceCount, 2);
      expect(ink.isEmpty, isTrue);
      expect(shadows.footprintQuadCount, 1);

      const stride = 0.96 / 2;
      const shadowDepth = 0.01;
      final bodyLow =
          kGpuPropDepthLow + stride + stride * GpuSceneBatch.inkBandFraction;
      for (var vertex = 0; vertex < shadows.vertexCount; vertex++) {
        final at = vertex * kSpriteStackVertexFloats;
        expect(shadows.vertices[at + 8], closeTo(shadowDepth, 1e-6));
      }
      expect(shadowDepth, lessThan(bodyLow));

      // The quad is the core's `projectGroundShadow`: the ground point, the
      // ground pitch, the scale with the spread folded in.
      final reference = SliceQuadBatch(atlas)
        ..addFootprint(
          stack,
          position: ground.position,
          uvRect: footprints.uvRectFor(stack, frame: object.frame),
          color: object.shadowColor,
          depth: shadowDepth,
          yaw: ground.yaw,
          pitch: ground.pitch,
          scale: ground.scale,
          spacing: object.spacing,
          frame: object.frame,
          pixelSnap: object.pixelSnap,
          anchor: SpriteStackAnchor.footprintCentre,
          shadowOffset: scene.shadowOffset,
        );
      expect(shadows.vertices.length, reference.vertices.length);
      for (var i = 0; i < shadows.vertices.length; i++) {
        // The four depth-plane floats differ: the scene shadow carries the
        // footprint's plane, the reference batch is flat.
        if (i % kSpriteStackVertexFloats >= 24) continue;
        expect(shadows.vertices[i], closeTo(reference.vertices[i], 1e-4),
            reason: 'vertex float $i');
      }

      // The shadow is on the floor: well below the lifted body.
      final br = 2 * kSpriteStackVertexFloats;
      final centreY = (shadows.vertices[5] + shadows.vertices[br + 5]) / 2;
      expect(centreY, greaterThan(body.position.dy + 20));
    });

    test('a ground-anchored shadow takes the ground depth plane', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final lifted = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(0, 0, 60),
        scale: 3,
        outline: false,
        shadowAnchor: SpriteStackShadowAnchor.ground,
      );
      final grounded = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(40, 0, 0),
        scale: 3,
        outline: false,
      );
      final scene = liftedScene([lifted, grounded]);

      SliceQuadBatch shadowBatch() {
        final shadows = SliceQuadBatch(atlas);
        GpuSceneBatch(atlas, footprints: footprints)
            .addScene(scene, size, SliceQuadBatch(atlas), shadows: shadows);
        return shadows;
      }

      // The depth plane of every vertex, rounded to compare whole quads.
      Set<String> planesOf(SliceQuadBatch b) {
        final planes = <String>{};
        for (var vertex = 0; vertex < b.vertexCount; vertex++) {
          final at = vertex * kSpriteStackVertexFloats + 24;
          planes.add([
            for (var i = 0; i < 4; i++) b.vertices[at + i].toStringAsFixed(6)
          ].join(','));
        }
        return planes;
      }

      // Both footprints lie on z = 0: the lifted prop's shadow and the
      // grounded prop's share the same plane, so each one is below the body
      // that is nearer than the ground point and above the bodies behind it.
      final ground = shadowBatch();
      expect(ground.footprintQuadCount, 2);
      expect(planesOf(ground), hasLength(1));

      // Anchored to the prop, the lifted shadow travels up to z = 60 and its
      // plane no longer matches the grounded prop's.
      lifted.shadowAnchor = SpriteStackShadowAnchor.prop;
      final prop = shadowBatch();
      expect(prop.footprintQuadCount, 2);
      expect(planesOf(prop), hasLength(2));
    });

    test('shadowHeightSpread widens the shadow and fades its alpha', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(0, 0, 60),
        scale: 3,
        outline: false,
        shadowColor: const ui.Color(0xFF00FF00),
        shadowAnchor: SpriteStackShadowAnchor.ground,
      );
      final scene = liftedScene([object]);

      SliceQuadBatch shadowBatch() {
        final shadows = SliceQuadBatch(atlas);
        GpuSceneBatch(atlas, footprints: footprints)
            .addScene(scene, size, SliceQuadBatch(atlas), shadows: shadows);
        return shadows;
      }

      double widthOf(SliceQuadBatch quad) {
        final br = 2 * kSpriteStackVertexFloats;
        return (quad.vertices[4] - quad.vertices[br + 4]).abs();
      }

      final plain = shadowBatch();
      expect(plain.footprintQuadCount, 1);
      expect(plain.vertices[3], closeTo(1, 1e-6),
          reason: 'no spread keeps the shadow alpha');

      object.shadowHeightSpread = 0.01; // 1 + 0.6 = 1.6
      final faded = shadowBatch();
      expect(faded.footprintQuadCount, 1);
      expect(faded.vertices[3], closeTo(0.625, 1e-3));
      expect(widthOf(faded), greaterThan(widthOf(plain)));
    });

    test('shadow: only draws the shadow and no slices, none the other way',
        () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final object = SpriteStackSceneObject(
        stack: stack,
        shadow: SpriteStackShadowMode.only,
      );
      final scene = liftedScene([object]);

      final onlyBatch = SliceQuadBatch(atlas);
      final onlyInk = SliceQuadBatch(atlas);
      final onlyShadows = SliceQuadBatch(atlas);
      final onlyStats = GpuSceneBatch(atlas, footprints: footprints).addScene(
        scene,
        size,
        onlyBatch,
        ink: onlyInk,
        shadows: onlyShadows,
      );
      expect(onlyStats.drawn, 1);
      expect(onlyStats.shadowed, 1);
      expect(onlyBatch.isEmpty, isTrue, reason: 'no slices with shadow: only');
      expect(onlyInk.isEmpty, isTrue, reason: 'no ink with shadow: only');
      expect(onlyShadows.footprintQuadCount, 1);

      object.shadow = SpriteStackShadowMode.none;
      final noneBatch = SliceQuadBatch(atlas);
      final noneShadows = SliceQuadBatch(atlas);
      final noneStats = GpuSceneBatch(atlas, footprints: footprints).addScene(
        scene,
        size,
        noneBatch,
        shadows: noneShadows,
      );
      expect(noneStats.shadowed, 0);
      expect(noneBatch.sliceCount, 2);
      expect(noneShadows.isEmpty, isTrue);
    });
  });
}

final SpriteStackCamera _camera =
    SpriteStackCamera.orbit(yaw: 0.6, pitch: 0.5, distance: 100);

/// A 200x200 scene on the shared [_camera] at zoom 1, with every threshold
/// the core defaults to (cull at 0.5 px, slice LOD on, 1 px budget).
SpriteStackScene _scene(List<SpriteStackSceneObject> objects) =>
    SpriteStackScene(camera: _camera, objects: objects);

Future<SpriteStack> _stack(List<int> colors) async {
  const size = 4;
  final width = size * colors.length;
  final pixels = Uint8List(width * size * 4);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < width; x++) {
      final color = colors[x ~/ size];
      final at = (y * width + x) * 4;
      pixels[at] = (color >> 16) & 0xFF;
      pixels[at + 1] = (color >> 8) & 0xFF;
      pixels[at + 2] = color & 0xFF;
      pixels[at + 3] = (color >> 24) & 0xFF;
    }
  }
  return _decodeStack(pixels, width, size, sliceCount: colors.length);
}

/// Two 4x4 cells with art only in the left half of each: the opaque footprint
/// is half a cell narrower than the slice, so the footprint anchor moves it.
Future<SpriteStack> _leftHalfStack() async {
  const sliceWidth = 4;
  const sliceHeight = 4;
  const slices = 2;
  final width = sliceWidth * slices;
  final pixels = Uint8List(width * sliceHeight * 4);
  for (var s = 0; s < slices; s++) {
    for (var y = 0; y < sliceHeight; y++) {
      for (var x = 0; x < 2; x++) {
        final at = (y * width + s * sliceWidth + x) * 4;
        pixels[at] = 0xFF;
        pixels[at + 3] = 0xFF;
      }
    }
  }
  return _decodeStack(pixels, width, sliceHeight, sliceCount: slices);
}

Future<SpriteStack> _decodeStack(
  Uint8List pixels,
  int width,
  int height, {
  required int sliceCount,
}) async {
  final image = await _decode(pixels, width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final stack = await SpriteStack.decode(
    png!.buffer.asUint8List(),
    sliceCount: sliceCount,
  );
  image.dispose();
  return stack;
}

Future<ui.Image> _decode(Uint8List pixels, int width, int height) {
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
