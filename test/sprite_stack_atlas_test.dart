import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpriteStackAtlas.pack', () {
    test('packs two stacks and exposes every slice rect inside the atlas',
        () async {
      final red = await _solidSlices([0xFFFF0000, 0xFF00FF00]);
      final blue = await _solidSlices([0xFF0000FF]);

      final atlas = await SpriteStackAtlas.pack([red, blue], padding: 1);
      addTearDown(() {
        atlas.dispose();
        red.dispose();
        blue.dispose();
      });

      expect(atlas.contains(red), isTrue);
      expect(atlas.contains(blue), isTrue);
      expect(atlas.image.width, atlas.width);
      expect(atlas.image.height, atlas.height);
      expect(atlas.rgbaPixels.length, atlas.width * atlas.height * 4);

      final rects = [
        atlas.sliceRect(red, slice: 0),
        atlas.sliceRect(red, slice: 1),
        atlas.sliceRect(blue, slice: 0),
      ];
      for (final rect in rects) {
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(atlas.width));
        expect(rect.bottom, lessThanOrEqualTo(atlas.height));
        expect(rect.width, 4);
        expect(rect.height, 4);
      }
      _expectNoOverlap(rects);
    });

    test('copies each slice pixel for pixel into its rectangle', () async {
      final stack = await _solidSlices([0xFFFF0000, 0xFF00FF00, 0xFF0000FF]);
      final atlas = await SpriteStackAtlas.pack([stack], padding: 1);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      const colors = [0xFFFF0000, 0xFF00FF00, 0xFF0000FF];
      for (var slice = 0; slice < 3; slice++) {
        final rect = atlas.sliceRect(stack, slice: slice);
        final x = rect.left.toInt();
        final y = rect.top.toInt();
        for (final (dx, dy) in [(0, 0), (3, 0), (0, 3), (3, 3), (2, 1)]) {
          final offset = ((y + dy) * atlas.width + x + dx) * 4;
          expect(
            _argb(atlas.rgbaPixels, offset),
            colors[slice],
            reason: 'slice $slice pixel ($dx,$dy)',
          );
        }
      }

      // The padding really is transparent.
      final padding = atlas.sliceRect(stack, slice: 0);
      expect(
        atlas.rgbaPixels[
            (padding.top.toInt() * atlas.width + padding.left.toInt() - 1) * 4 +
                3],
        0,
      );
    });

    test('splits a strip wider than maxWidth into single slices', () async {
      // A 12 x 9 px strip (108 px wide) does not fit maxWidth 32 as a strip,
      // but its 3 x 9 px slices do.
      final wide = await _solidSlices(
        List<int>.generate(12, (i) => 0xFF000000 | (i * 20)),
        slice: 3,
        height: 9,
      );
      final atlas = await SpriteStackAtlas.pack(
        [wide],
        maxWidth: 32,
        padding: 1,
      );
      addTearDown(() {
        atlas.dispose();
        wide.dispose();
      });

      expect(atlas.width, lessThanOrEqualTo(32));
      final rects = [
        for (var slice = 0; slice < 12; slice++)
          atlas.sliceRect(wide, slice: slice),
      ];
      _expectNoOverlap(rects);
      for (final rect in rects) {
        expect(rect.right, lessThanOrEqualTo(atlas.width));
        expect(rect.bottom, lessThanOrEqualTo(atlas.height));
      }
    });

    test('packs every frame of a frame atlas separately', () async {
      final stack = await _frameStack();
      final atlas = await SpriteStackAtlas.pack([stack]);
      addTearDown(() {
        atlas.dispose();
        stack.dispose();
      });

      final first = atlas.sliceRect(stack, slice: 0, frame: 0);
      final second = atlas.sliceRect(stack, slice: 0, frame: 1);
      expect(first, isNot(second));
      // frame is clamped like render().
      expect(atlas.sliceRect(stack, slice: 0, frame: 9), second);

      int colorAt(ui.Rect rect) => _argb(
            atlas.rgbaPixels,
            (rect.top.toInt() * atlas.width + rect.left.toInt()) * 4,
          );
      expect(colorAt(first), 0xFFFF0000);
      expect(colorAt(second), 0xFF0000FF);
    });

    test('packs a repeated stack once', () async {
      final stack = await _solidSlices([0xFFFF0000]);
      final single = await SpriteStackAtlas.pack([stack], padding: 0);
      final doubled =
          await SpriteStackAtlas.pack([stack, stack, stack], padding: 0);
      addTearDown(() {
        single.dispose();
        doubled.dispose();
        stack.dispose();
      });

      expect(doubled.width, single.width);
      expect(doubled.height, single.height);
      expect(
        doubled.sliceRect(stack, slice: 0),
        single.sliceRect(stack, slice: 0),
      );
    });

    test('rejects a stack built with fromImage', () async {
      final image = await _decode(Uint8List(4 * 4 * 4), 4, 4);
      final stack = SpriteStack.fromImage(image, sliceCount: 1);
      addTearDown(stack.dispose);

      expect(
        () => SpriteStackAtlas.pack([stack]),
        throwsStateError,
      );
    });

    test('validates its arguments', () async {
      final stack = await _solidSlices([0xFFFF0000]);
      addTearDown(stack.dispose);

      expect(() => SpriteStackAtlas.pack([]), throwsArgumentError);
      expect(
        () => SpriteStackAtlas.pack([stack], maxWidth: 0),
        throwsArgumentError,
      );
      expect(
        () => SpriteStackAtlas.pack([stack], maxHeight: 0),
        throwsArgumentError,
      );
      expect(
        () => SpriteStackAtlas.pack([stack], padding: -1),
        throwsArgumentError,
      );
      // A single 4 px slice cannot fit a 6 px wide atlas with 1 px padding.
      expect(
        () => SpriteStackAtlas.pack([stack], maxWidth: 6, padding: 2),
        throwsArgumentError,
      );
      // Too short to hold even one slice.
      expect(
        () => SpriteStackAtlas.pack([stack], maxHeight: 4, padding: 1),
        throwsStateError,
      );
    });

    test('rejects lookups for a stack outside the atlas or a bad slice',
        () async {
      final packed = await _solidSlices([0xFFFF0000]);
      final other = await _solidSlices([0xFF00FF00]);
      final atlas = await SpriteStackAtlas.pack([packed]);
      addTearDown(() {
        atlas.dispose();
        packed.dispose();
        other.dispose();
      });

      expect(atlas.contains(other), isFalse);
      expect(
        () => atlas.sliceRect(other, slice: 0),
        throwsArgumentError,
      );
      expect(
        () => atlas.sliceRect(packed, slice: -1),
        throwsRangeError,
      );
      expect(
        () => atlas.sliceRect(packed, slice: 1),
        throwsRangeError,
      );
    });
  });
}

