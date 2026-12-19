import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpriteStackFootprintAtlas', () {
    test('packs the mask with the coverage in alpha', () async {
      // 4x4 slices, art only in the left half: the union footprint covers the
      // left two columns of the mask.
      final stack = await _leftHalfStack();
      addTearDown(stack.dispose);

      final atlas = SpriteStackFootprintAtlas.pack([stack], padding: 0);

      expect(atlas.width, 4);
      expect(atlas.height, 4);
      expect(atlas.contains(stack), isTrue);
      expect(atlas.rectFor(stack), const ui.Rect.fromLTRB(0, 0, 4, 4));
      expect(
        atlas.uvRectFor(stack),
        const ui.Rect.fromLTRB(0, 0, 1, 1),
      );

      final pixels = atlas.rgbaPixels;
      expect(pixels.length, 4 * 4 * 4);
      for (var y = 0; y < 4; y++) {
        for (var x = 0; x < 4; x++) {
          final at = (y * 4 + x) * 4;
          expect(pixels[at + 3], x < 2 ? 255 : 0, reason: 'alpha at $x,$y');
          if (x < 2) {
            expect(pixels[at], 0xFF);
            expect(pixels[at + 1], 0xFF);
            expect(pixels[at + 2], 0xFF);
          }
        }
      }
    });

    test('packs one block per stack, tallest first, deduped', () async {
      final small = await _leftHalfStack();
      final tall = await _tallStack();
      addTearDown(() {
        small.dispose();
        tall.dispose();
      });

      final atlas = SpriteStackFootprintAtlas.pack(
        <SpriteStack>[small, tall, small],
        padding: 1,
      );

      // The duplicate is packed once; the tallest block goes first, the next
      // one sits to its right on the same shelf.
      final smallRect = atlas.rectFor(small);
      final tallRect = atlas.rectFor(tall);
      expect(tallRect, const ui.Rect.fromLTRB(1, 1, 5, 9));
      expect(smallRect, const ui.Rect.fromLTRB(6, 1, 10, 5));
      expect(atlas.width, 11);
      expect(atlas.height, 10);
      expect(atlas.contains(small), isTrue);
      expect(atlas.contains(tall), isTrue);
    });

    test('a stack with two frames gets one rect per frame', () async {
      final stack = await _frameStack();
      addTearDown(stack.dispose);

      final atlas = SpriteStackFootprintAtlas.pack([stack], padding: 0);

      final first = atlas.rectFor(stack, frame: 0);
      final second = atlas.rectFor(stack, frame: 1);
      expect(first, isNot(second));
      // Out-of-range frames clamp like `render`.
      expect(atlas.rectFor(stack, frame: 99), second);
      expect(atlas.rectFor(stack, frame: -5), first);
    });

    test('rejects an empty list and unpacked stacks', () async {
      expect(
        () => SpriteStackFootprintAtlas.pack(<SpriteStack>[]),
        throwsArgumentError,
      );

      final stack = await _leftHalfStack();
      final other = await _tallStack();
      addTearDown(() {
        stack.dispose();
        other.dispose();
      });
      final atlas = SpriteStackFootprintAtlas.pack([stack], padding: 0);
      expect(atlas.contains(other), isFalse);
      expect(() => atlas.rectFor(other), throwsArgumentError);
    });
  });
}

/// Two 4x4 slices with the art only in the left half of each.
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

/// One 4x8 slice, fully opaque.
Future<SpriteStack> _tallStack() async {
  const width = 4;
  const height = 8;
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    pixels[i * 4] = 0xFF;
    pixels[i * 4 + 3] = 0xFF;
  }
  return _decodeStack(pixels, width, height, sliceCount: 1);
}

/// Two frames of a 4x4 slice, both fully opaque.
Future<SpriteStack> _frameStack() async {
  const width = 4;
  const height = 8;
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    pixels[i * 4] = 0xFF;
    pixels[i * 4 + 3] = 0xFF;
  }
  return _decodeStack(pixels, width, height, sliceCount: 1, frameCount: 2);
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
