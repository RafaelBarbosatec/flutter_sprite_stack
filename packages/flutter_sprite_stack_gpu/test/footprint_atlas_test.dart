import 'dart:async';
import 'dart:math' show pi;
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

    test('packs a group mask: the union of parent and children', () async {
      final parent = await _leftHalfStack();
      final child = await _leftHalfStack();
      addTearDown(() {
        parent.dispose();
        child.dispose();
      });
      final group = SpriteStackGroup(
        parent,
        children: [
          SpriteStackChild(stack: child, offset: const ui.Offset(4, 0)),
        ],
      );

      final atlas = SpriteStackFootprintAtlas.pack(
        <SpriteStack>[],
        groups: [group],
        padding: 0,
      );

      expect(atlas.containsGroup(group), isTrue);
      expect(atlas.contains(parent), isFalse);
      final bounds = atlas.groupBoundsFor(group);
      // Tight box of the union: art x -2..3, y -2..1 → 6 x 4.
      expect(bounds, const ui.Rect.fromLTRB(-2, -2, 4, 2));
      expect(atlas.groupRectFor(group), const ui.Rect.fromLTRB(0, 0, 6, 4));
      expect(atlas.groupUvRectFor(group), const ui.Rect.fromLTRB(0, 0, 1, 1));
      expect(atlas.width, 6);
      expect(atlas.height, 4);

      // Both masks keep only the left half of their 4x4 slice: the parent
      // covers art x -2, -1 (cols 0, 1) and the child at +4 covers cols 4, 5.
      final pixels = atlas.rgbaPixels;
      for (var row = 0; row < 4; row++) {
        for (var col = 0; col < 6; col++) {
          final alpha = pixels[(row * 6 + col) * 4 + 3];
          final covered = col == 0 || col == 1 || col == 4 || col == 5;
          expect(alpha, covered ? 255 : 0, reason: 'mask pixel $col,$row');
        }
      }
    });

    test('a child yaw and scale place it inside the group mask', () async {
      final parent = await _cornerPixelStack();
      final child = await _leftHalfStack();
      addTearDown(() {
        parent.dispose();
        child.dispose();
      });
      final group = SpriteStackGroup(
        parent,
        children: [
          SpriteStackChild(stack: child, yaw: pi / 2),
        ],
      );

      final atlas = SpriteStackFootprintAtlas.pack(
        <SpriteStack>[],
        groups: [group],
        padding: 0,
      );

      // The child's left half (u -2..-1) turned 90° covers y -2..-1 for every
      // x -1..2, and the parent's single pixel sits at slice pixel (3,3) →
      // art (1,1): the union is art x -1..2, y -2..1 → 4 x 4.
      expect(atlas.groupBoundsFor(group), const ui.Rect.fromLTRB(-1, -2, 3, 2));
      final pixels = atlas.rgbaPixels;
      for (var row = 0; row < 4; row++) {
        for (var col = 0; col < 4; col++) {
          final alpha = pixels[(row * 4 + col) * 4 + 3];
          final childCovers = row == 0 || row == 1;
          final parentCovers = row == 3 && col == 2;
          expect(
            alpha,
            childCovers || parentCovers ? 255 : 0,
            reason: 'mask pixel $col,$row',
          );
        }
      }
    });

    test('a group gets one mask per parent frame', () async {
      final parent = await _frameStack();
      addTearDown(parent.dispose);
      final group = SpriteStackGroup(parent);

      final atlas = SpriteStackFootprintAtlas.pack(
        <SpriteStack>[],
        groups: [group],
        padding: 0,
      );

      final first = atlas.groupRectFor(group, frame: 0);
      final second = atlas.groupRectFor(group, frame: 1);
      expect(first, isNot(second));
      // Out-of-range frames clamp like `render`.
      expect(atlas.groupRectFor(group, frame: 99), second);
      expect(atlas.groupRectFor(group, frame: -5), first);
    });

    test('an unpacked group is rejected', () async {
      final parent = await _leftHalfStack();
      addTearDown(parent.dispose);
      final group = SpriteStackGroup(parent);
      final atlas = SpriteStackFootprintAtlas.pack([parent], padding: 0);

      expect(atlas.containsGroup(group), isFalse);
      expect(() => atlas.groupRectFor(group), throwsArgumentError);
      expect(() => atlas.groupBoundsFor(group), throwsArgumentError);
      expect(() => atlas.groupUvRectFor(group), throwsArgumentError);
    });
  });
}

/// One 4x4 slice with a single opaque pixel at its bottom-right corner (3, 3).
Future<SpriteStack> _cornerPixelStack() async {
  const width = 4;
  const height = 4;
  final pixels = Uint8List(width * height * 4);
  const at = (3 * width + 3) * 4;
  pixels[at] = 0xFF;
  pixels[at + 3] = 0xFF;
  return _decodeStack(pixels, width, height, sliceCount: 1);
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
