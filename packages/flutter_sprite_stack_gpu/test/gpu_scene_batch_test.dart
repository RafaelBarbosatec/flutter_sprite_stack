import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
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

      final reference = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: projection.position,
          yaw: projection.yaw,
          pitch: projection.pitch,
          scale: projection.scale,
          anchor: SpriteStackAnchor.footprintCentre,
          depthLow: 0.02,
          depthHigh: 0.98,
        );
      expect(batch.vertexCount, reference.vertexCount);
      for (var i = 0; i < batch.vertices.length; i++) {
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
        centred.vertices[0],
        closeTo(
          bottom.vertices[0] +
              stack.anchorOffset(anchor: SpriteStackAnchor.footprintCentre).dx,
          1e-4,
        ),
      );
      expect(
        centred.vertices[1],
        closeTo(
          bottom.vertices[1] +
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
      final farDepth = batch.vertices[4];
      final nearDepth = batch.vertices[6 * floatPerVertex + 4];
      expect(farDepth, lessThan(0.5));
      expect(nearDepth, greaterThan(0.5));
      // And the far prop's band stays below the near prop's first slice.
      for (var i = 0; i < 6; i++) {
        expect(batch.vertices[i * floatPerVertex + 4], lessThan(nearDepth));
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
