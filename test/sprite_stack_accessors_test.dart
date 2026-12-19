import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('readable pixels', () {
    test('rgbaPixels exposes the atlas built by decode', () async {
      final stack = await _accentStack();
      expect(stack.rgbaPixels, isNotNull);
      expect(stack.rgbaPixels!.length, 16 * 4 * 4);
      // Slice 0, pixel (1, 1) is the red accent of the fixture.
      expect(stack.rgbaPixels![(1 * 16 + 1) * 4 + 3], 255);
      stack.dispose();
    });

    test('rgbaPixels is null for a stack built fromImage', () async {
      final image = await _decode(Uint8List(8 * 4 * 4), 8, 4);
      final stack = SpriteStack.fromImage(image, sliceCount: 2);
      expect(stack.rgbaPixels, isNull);
      expect(stack.sliceBoundsFor(0), isNull);
      expect(stack.footprintMaskFor(), isNull);
      stack.dispose();
    });
  });

  group('sliceBoundsFor', () {
    test('returns the tight opaque rectangle in slice-local pixels', () async {
      final stack = await _accentStack();

      expect(stack.sliceBoundsFor(0), const ui.Rect.fromLTRB(1, 1, 2, 2));
      expect(stack.sliceBoundsFor(1), const ui.Rect.fromLTRB(2, 2, 3, 3));
      stack.dispose();
    });

    test('returns null for an empty slice', () async {
      final stack = await _accentStack();
      expect(stack.sliceBoundsFor(2), isNull);
      stack.dispose();
    });

    test('rejects an out-of-range slice', () async {
      final stack = await _accentStack();
      expect(() => stack.sliceBoundsFor(-1), throwsRangeError);
      expect(() => stack.sliceBoundsFor(4), throwsRangeError);
      stack.dispose();
    });

    test('frame selects the row of a frame atlas', () async {
      final stack = await _twoFrameStack();
      expect(stack.sliceBoundsFor(0), const ui.Rect.fromLTRB(1, 1, 2, 2));
      expect(
        stack.sliceBoundsFor(0, frame: 1),
        const ui.Rect.fromLTRB(3, 3, 4, 4),
      );
      // Clamped like render().
      expect(
        stack.sliceBoundsFor(0, frame: 99),
        const ui.Rect.fromLTRB(3, 3, 4, 4),
      );
      stack.dispose();
    });
  });

  group('footprintMaskFor', () {
    test('is the union of every slice, one byte per art pixel', () async {
      final stack = await _accentStack();
      final mask = stack.footprintMaskFor()!;
      expect(mask.length, 4 * 4);

      // Opaque: (1,1) from slice 0 and (2,2) from slice 1.
      expect(mask[1 * 4 + 1], 255);
      expect(mask[2 * 4 + 2], 255);
      expect(mask[0], 0);
      expect(mask[3 * 4 + 3], 0);
      // The bounding box of the same mask is footprintFor().
      expect(stack.footprintFor(), const ui.Rect.fromLTRB(1, 1, 3, 3));
      stack.dispose();
    });

    test('selects the frame and clamps', () async {
      final stack = await _twoFrameStack();
      final first = stack.footprintMaskFor()!;
      final second = stack.footprintMaskFor(frame: 1)!;
      expect(first[1 * 4 + 1], 255);
      expect(first[3 * 4 + 3], 0);
      expect(second[1 * 4 + 1], 0);
      expect(second[3 * 4 + 3], 255);
      expect(stack.footprintMaskFor(frame: 42)![3 * 4 + 3], 255);
      stack.dispose();
    });
  });
}

/// 4 slices of 4x4, single frame: accents at (1,1), (2,2), empty, (1,1).
Future<SpriteStack> _accentStack() async {
  const width = 16;
  const height = 4;
  final pixels = Uint8List(width * height * 4);
  void put(int slice, int x, int y) =>
      pixels[(y * width + slice * 4 + x) * 4 + 3] = 255;
  put(0, 1, 1);
  put(1, 2, 2);
  put(3, 1, 1);
  return _decodeStack(pixels, width, height, sliceCount: 4);
}

/// 16x8 atlas: 4 slices wide, 2 frames tall. Frame 0 accents (1,1), frame 1
/// accents (3,3).
Future<SpriteStack> _twoFrameStack() async {
  const width = 16;
  const height = 8;
  final pixels = Uint8List(width * height * 4);
  void put(int frame, int slice, int x, int y) =>
      pixels[((frame * 4 + y) * width + slice * 4 + x) * 4 + 3] = 255;
  put(0, 0, 1, 1);
  put(1, 0, 3, 3);
  return _decodeStack(pixels, width, height, sliceCount: 4, frameCount: 2);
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
