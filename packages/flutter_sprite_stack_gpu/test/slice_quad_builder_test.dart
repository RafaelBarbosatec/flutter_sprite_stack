import 'dart:async';
import 'dart:math' show pi;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
      expect(vertices[4], closeTo(0.25, 1e-6));
      expect(vertices[6 * kSpriteStackVertexFloats + 4], closeTo(0.75, 1e-6));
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
        expect(vertices[at + 2], closeTo(rect.left / atlas.width, 1e-6));
        expect(vertices[at + 3], closeTo(rect.top / atlas.height, 1e-6));
        // BR corner (third vertex)
        final br = at + 2 * kSpriteStackVertexFloats;
        expect(vertices[br + 2], closeTo(rect.right / atlas.width, 1e-6));
        expect(vertices[br + 3], closeTo(rect.bottom / atlas.height, 1e-6));
      }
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
      expect(vertices[2], closeTo(rect.left / atlas.width, 1e-6));
      expect(vertices[3], closeTo(rect.top / atlas.height, 1e-6));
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
        expect(raw.vertices[0], closeTo(98.4, 1e-5));
        expect(raw.vertices[1], closeTo(196.6, 1e-5));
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
  });
}

List<double> _vertex(Float32List vertices, int index) {
  final at = index * kSpriteStackVertexFloats;
  return [vertices[at], vertices[at + 1]];
}

void _expectVertex(Float32List vertices, int index, double x, double y) {
  final at = index * kSpriteStackVertexFloats;
  expect(vertices[at], closeTo(x, 1e-5), reason: 'x of vertex $index');
  expect(vertices[at + 1], closeTo(y, 1e-5), reason: 'y of vertex $index');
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