void _expectNoOverlap(List<ui.Rect> rects) {
  for (var i = 0; i < rects.length; i++) {
    for (var j = i + 1; j < rects.length; j++) {
      expect(
        rects[i].overlaps(rects[j]),
        isFalse,
        reason: 'rect $i (${rects[i]}) overlaps rect $j (${rects[j]})',
      );
    }
  }
}

int _argb(Uint8List pixels, int offset) =>
    (pixels[offset + 3] << 24) |
    (pixels[offset] << 16) |
    (pixels[offset + 1] << 8) |
    pixels[offset + 2];

/// A strip of solid-colour [slice]×[height] slices, one colour per slice.
Future<SpriteStack> _solidSlices(
  List<int> colors, {
  int slice = 4,
  int height = 4,
}) async {
  final width = slice * colors.length;
  final pixels = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final color = colors[x ~/ slice];
      final at = (y * width + x) * 4;
      pixels[at] = (color >> 16) & 0xFF;
      pixels[at + 1] = (color >> 8) & 0xFF;
      pixels[at + 2] = color & 0xFF;
      pixels[at + 3] = (color >> 24) & 0xFF;
    }
  }
  return _decodeStack(pixels, width, height, sliceCount: colors.length);
}

/// 2 slices × 2 frames: (frame 0) red, green; (frame 1) blue, white.
Future<SpriteStack> _frameStack() async {
  const width = 8;
  const height = 8;
  final pixels = Uint8List(width * height * 4);
  const colors = [
    0xFFFF0000,
    0xFF00FF00,
    0xFF0000FF,
    0xFFFFFFFF,
  ];
  for (var frame = 0; frame < 2; frame++) {
    for (var y = 0; y < 4; y++) {
      for (var x = 0; x < width; x++) {
        final color = colors[frame * 2 + (x ~/ 4)];
        final at = ((frame * 4 + y) * width + x) * 4;
        pixels[at] = (color >> 16) & 0xFF;
        pixels[at + 1] = (color >> 8) & 0xFF;
        pixels[at + 2] = color & 0xFF;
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
