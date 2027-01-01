import 'dart:async';
import 'dart:math' show pi;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_sprite_stack_gpu/src/scene_depth_projection.dart';
import 'package:flutter_sprite_stack_gpu/src/slice_quad_builder.dart'
    show
        streamPatches,
        streamRevision,
        instanceBatch,
        instanceBounds,
        sliceInstanceFloats;
import 'package:flutter_test/flutter_test.dart';

class _CountingProjection extends SceneDepthProjection {
  _CountingProjection(SpriteStackCamera camera, double zoom)
      : super(
          basis: camera.basis,
          viewport: const ui.Size(100, 100),
          focalLength: camera.distance * zoom,
          near: camera.near,
        );

  int calls = 0;

  @override
  ({double x, double y, double constant})? inverseDepthPlane(double worldZ) {
    calls++;
    return super.inverseDepthPlane(worldZ);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('partial uploads merge writes and catch up older GPU copies', () async {
    final stack = await _frameStack();
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    final batch = instanceBatch(atlas, GpuPixelArt.soft, retain: true);
    const stride = 2 * sliceInstanceFloats * 4;
    void draw(Set<int> shifted) {
      batch.clear();
      for (var i = 0; i < 10; i++) {
        batch.addStack(stack,
            position: ui.Offset(i * 20.0, shifted.contains(i) ? 20 : 0));
      }
    }

    draw({});
    final initial = streamRevision(batch);
    final copy = Uint8List.fromList(Uint8List.sublistView(batch.vertices));
    draw({1, 2});
    expect(streamPatches(batch, initial), [(start: stride, end: 3 * stride)]);
    final next = streamRevision(batch);
    draw({1, 2, 9});
    expect(streamPatches(batch, next), [(start: 9 * stride, end: 10 * stride)]);
    final patches = streamPatches(batch, initial)!;
    expect(patches, [
      (start: stride, end: 3 * stride),
      (start: 9 * stride, end: 10 * stride)
    ]);
    final current = Uint8List.sublistView(batch.vertices);
    for (final patch in patches) {
      copy.setRange(patch.start, patch.end, current, patch.start);
    }
    expect(copy, orderedEquals(current));
    final last = streamRevision(batch);
    draw({1, 2, 9});
    expect(streamPatches(batch, last), isEmpty);
    draw({0, 1, 2, 9});
    expect(streamPatches(batch, last), [(start: 0, end: stride)]);
    draw({3, 4, 5, 6, 7});
    expect(streamPatches(batch, last), isNull);
    expect(streamPatches(batch, -1), isNull);
  });

  test('fragmented uploads fall back to one full write', () async {
    final stack = await _frameStack();
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    final batch = instanceBatch(atlas, GpuPixelArt.off, retain: true);
    void draw(double offset, {int count = 100}) {
      batch.clear();
      for (var i = 0; i < count; i++) {
        batch.addStack(stack,
            position: ui.Offset(i * 20.0, i < 100 && i % 3 == 0 ? offset : 0));
      }
    }

    draw(0);
    final initial = streamRevision(batch);
    draw(20);
    expect(streamPatches(batch, initial), isNull);

    // The same 34 disjoint writes save considerably more in a large stream.
    draw(0, count: 300);
    final larger = streamRevision(batch);
    draw(20, count: 300);
    expect(streamPatches(batch, larger), hasLength(34));
  });

  test('outline bounds follow only the exact retained range', () async {
    final stack = await _frameStack();
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    final batch = instanceBatch(atlas, GpuPixelArt.soft, retain: true);
    ui.Rect draw(double x, {double shift = 1}) {
      final start = batch.vertexCount;
      batch.addInk(stack,
          position: ui.Offset(x, 50),
          color: const ui.Color(0xFF101010),
          depth: 0.5,
          shift: shift);
      return instanceBounds(batch, start)!;
    }

    final first = draw(20);
    final second = draw(80);
    expect(instanceBounds(batch, 0), first.expandToInclude(second));
    batch.clear();
    expect(draw(20), same(first));
    expect(draw(80), same(second));
    batch.clear();
    expect(draw(20, shift: 4), first.inflate(3));
    expect(draw(60), second.shift(const ui.Offset(-20, 0)));
  });

  test('clear drops interrupted scene state but keeps equivalent camera planes',
      () async {
    final stack = await _frameStack();
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    final camera = SpriteStackCamera.orbit(distance: 100);
    const position = ui.Offset(50, 50);
    final batch = instanceBatch(atlas, GpuPixelArt.soft)
      ..setSceneDepth(_CountingProjection(camera, 1))
      ..addStack(stack, position: position);
    final first = Float32List.fromList(batch.vertices);
    batch
      ..clear()
      ..addStack(stack, position: position);
    final flat = instanceBatch(atlas, GpuPixelArt.soft)
      ..addStack(stack, position: position);
    expect(batch.vertices, orderedEquals(flat.vertices));
    expect(batch.vertices, isNot(orderedEquals(first)));

    final equivalent = _CountingProjection(camera, 1);
    batch
      ..clear()
      ..setSceneDepth(equivalent)
      ..addStack(stack, position: position);
    expect(batch.vertices, orderedEquals(first));
    expect(equivalent.calls, 0);

    camera.pitch += 0.1;
    final moved = _CountingProjection(camera, 1);
    batch
      ..clear()
      ..setSceneDepth(moved)
      ..addStack(stack, position: position);
    expect(moved.calls, stack.sliceCount);
    expect(batch.vertices, isNot(orderedEquals(first)));
  });

  test('repeated heights share planes until depth inputs or zoom change',
      () async {
    final stack = await _frameStack();
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    final camera = SpriteStackCamera.orbit(pitch: 0.6, distance: 100);
    final batch = instanceBatch(atlas, GpuPixelArt.soft);
    for (final zoom in [0.5, 1.0, 2.0, 0.5]) {
      final projection = _CountingProjection(camera, zoom);
      void draw(
          {double base = 0,
          double scale = 1,
          double bias = 0,
          double near = 1,
          double far = 0}) {
        batch
          ..clear()
          ..setSceneDepth(projection,
              baseZ: base,
              zScale: scale,
              bias: bias,
              inverseNear: near,
              inverseFar: far)
          ..addStack(stack, position: const ui.Offset(50, 50))
          ..setSceneDepth(null);
        final fresh = instanceBatch(atlas, GpuPixelArt.soft)
          ..setSceneDepth(_CountingProjection(camera, zoom),
              baseZ: base,
              zScale: scale,
              bias: bias,
              inverseNear: near,
              inverseFar: far)
          ..addStack(stack, position: const ui.Offset(50, 50));
        expect(batch.vertices, orderedEquals(fresh.vertices));
      }

      draw();
      draw();
      expect(projection.calls, stack.sliceCount);
      draw(base: 5);
      draw(base: 5, scale: 2);
      draw(base: 5, scale: 2, bias: -0.00001);
      draw(near: 0.5);
      draw(near: 0.75, far: 0.25);
      draw();
    }
  });

  test('scene ranges reuse equivalent planes and invalidate depth changes',
      () async {
    final stack = await _frameStack();
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    final batch = instanceBatch(atlas, GpuPixelArt.soft, retain: true);
    final camera = SpriteStackCamera.orbit(pitch: 0.6, distance: 100);
    void frame({double base = 0, double far = 0, double bias = 0}) {
      final projection = SceneDepthProjection(
        basis: camera.basis,
        viewport: const ui.Size(100, 100),
        focalLength: 100,
        near: camera.near,
      );
      void build(SliceQuadBatch target) {
        target
          ..clear()
          ..setSceneDepth(projection, baseZ: base, inverseFar: far, bias: bias)
          ..addStack(stack, position: const ui.Offset(50, 50))
          ..setSceneDepth(null);
      }

      build(batch);
      final fresh = instanceBatch(atlas, GpuPixelArt.soft, retain: true);
      build(fresh);
      expect(batch.vertices, orderedEquals(fresh.vertices));
    }

    frame();
    var revision = streamRevision(batch);
    frame();
    expect(streamRevision(batch), revision);
    camera.pitch = 0.7;
    frame();
    expect(streamRevision(batch), greaterThan(revision));
    revision = streamRevision(batch);
    frame(base: 1);
    expect(streamRevision(batch), greaterThan(revision));
    revision = streamRevision(batch);
    frame(base: 1, far: 0.001);
    expect(streamRevision(batch), greaterThan(revision));
    revision = streamRevision(batch);
    frame(base: 1, far: 0.001, bias: -0.00001);
    expect(streamRevision(batch), greaterThan(revision));
  });

  test('scene footprints carry the plane of their own height', () async {
    final stack = await _frameStack();
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    final camera = SpriteStackCamera.orbit(pitch: 0.6, distance: 100);
    final projection = SceneDepthProjection(
      basis: camera.basis,
      viewport: const ui.Size(100, 100),
      focalLength: 100,
      near: camera.near,
    );
    const inverseNear = 0.02, inverseFar = 0.005;
    final batch = instanceBatch(atlas, GpuPixelArt.off, retain: true);
    void frame({double base = 0}) {
      batch
        ..clear()
        ..setSceneDepth(projection,
            baseZ: base,
            zScale: 0,
            inverseNear: inverseNear,
            inverseFar: inverseFar)
        ..addFootprint(
          stack,
          position: const ui.Offset(50, 50),
          uvRect: const ui.Rect.fromLTWH(0, 0, 0.5, 0.5),
          color: const ui.Color(0x55000000),
          anchor: SpriteStackAnchor.footprintCentre,
        )
        ..setSceneDepth(null);
    }

    frame();
    final inv = projection.inverseDepthPlane(0)!;
    final factor = 0.96 / (inverseNear - inverseFar);
    expect(batch.vertexCount, greaterThan(0));
    for (var i = 0; i < batch.vertexCount; i++) {
      final at = i * sliceInstanceFloats;
      expect(batch.vertices[at + 44], closeTo(inv.x * factor, 1e-6));
      expect(batch.vertices[at + 45], closeTo(inv.y * factor, 1e-6));
      expect(batch.vertices[at + 46],
          closeTo(0.02 + (inv.constant - inverseFar) * factor, 1e-6));
      expect(batch.vertices[at + 47], 1);
    }
    final revision = streamRevision(batch);
    frame();
    expect(streamRevision(batch), revision);
    frame(base: 40);
    expect(streamRevision(batch), greaterThan(revision));
  });

  test('retained ranges invalidate independently, including LOD and motion',
      () async {
    final stack = await _frameStack();
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    final batch = instanceBatch(atlas, GpuPixelArt.soft, retain: true);
    const motion = StackMotion(sway: 3);
    void frame(SliceQuadBatch target, int index, {bool removeFirst = false}) {
      target.clear();
      if (!removeFirst) {
        target.addStack(stack, position: const ui.Offset(32, 42));
      }
      target.addStack(stack,
          position: const ui.Offset(60, 38),
          motion: motion,
          time: index.toDouble(),
          frame: index % 2,
          sliceStep: index + 1,
          roll: index == 2 ? 0.4 : 0,
          cutout: index.isOdd,
          yaw: 0.1 * index);
    }

    frame(batch, 0);
    final initial = streamRevision(batch);
    frame(batch, 0);
    expect(streamRevision(batch), initial);
    frame(batch, 1);
    expect(streamRevision(batch) - initial, 2);
    for (final i in [2, 1, 0, 3, 0]) {
      final fresh = instanceBatch(atlas, GpuPixelArt.soft, retain: true);
      frame(batch, i, removeFirst: i == 3);
      frame(fresh, i, removeFirst: i == 3);
      expect(batch.sliceCount, fresh.sliceCount);
      // Local records leave unused attribute lanes untouched. Compare all
      // values read by the selected shader branch.
      for (var n = 0; n < batch.vertices.length; n += sliceInstanceFloats) {
        final local = fresh.vertices[n + 43] == 1;
        expect(batch.vertices.getRange(n, n + (local ? 14 : 24)),
            fresh.vertices.getRange(n, n + (local ? 14 : 24)));
        expect(batch.vertices.getRange(n + 24, n + 44),
            fresh.vertices.getRange(n + 24, n + 44));
      }
    }
  });

  test('local projection selects the original corners at oblique angles',
      () async {
    final stack = await _stack([0xffff0000, 0xff00ff00, 0xff0000ff]);
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    for (final pitch in [0.0, 0.45, pi / 2]) {
      final original = instanceBatch(atlas, GpuPixelArt.soft);
      final local = instanceBatch(atlas, GpuPixelArt.soft, retain: true);
      for (final batch in [original, local]) {
        batch.addStack(stack,
            position: const ui.Offset(17.5, 41.2),
            yaw: -0.73,
            pitch: pitch,
            scale: 1.7,
            spacing: 1.5,
            motion: const StackMotion(lean: ui.Offset(2, 1)));
      }
      final data = local.vertices;
      expect(data.length, original.vertices.length);
      for (var n = 0; n < data.length; n += sliceInstanceFloats) {
        expect(data[n + 43], 1);
        for (var c = 0; c < 4; c++) {
          final x = c == 1 || c == 2 ? 2 : 0;
          final y = c >= 2 ? 3 : 1;
          final u = data[n + x], v = data[n + y];
          final at = n + c * 4;
          expect(data[n + 12] + u * data[n + 8] + v * data[n + 9],
              closeTo(original.vertices[at], 1e-5));
          expect(data[n + 13] + u * data[n + 10] + v * data[n + 11],
              closeTo(original.vertices[at + 1], 1e-5));
          expect(data[n + 4 + x], original.vertices[at + 2]);
          expect(data[n + 4 + y], original.vertices[at + 3]);
        }
      }
    }
  });

  test('effect bounds crop the shadow and preserve scale and UV mapping',
      () async {
    final pixels = Uint8List(4 * 4 * 4);
    pixels[(1 * 4 + 2) * 4 + 3] = 255;
    final stack = await _decodeStack(pixels, 4, 4, sliceCount: 1);
    final atlas = await SpriteStackAtlas.pack([stack]);
    addTearDown(() {
      atlas.dispose();
      stack.dispose();
    });
    final batch = instanceBatch(atlas, GpuPixelArt.soft,
        retain: true, tightEffects: true);
    void shadow(double x) {
      batch.clear();
      batch.addFootprint(stack,
          position: const ui.Offset(16, 18),
          pitch: pi / 2,
          color: const ui.Color(0xff00ffff),
          shadowOffset: ui.Offset(x, 0),
          uvRect: const ui.Rect.fromLTRB(0, 0, 1, 1));
    }

    shadow(0);
    expect(batch.vertices.take(4), [16, 15, 0.5, 0.25]);
    expect(batch.vertices.skip(8).take(4), [17, 16, 0.75, 0.5]);
    final revision = streamRevision(batch);
    shadow(0);
    expect(streamRevision(batch), revision);
    shadow(2);
    expect(batch.vertices.first, 18);
    expect(streamRevision(batch), greaterThan(revision));
    final loose = instanceBatch(atlas, GpuPixelArt.soft, retain: true);
    for (final stream in [loose, batch]) {
      stream.clear();
      stream.addInk(stack,
          position: const ui.Offset(16, 18),
          pitch: pi / 2,
          color: const ui.Color(0xff000000),
          depth: 0.2);
    }
    expect(batch.vertices[0], greaterThan(loose.vertices[0]));
    expect(batch.vertices[2], lessThan(loose.vertices[2]));
    expect(batch.vertices.getRange(36, 43), loose.vertices.getRange(36, 43));
  });

  for (final mode in GpuPixelArt.values) {
    test('packed streams preserve expanded attributes and reuse storage: $mode',
        () async {
      final stack = await _stack([0xffff0000, 0xff00ff00, 0xff0000ff]);
      final atlas = await SpriteStackAtlas.pack([stack]);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });
      final group = SpriteStackGroup(stack, children: [
        SpriteStackChild(stack: stack, offset: const ui.Offset(2, -3)),
      ]);
      final reference = SliceQuadBatch(atlas, pixelArt: mode);
      final instances = instanceBatch(atlas, mode);
      final footprints =
          SpriteStackFootprintAtlas.pack([stack], groups: [group]);
      const pos = ui.Offset(50.5, 42.1);
      for (final batch in [reference, instances]) {
        batch.addStack(stack,
            position: pos,
            yaw: 0.73,
            pitch: 0.4,
            roll: 0.3,
            scale: 1.8,
            cutout: true,
            motion: const StackMotion(lean: ui.Offset(1, -1)),
            cut: const SliceCut(top: 2.5),
            sliceStep: 2);
        batch.addGroup(group, position: pos, yaw: 1.2, roll: -0.13);
        batch.addStack(stack, position: pos, pixelSnap: false);
        batch.addInk(stack,
            position: pos,
            color: const ui.Color(0xff012345),
            depth: 0.3,
            shift: 2,
            roll: 0.2,
            cutout: true);
        batch.addGroupInk(group,
            position: pos,
            color: const ui.Color(0xff654321),
            depth: 0.2,
            shift: 1.5,
            roll: -0.2);
        batch.addFootprint(stack,
            uvRect: footprints.uvRectFor(stack),
            position: pos,
            color: const ui.Color(0x88000000),
            yaw: 0.7);
        batch.addGroupFootprint(group,
            footprints: footprints,
            position: pos,
            color: const ui.Color(0x44000000),
            roll: 0.5);
      }
      final packed = instances.vertices;
      final expanded = reference.vertices;
      expect(instances.sliceCount, reference.sliceCount);
      expect(instances.inkQuadCount, reference.inkQuadCount);
      expect(instances.footprintQuadCount, 2);
      expect(packed.length, reference.vertexCount ~/ 6 * sliceInstanceFloats);
      for (var i = 0; i < reference.vertexCount; i++) {
        final start = i ~/ 6 * sliceInstanceFloats;
        final corner = const [0, 1, 2, 0, 2, 3][i % 6];
        final xyuv = start + 4 * corner;
        final art = start + 16 + 2 * corner;
        final grid = packed[start + 42] > 0;
        expect(
            [
              ...packed.getRange(start + 24, start + 28),
              ...packed.getRange(xyuv, xyuv + 4),
              ...packed.getRange(start + 28, start + 31),
              grid ? packed[art] : 0.0,
              ...packed.getRange(start + 32, start + 43),
              grid ? packed[art + 1] : 0.0,
            ],
            expanded.sublist(i * kSpriteStackVertexFloats,
                i * kSpriteStackVertexFloats + 24));
      }
      instances
        ..clear()
        ..addStack(stack, position: pos);
      expect(instances.vertices.buffer, packed.buffer);
      expect(instances.vertices.length, 3 * sliceInstanceFloats);
    });
  }

  group('SliceQuadBatch', () {
    test('lays the slices on the software rasterizer grid', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas);
      batch.addStack(stack, position: const ui.Offset(100, 200), pitch: pi / 2);

      expect(batch.sliceCount, 2);
      expect(batch.vertexCount, 12);
      expect(batch.vertices.length, 12 * kSpriteStackVertexFloats);

      // Ground slice: 4x4 centred on (100, 200 - 4 / 2) = (100, 198).
      // Slice 1 is lifted one art pixel: y - 1.
      final vertices = batch.vertices;
      expect(_vertex(vertices, 0), [98, 196]);
      expect(_vertex(vertices, 1), [102, 196]);
      expect(_vertex(vertices, 2), [102, 200]);
      expect(_vertex(vertices, 5), [98, 200]);
      expect(_vertex(vertices, 6), [98, 195]);
      expect(_vertex(vertices, 7), [102, 195]);

      // Depth grows with the slice: 0.25 and 0.75 in the default band.
      expect(vertices[8], closeTo(0.25, 1e-6));
      expect(vertices[6 * kSpriteStackVertexFloats + 8], closeTo(0.75, 1e-6));
    });

    test('clear keeps the backing buffer, so a reused batch stops allocating',
        () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas);
      batch.addStack(stack, position: const ui.Offset(100, 200));
      final buffer = batch.vertices.buffer;
      final capacity = buffer.lengthInBytes;
      final length = batch.vertices.length;

      // The renderer clears the batch and refills it every frame; the point of
      // `clear()` is that the growable list it grows on the first frame is
      // still there on the next one. (`vertices.buffer` is a fresh view
      // wrapper each call, so compare what it wraps: same hashCode, same
      // capacity — a reallocation would have grown it.)
      batch.clear();
      batch.addStack(stack, position: const ui.Offset(100, 200));
      expect(batch.vertices.buffer.hashCode, buffer.hashCode);
      expect(batch.vertices.buffer.lengthInBytes, capacity);
      expect(batch.vertices.length, length);
    });

    test('rotates the slice corners around the slice centre', () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas);
      batch.addStack(
        stack,
        position: const ui.Offset(100, 200),
        pitch: pi / 2,
        yaw: pi / 2,
      );

      final vertices = batch.vertices;
      // Local (-2, -2) → (+2, -2) relative to the centre (100, 198).
      _expectVertex(vertices, 0, 102, 196);
      _expectVertex(vertices, 1, 102, 200);
      _expectVertex(vertices, 2, 98, 200);
      _expectVertex(vertices, 5, 98, 196);
    });

    test('samples the atlas rectangle and normalises the UVs', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas);
      batch.addStack(stack, position: ui.Offset.zero, pitch: pi / 2);

      final vertices = batch.vertices;
      for (var slice = 0; slice < 2; slice++) {
        final rect = atlas.sliceRect(stack, slice: slice);
        final at =
            slice * kSpriteStackVerticesPerSlice * kSpriteStackVertexFloats;
        // TL corner UV
        expect(vertices[at + 6], closeTo(rect.left / atlas.width, 1e-6));
        expect(vertices[at + 7], closeTo(rect.top / atlas.height, 1e-6));
        // BR corner (third vertex)
        final br = at + 2 * kSpriteStackVertexFloats;
        expect(vertices[br + 6], closeTo(rect.right / atlas.width, 1e-6));
        expect(vertices[br + 7], closeTo(rect.bottom / atlas.height, 1e-6));
      }
    });

    test('a slice with transparent margins is a tight quad with tight UVs',
        () async {
      // 8x8 slice, opaque only in the 4x4 box at (2, 2).
      const width = 8;
      const height = 8;
      final pixels = Uint8List(width * height * 4);
      for (var y = 2; y < 6; y++) {
        for (var x = 2; x < 6; x++) {
          final at = (y * width + x) * 4;
          pixels[at] = 0xFF;
          pixels[at + 3] = 0xFF;
        }
      }
      final stack = await _decodeStack(pixels, width, height, sliceCount: 1);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas);
      batch.addStack(stack, position: const ui.Offset(100, 200), pitch: pi / 2);

      final vertices = batch.vertices;
      final rect = atlas.sliceRect(stack, slice: 0);
      // The quad is the opaque 4x4 box: x 98..102, y 194..198.
      _expectVertex(vertices, 0, 98, 194);
      _expectVertex(vertices, 2, 102, 198);
      // ... and the UVs cover the same box inside the atlas slice, not the
      // whole slice: sampling the full 8x8 rect would squeeze the art into the
      // 4x4 quad.
      expect(vertices[6], closeTo((rect.left + 2) / atlas.width, 1e-6));
      expect(vertices[7], closeTo((rect.top + 2) / atlas.height, 1e-6));
      final br = 2 * kSpriteStackVertexFloats;
      expect(vertices[br + 6], closeTo((rect.left + 6) / atlas.width, 1e-6));
      expect(vertices[br + 7], closeTo((rect.top + 6) / atlas.height, 1e-6));
    });

    test('cutout flags every vertex of the call, and only those', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      SliceQuadBatch batchWith(bool cutout) => SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: ui.Offset.zero,
          pitch: pi / 2,
          cutout: cutout,
        )
        ..addInk(
          stack,
          position: ui.Offset.zero,
          color: const ui.Color(0xFF000000),
          depth: 0.05,
          pitch: pi / 2,
          cutout: cutout,
        )
        ..addFootprint(
          stack,
          position: ui.Offset.zero,
          uvRect: const ui.Rect.fromLTRB(0, 0, 1, 1),
          color: const ui.Color(0x55000000),
          cutout: cutout,
        );

      final plain = batchWith(false);
      for (var vertex = 0; vertex < plain.vertexCount; vertex++) {
        expect(plain.vertices[vertex * kSpriteStackVertexFloats + 9], 0);
      }

      final cut = batchWith(true);
      expect(cut.vertexCount, plain.vertexCount);
      for (var vertex = 0; vertex < cut.vertexCount; vertex++) {
        expect(cut.vertices[vertex * kSpriteStackVertexFloats + 9], 1);
      }
    });

    test('motion slides each slice by its rounded art-pixel offset', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00, 0xFF0000FF]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final still = SliceQuadBatch(atlas)
        ..addStack(stack, position: const ui.Offset(100, 200), pitch: pi / 2);
      // Lean of 2 art px at the tip, quadratic falloff: slice 1 (half height)
      // moves 0.5 → 1 art px, slice 2 moves 2.
      final moved = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          motion: const StackMotion(lean: ui.Offset(2, 0)),
        );
      expect(moved.vertexCount, still.vertexCount);
      for (var vertex = 0; vertex < still.vertexCount; vertex++) {
        final slice = vertex ~/ kSpriteStackVerticesPerSlice;
        final expected = slice == 0 ? 0.0 : (slice == 1 ? 1.0 : 2.0);
        expect(
          moved.vertices[vertex * kSpriteStackVertexFloats + 4],
          closeTo(
              still.vertices[vertex * kSpriteStackVertexFloats + 4] + expected,
              1e-5),
          reason: 'x of vertex $vertex',
        );
        expect(
          moved.vertices[vertex * kSpriteStackVertexFloats + 5],
          closeTo(still.vertices[vertex * kSpriteStackVertexFloats + 5], 1e-5),
          reason: 'y of vertex $vertex',
        );
      }
    });

    test('a cut hides whole slices and puts visibility in the alpha', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00, 0xFF0000FF]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      // `top: 2.5` keeps slices 0 and 1 whole and half of slice 2.
      final batch = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: ui.Offset.zero,
          pitch: pi / 2,
          cut: const SliceCut(top: 2.5),
        );
      expect(batch.sliceCount, 3);
      final vertices = batch.vertices;
      final stride = kSpriteStackVerticesPerSlice * kSpriteStackVertexFloats;
      expect(vertices[3], closeTo(1, 1e-6));
      expect(vertices[stride + 3], closeTo(1, 1e-6));
      expect(vertices[stride * 2 + 3], closeTo(0.5, 1e-6));

      // `top: 2` hides slice 2 outright.
      final hidden = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: ui.Offset.zero,
          pitch: pi / 2,
          cut: const SliceCut(top: 2),
        );
      expect(hidden.sliceCount, 2);

      // The dissolved slice gets no ink ring of its own.
      final ink = SliceQuadBatch(atlas)
        ..addInk(
          stack,
          position: ui.Offset.zero,
          color: const ui.Color(0xFF000000),
          depth: 0.05,
          pitch: pi / 2,
          cut: const SliceCut(top: 2.5),
        );
      expect(ink.inkQuadCount, 2);
    });

    test('roll turns the finished sprite about the pivot', () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      // A quarter turn about the ground point: TL (98, 196) → (104, 198).
      final grounded = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          roll: pi / 2,
        );
      _expectVertex(grounded.vertices, 0, 104, 198);

      // Halfway up the body (pivot 198): TL (98, 196) → (102, 196).
      final centred = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          roll: pi / 2,
          rollPivot: 0.5,
        );
      _expectVertex(centred.vertices, 0, 102, 196);
    });

    test('addFootprint draws the mask offset by (+2, +3) art px', () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas)
        ..addFootprint(
          stack,
          position: const ui.Offset(100, 200),
          uvRect: const ui.Rect.fromLTRB(0.25, 0.5, 0.5, 0.75),
          color: const ui.Color(0x55000000),
          depth: 0.03,
        );

      expect(batch.footprintQuadCount, 1);
      expect(batch.sliceCount, 0);
      expect(batch.inkQuadCount, 0);
      expect(batch.isEmpty, isFalse);
      expect(batch.vertexCount, 6);

      // Default pitch squashes by 0.75: the anchor is
      // round(200 - 4 * 0.75 / 2) = 199, the mask centre (100 + 2, 199 + 3) =
      // (102, 202), and the quad spans 4 x 3 screen pixels around it.
      final vertices = batch.vertices;
      _expectVertex(vertices, 0, 100, 200.5);
      _expectVertex(vertices, 1, 104, 200.5);
      _expectVertex(vertices, 2, 104, 203.5);
      _expectVertex(vertices, 5, 100, 203.5);

      // The shadow colour rides in the vertex, the mask rect in the UVs.
      for (var vertex = 0; vertex < batch.vertexCount; vertex++) {
        final at = vertex * kSpriteStackVertexFloats;
        expect(vertices[at], closeTo(0, 1e-6));
        expect(vertices[at + 3], closeTo(0x55 / 255, 1e-3));
        expect(vertices[at + 8], closeTo(0.03, 1e-6));
      }
      expect(vertices[6], closeTo(0.25, 1e-6));
      expect(vertices[7], closeTo(0.5, 1e-6));
      final br = 2 * kSpriteStackVertexFloats;
      expect(vertices[br + 6], closeTo(0.5, 1e-6));
      expect(vertices[br + 7], closeTo(0.75, 1e-6));

      batch.clear();
      expect(batch.footprintQuadCount, 0);
      expect(batch.isEmpty, isTrue);
    });

    test('addFootprint follows a custom shadowOffset, scaled by the prop scale',
        () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      // Top-down (squash 1), scale 1.5: the anchor is round(200 - 6 / 2) = 197,
      // the shadow centre (100 + -4 * 1.5, 197 + 1 * 1.5) = (94, 198.5), and
      // the 4 px mask is 6 screen pixels on a side.
      final batch = SliceQuadBatch(atlas)
        ..addFootprint(
          stack,
          position: const ui.Offset(100, 200),
          uvRect: const ui.Rect.fromLTRB(0, 0, 1, 1),
          color: const ui.Color(0x55000000),
          pitch: pi / 2,
          scale: 1.5,
          shadowOffset: const ui.Offset(-4, 1),
        );
      final vertices = batch.vertices;
      _expectVertex(vertices, 0, 91, 195.5);
      _expectVertex(vertices, 1, 97, 195.5);
      _expectVertex(vertices, 2, 97, 201.5);
      _expectVertex(vertices, 5, 91, 201.5);
      // The mask is translated, not stretched.
      expect(vertices[kSpriteStackVertexFloats + 4], closeTo(97, 1e-6));
      expect(vertices[2 * kSpriteStackVertexFloats + 6], closeTo(1, 1e-6));
    });

    test('a shallow pitch draws every slice on the art-row grid', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      // Pitch 0: the squash is floored at 0.1 (the CPU rasteriser's sampling
      // clamp), the band is the full slice height (0.4 art px for a 4 px
      // slice) grown to a whole art row, and the band sits half a row down so
      // the pixel centre samples the row the CPU samples. Slice 1 bottom ==
      // slice 0 top.
      final batch = SliceQuadBatch(atlas)
        ..addStack(stack, position: const ui.Offset(100, 200), pitch: 0);
      final vertices = batch.vertices;
      _expectVertex(vertices, 0, 98, 200);
      _expectVertex(vertices, 2, 102, 201);
      _expectVertex(vertices, 6, 98, 199);

      // With spacing 2 the lift step is 2 art px, so the band grows to 2 and
      // consecutive slices still touch.
      final spaced = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: const ui.Offset(100, 200),
          pitch: 0,
          spacing: 2,
        );
      _expectVertex(spaced.vertices, 0, 98, 199.5);
      _expectVertex(spaced.vertices, 2, 102, 201.5);
      _expectVertex(spaced.vertices, 6, 98, 197.5);
    });

    test('sliceStep keeps every Nth slice and the top one', () async {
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

      final batch = SliceQuadBatch(atlas);
      batch.addStack(
        stack,
        position: ui.Offset.zero,
        pitch: pi / 2,
        sliceStep: 2,
      );

      // Slices 0, 2 and 3 (the top one is always drawn).
      expect(batch.sliceCount, 3);
    });

    test('skips fully transparent slices', () async {
      final stack = await _stack([0xFFFF0000, 0x00000000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas);
      batch.addStack(stack, position: ui.Offset.zero, pitch: pi / 2);

      expect(batch.sliceCount, 1);
      expect(batch.vertexCount, kSpriteStackVerticesPerSlice);
    });

    test('reads the requested frame and clamps it', () async {
      final stack = await _frameStack();
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas);
      batch.addStack(stack, position: ui.Offset.zero, pitch: pi / 2, frame: 99);

      final vertices = batch.vertices;
      final rect = atlas.sliceRect(stack, slice: 0, frame: 1);
      expect(vertices[6], closeTo(rect.left / atlas.width, 1e-6));
      expect(vertices[7], closeTo(rect.top / atlas.height, 1e-6));
    });

    test(
      'pixelSnap rounds the anchor, pixelSnap false keeps fractions',
      () async {
        final stack = await _stack([0xFFFF0000]);
        final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
        addTearDown(() {
          atlas.dispose();
          stack.dispose();
        });

        final snapped = SliceQuadBatch(atlas)
          ..addStack(
            stack,
            position: const ui.Offset(100.4, 200.6),
            pitch: pi / 2,
          );
        // anchor = (100, round(200.6 - 2) = 199), TL y = 199 - 2 = 197.
        expect(_vertex(snapped.vertices, 0), [98, 197]);

        final raw = SliceQuadBatch(atlas)
          ..addStack(
            stack,
            position: const ui.Offset(100.4, 200.6),
            pitch: pi / 2,
            pixelSnap: false,
          );
        expect(raw.vertices[4], closeTo(98.4, 1e-5));
        expect(raw.vertices[5], closeTo(196.6, 1e-5));
      },
    );

    test('scale shrinks the lift and the slice around the anchor', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas);
      batch.addStack(
        stack,
        position: const ui.Offset(100, 200),
        pitch: pi / 2,
        scale: 2,
      );

      // anchor = (100, 200 - 4*2/2 = 196); ground TL = (100-4, 196-4).
      expect(_vertex(batch.vertices, 0), [96, 192]);
      // Second slice lifted 1 art px * scale 2.
      expect(_vertex(batch.vertices, kSpriteStackVerticesPerSlice), [96, 190]);
    });

    test('clear keeps the buffer and empties the stream', () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas);
      batch.addStack(stack, position: ui.Offset.zero, pitch: pi / 2);
      expect(batch.isEmpty, isFalse);
      batch.clear();
      expect(batch.isEmpty, isTrue);
      expect(batch.vertexCount, 0);
      batch.addStack(stack, position: ui.Offset.zero, pitch: pi / 2);
      expect(batch.sliceCount, 1);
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

      final batch = SliceQuadBatch(atlas);
      expect(
        () => batch.addStack(other, position: ui.Offset.zero),
        throwsArgumentError,
      );
    });

    test('addInk writes one quad per slice and carries the shift', () async {
      final stack = await _stack([0xFFFF0000, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final body = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          depthLow: 0.1,
          depthHigh: 0.5,
        );
      final ink = SliceQuadBatch(atlas)
        ..addInk(
          stack,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          color: const ui.Color(0xFF181C24),
          depth: 0.05,
        );

      expect(ink.sliceCount, 0);
      expect(ink.inkQuadCount, 2);
      expect(ink.vertexCount, 2 * kSpriteStackVerticesPerSlice);
      expect(ink.isEmpty, isFalse);

      // The four shifted copies are the pass's four draws: the stream holds
      // the body's quad, the shift (1 px) in the last float of every vertex.
      const inkColor = ui.Color(0xFF181C24);
      for (var slice = 0; slice < 2; slice++) {
        for (var corner = 0; corner < 6; corner++) {
          final inkAt = (slice * 6 + corner) * kSpriteStackVertexFloats;
          final bodyAt = (slice * 6 + corner) * kSpriteStackVertexFloats;
          expect(
            ink.vertices[inkAt + 4],
            closeTo(body.vertices[bodyAt + 4], 1e-4),
            reason: 'x of slice $slice corner $corner',
          );
          expect(
            ink.vertices[inkAt + 5],
            closeTo(body.vertices[bodyAt + 5], 1e-4),
            reason: 'y of slice $slice corner $corner',
          );
          // Same source rectangle ...
          expect(ink.vertices[inkAt + 6], body.vertices[bodyAt + 6]);
          expect(ink.vertices[inkAt + 7], body.vertices[bodyAt + 7]);
          // ... one depth for the whole outline ...
          expect(ink.vertices[inkAt + 8], closeTo(0.05, 1e-6));
          // ... the ink colour, not the texel's ...
          expect(ink.vertices[inkAt], closeTo(inkColor.r, 1e-3));
          expect(ink.vertices[inkAt + 1], closeTo(inkColor.g, 1e-3));
          expect(ink.vertices[inkAt + 2], closeTo(inkColor.b, 1e-3));
          expect(ink.vertices[inkAt + 3], closeTo(inkColor.a, 1e-3));
          // ... and the shift the vertex shader multiplies by the direction.
          expect(ink.vertices[inkAt + 10], closeTo(1, 1e-6));
        }
      }
    });

    test('addInk follows the sliceStep, skips empty slices and scales the ring',
        () async {
      final stack = await _stack([
        0xFFFF0000,
        0xFF00FF00,
        0x00000000,
        0xFF0000FF,
      ]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final stepped = SliceQuadBatch(atlas)
        ..addInk(
          stack,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          color: const ui.Color(0xFF000000),
          depth: 0.05,
          sliceStep: 2,
          shift: 2,
        );
      // Slices 0 and 3 (the top one is always kept), one quad each.
      expect(stepped.inkQuadCount, 2);
      // The ring is shift pixels wide: the quad is the body's, the shift is
      // the vertex's (the direction comes from the draw).
      final body = SliceQuadBatch(atlas)
        ..addStack(
          stack,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          sliceStep: 2,
        );
      expect(
        stepped.vertices[4],
        closeTo(body.vertices[4], 1e-4),
      );
      expect(stepped.vertices[10], closeTo(2, 1e-6));

      // An empty stack slice is skipped like it is for the body.
      final empty = await _stack([0xFFFF0000, 0x00000000]);
      final emptyAtlas = await SpriteStackAtlas.pack([empty], padding: 0);
      addTearDown(() {
        emptyAtlas.dispose();
        empty.dispose();
      });
      final oneSlice = SliceQuadBatch(emptyAtlas)
        ..addInk(
          empty,
          position: ui.Offset.zero,
          color: const ui.Color(0xFF000000),
          depth: 0.05,
        );
      expect(oneSlice.inkQuadCount, 1);

      // A zero shift would ink nothing at all.
      final none = SliceQuadBatch(atlas)
        ..addInk(
          stack,
          position: ui.Offset.zero,
          color: const ui.Color(0xFF000000),
          depth: 0.05,
          shift: 0,
        );
      expect(none.isEmpty, isTrue);
    });

    test('clear resets the ink count too', () async {
      final stack = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 0);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final batch = SliceQuadBatch(atlas)
        ..addInk(
          stack,
          position: ui.Offset.zero,
          color: const ui.Color(0xFF000000),
          depth: 0.05,
        );
      expect(batch.inkQuadCount, 1);
      batch.clear();
      expect(batch.inkQuadCount, 0);
      expect(batch.isEmpty, isTrue);
    });
  });

  group('SliceQuadBatch groups', () {
    test('merges the children into the parent height order', () async {
      final parent = await _stack([0xFFFF0000, 0xFF00FF00]);
      final child = await _stack([0xFF0000FF]);
      final atlas = await SpriteStackAtlas.pack([parent, child], padding: 0);
      addTearDown(() {
        atlas.dispose();
        parent.dispose();
        child.dispose();
      });

      final group = SpriteStackGroup(
        parent,
        children: [
          SpriteStackChild(stack: child, offset: const ui.Offset(8, 0)),
        ],
      );
      final batch = SliceQuadBatch(atlas)
        ..addGroup(
          group,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
        );

      expect(batch.sliceCount, 3);
      expect(batch.vertexCount, 18);
      final vertices = batch.vertices;
      // Parent slice 0 (z 0), then the child (z 0, after the parent because
      // the parent's slices come first on a tie), then parent slice 1 (z 1):
      // the child is merged between the parent's slices instead of painted
      // after the whole stack.
      _expectVertex(vertices, 0, 98, 196);
      _expectVertex(vertices, 2, 102, 200);
      _expectVertex(vertices, 6, 106, 196);
      _expectVertex(vertices, 8, 110, 200);
      _expectVertex(vertices, 12, 98, 195);
      _expectVertex(vertices, 14, 102, 199);
      // Depth follows the sorted pieces: 1/6, 3/6, 5/6.
      expect(vertices[8], closeTo(1 / 6, 1e-6));
      expect(vertices[6 * kSpriteStackVertexFloats + 8], closeTo(0.5, 1e-6));
      expect(vertices[12 * kSpriteStackVertexFloats + 8], closeTo(5 / 6, 1e-6));
    });

    test('a child turns around its own offset, not the parent', () async {
      final parent = await _stack([0xFFFF0000]);
      final child = await _stack([0xFF0000FF]);
      final atlas = await SpriteStackAtlas.pack([parent, child], padding: 0);
      addTearDown(() {
        atlas.dispose();
        parent.dispose();
        child.dispose();
      });

      final group = SpriteStackGroup(
        parent,
        children: [
          SpriteStackChild(
            stack: child,
            offset: const ui.Offset(10, 0),
            yaw: pi / 2,
          ),
        ],
      );
      final batch = SliceQuadBatch(atlas)
        ..addGroup(group, position: const ui.Offset(100, 200), pitch: pi / 2);

      final vertices = batch.vertices;
      // Centre (110, 198), the 4x4 slice turned 90° about it.
      _expectVertex(vertices, 6, 112, 196);
      _expectVertex(vertices, 7, 112, 200);
      _expectVertex(vertices, 8, 108, 200);
      _expectVertex(vertices, 11, 108, 196);
    });

    test('a child scale grows it and spreads its slices', () async {
      final parent = await _stack([0xFFFF0000]);
      final child = await _stack([0xFF0000FF, 0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([parent, child], padding: 0);
      addTearDown(() {
        atlas.dispose();
        parent.dispose();
        child.dispose();
      });

      final group = SpriteStackGroup(
        parent,
        children: [SpriteStackChild(stack: child, scale: 2)],
      );
      final batch = SliceQuadBatch(atlas)
        ..addGroup(group, position: const ui.Offset(100, 200), pitch: pi / 2);

      expect(batch.sliceCount, 3);
      final vertices = batch.vertices;
      // Doubled slice: 8x8 around (100, 198); slice 1 lifts z = 1 * 2.
      _expectVertex(vertices, 6, 96, 194);
      _expectVertex(vertices, 8, 104, 202);
      _expectVertex(vertices, 12, 96, 192);
      _expectVertex(vertices, 14, 104, 200);
    });

    test('a child elevation lifts it by whole slices', () async {
      final parent = await _stack([0xFFFF0000]);
      final child = await _stack([0xFF0000FF]);
      final atlas = await SpriteStackAtlas.pack([parent, child], padding: 0);
      addTearDown(() {
        atlas.dispose();
        parent.dispose();
        child.dispose();
      });

      final group = SpriteStackGroup(
        parent,
        children: [SpriteStackChild(stack: child, elevation: 2)],
      );
      final batch = SliceQuadBatch(atlas)
        ..addGroup(group, position: const ui.Offset(100, 200), pitch: pi / 2);

      final vertices = batch.vertices;
      // The child sits two slices up: 4x4 at y 194..198 instead of 196..200.
      _expectVertex(vertices, 6, 98, 194);
      _expectVertex(vertices, 8, 102, 198);
    });

    test('sliceStep and cut apply to the parent only', () async {
      final parent = await _stack([
        0xFFFF0000,
        0xFF00FF00,
        0xFF0000FF,
        0xFFFFFFFF,
      ]);
      final child = await _stack([0xFF00FFFF, 0xFFFF00FF]);
      final atlas = await SpriteStackAtlas.pack([parent, child], padding: 0);
      addTearDown(() {
        atlas.dispose();
        parent.dispose();
        child.dispose();
      });

      final group = SpriteStackGroup(
        parent,
        children: [SpriteStackChild(stack: child)],
      );

      // Every second parent slice: 0, 2 and the top one (3), plus both child
      // slices — the step never drops a child's slice.
      final stepped = SliceQuadBatch(atlas)
        ..addGroup(
          group,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          sliceStep: 2,
        );
      expect(stepped.sliceCount, 5);

      // Cut at 1.5: the parent keeps slice 0 and half of slice 1 (dissolved
      // on the dither, visibility in the tint alpha); the child stays whole.
      final cut = SliceQuadBatch(atlas)
        ..addGroup(
          group,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          cut: const SliceCut(top: 1.5),
        );
      expect(cut.sliceCount, 4);
      final vertices = cut.vertices;
      // Sorted pieces: parent 0 (z 0), child 0 (z 0), parent 1 (z 1, half),
      // child 1 (z 1).
      const at = kSpriteStackVertexFloats;
      expect(vertices[0 * at + 3], closeTo(1, 1e-6));
      expect(vertices[6 * at + 3], closeTo(1, 1e-6));
      expect(vertices[12 * at + 3], closeTo(0.5, 1e-6));
      expect(vertices[18 * at + 3], closeTo(1, 1e-6));
    });

    test('addGroupInk writes one quad per piece, with the shift', () async {
      final parent = await _stack([
        0xFFFF0000,
        0xFF00FF00,
        0xFF0000FF,
        0xFFFFFFFF,
      ]);
      final child = await _stack([0xFF00FFFF, 0xFFFF00FF]);
      final atlas = await SpriteStackAtlas.pack([parent, child], padding: 0);
      addTearDown(() {
        atlas.dispose();
        parent.dispose();
        child.dispose();
      });

      final group = SpriteStackGroup(
        parent,
        children: [SpriteStackChild(stack: child)],
      );
      final batch = SliceQuadBatch(atlas)
        ..addGroupInk(
          group,
          position: const ui.Offset(100, 200),
          pitch: pi / 2,
          color: const ui.Color(0xFF102030),
          depth: 0.05,
          cut: const SliceCut(top: 1.5),
        );

      // Parent slice 0 and both child slices: the dissolved parent slice 1
      // has no ring of its own. One quad each (the four copies are the draws).
      expect(batch.inkQuadCount, 3);
      expect(batch.sliceCount, 0);
      expect(batch.vertexCount, 18);
      final vertices = batch.vertices;
      // Every vertex shares the ink colour, the depth and the shift.
      for (var vertex = 0; vertex < batch.vertexCount; vertex++) {
        final at = vertex * kSpriteStackVertexFloats;
        expect(vertices[at + 3], closeTo(1, 1e-6));
        expect(vertices[at + 8], closeTo(0.05, 1e-6));
        expect(vertices[at + 10], closeTo(1, 1e-6));
      }
      // The parent's ground slice quad sits where the body's does; the shift
      // rides in the vertex and the direction is the draw's.
      _expectVertex(vertices, 0, 98, 196);
    });

    test('addGroupFootprint draws one union quad', () async {
      final parent = await _stack([0xFFFF0000]);
      final child = await _stack([0xFF0000FF]);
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

      expect(footprints.groupBoundsFor(group),
          const ui.Rect.fromLTRB(-2, -2, 6, 2));
      final batch = SliceQuadBatch(atlas)
        ..addGroupFootprint(
          group,
          position: const ui.Offset(100, 200),
          footprints: footprints,
          color: const ui.Color(0x55000000),
          depth: 0.03,
          pitch: pi / 2,
        );

      expect(batch.footprintQuadCount, 1);
      expect(batch.sliceCount, 0);
      expect(batch.vertexCount, 6);
      final vertices = batch.vertices;
      // Ground slice centre (100, 198), mask box [-2..6] x [-2..2] plus the
      // shadow's (+2, +3) art px: one 8x4 quad from (100, 199) to (108, 203).
      _expectVertex(vertices, 0, 100, 199);
      _expectVertex(vertices, 1, 108, 199);
      _expectVertex(vertices, 2, 108, 203);
      _expectVertex(vertices, 5, 100, 203);
      for (var vertex = 0; vertex < batch.vertexCount; vertex++) {
        final at = vertex * kSpriteStackVertexFloats;
        expect(vertices[at + 3], closeTo(0x55 / 255, 1e-3));
        expect(vertices[at + 8], closeTo(0.03, 1e-6));
      }
      // The UVs cover the whole (only) mask block.
      expect(vertices[6], closeTo(0, 1e-6));
      expect(vertices[7], closeTo(0, 1e-6));
      final br = 2 * kSpriteStackVertexFloats;
      expect(vertices[br + 6], closeTo(1, 1e-6));
      expect(vertices[br + 7], closeTo(1, 1e-6));
    });

    test('addGroupFootprint follows a custom shadowOffset', () async {
      final parent = await _stack([0xFFFF0000]);
      final child = await _stack([0xFF0000FF]);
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

      // Same union mask [-2..6] x [-2..2] about the ground slice centre
      // (100, 198), thrown to (-3, -1) art px instead of (+2, +3).
      final batch = SliceQuadBatch(atlas)
        ..addGroupFootprint(
          group,
          position: const ui.Offset(100, 200),
          footprints: footprints,
          color: const ui.Color(0x55000000),
          pitch: pi / 2,
          shadowOffset: const ui.Offset(-3, -1),
        );
      final vertices = batch.vertices;
      _expectVertex(vertices, 0, 95, 195);
      _expectVertex(vertices, 1, 103, 195);
      _expectVertex(vertices, 2, 103, 199);
      _expectVertex(vertices, 5, 95, 199);
    });

    test('addGroupFootprint rejects a group the atlas does not hold', () async {
      final parent = await _stack([0xFFFF0000]);
      final atlas = await SpriteStackAtlas.pack([parent], padding: 0);
      final footprints = SpriteStackFootprintAtlas.pack([parent], padding: 0);
      addTearDown(() {
        atlas.dispose();
        parent.dispose();
      });

      final group = SpriteStackGroup(parent);
      expect(
        () => SliceQuadBatch(atlas).addGroupFootprint(
          group,
          position: ui.Offset.zero,
          footprints: footprints,
          color: const ui.Color(0x55000000),
        ),
        throwsArgumentError,
      );
    });
  });

  group('GpuSpriteStackDraw', () {
    test('takes a group and draws its parent stack', () async {
      final parent = await _stack([0xFFFF0000]);
      final child = await _stack([0xFF0000FF]);
      addTearDown(() {
        parent.dispose();
        child.dispose();
      });
      final group = SpriteStackGroup(
        parent,
        children: [SpriteStackChild(stack: child)],
      );

      final draw = GpuSpriteStackDraw(
        group: group,
        position: const ui.Offset(10, 20),
      );
      expect(draw.stack, same(parent));
      expect(draw.group, same(group));

      expect(
        () => GpuSpriteStackDraw(
          group: group,
          stack: child,
          position: ui.Offset.zero,
        ),
        throwsAssertionError,
      );
    });
  });
}

List<double> _vertex(Float32List vertices, int index) {
  final at = index * kSpriteStackVertexFloats;
  return [vertices[at + 4], vertices[at + 5]];
}

void _expectVertex(Float32List vertices, int index, double x, double y) {
  final at = index * kSpriteStackVertexFloats;
  expect(vertices[at + 4], closeTo(x, 1e-5), reason: 'x of vertex $index');
  expect(vertices[at + 5], closeTo(y, 1e-5), reason: 'y of vertex $index');
}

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

Future<SpriteStack> _frameStack() async {
  const width = 8;
  const height = 8;
  final pixels = Uint8List(width * height * 4);
  for (var frame = 0; frame < 2; frame++) {
    for (var y = 0; y < 4; y++) {
      for (var x = 0; x < width; x++) {
        final at = ((frame * 4 + y) * width + x) * 4;
        pixels[at] = 0xFF;
        pixels[at + 1] = frame == 0 ? 0x00 : 0xFF;
        pixels[at + 2] = 0x00;
        pixels[at + 3] = 0xFF;
      }
    }
  }
  return _decodeStack(pixels, width, height, sliceCount: 2, frameCount: 2);
}

Future<SpriteStack> _decodeStack(
  Uint8List pixels,
  int width,
  int height, {
  required int sliceCount,
  int frameCount = 1,
}) async {
  final image = await _decode(pixels, width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final stack = await SpriteStack.decode(
    png!.buffer.asUint8List(),
    sliceCount: sliceCount,
    frameCount: frameCount,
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
