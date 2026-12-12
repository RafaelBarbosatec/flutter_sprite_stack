import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('withPalette', () {
    test('swaps exact ARGB keys, keeps alpha and untouched colours', () async {
      final image = await _imageFromPixels(4, 4, (x, y) {
        if (x == 0 && y == 0) return 0xFFFF0000; // marker red
        if (x == 1 && y == 0) return 0x80FF0000; // same marker, translucent
        return 0xFF0000FF; // anything else
      });
      final source = SpriteStack.fromImage(image, sliceCount: 1);

      final swapped = await source.withPalette({
        0xFFFF0000: 0xFF00FF00,
        0x80FF0000: 0x8000FF00,
      });

      expect(identical(swapped, source), isFalse);

      final pixels = await _rawPixels(swapped.image);
      expect(_pixelAt(pixels, 4, 0, 0), 0xFF00FF00);
      expect(_pixelAt(pixels, 4, 1, 0), 0x8000FF00); // source alpha kept
      expect(_pixelAt(pixels, 4, 2, 0), 0xFF0000FF); // not a key

      // The source is untouched.
      final sourcePixels = await _rawPixels(source.image);
      expect(_pixelAt(sourcePixels, 4, 0, 0), 0xFFFF0000);

      swapped.dispose();
      source.dispose();
    });

    test('rebuilds a full stack, not a fromImage fallback', () async {
      final image = await _solidImage(4, 4, 0xFFFF0000);
      final source = SpriteStack.fromImage(image, sliceCount: 1);

      // fromImage has no raw pixels, so it cannot build a volume.
      expect(() => source.toVolume(), throwsStateError);

      final swapped = await source.withPalette({0xFFFF0000: 0xFF00FF00});
      expect(() => swapped.toVolume(), returnsNormally);
      expect(swapped.sliceCount, source.sliceCount);
      expect(swapped.frameCount, source.frameCount);

      swapped.dispose();
      source.dispose();
    });
  });

  group('withHueShift', () {
    test('rotates the hue window and leaves greys and near-black alone',
        () async {
      final image = await _imageFromPixels(4, 1, (x, y) {
        if (x == 0) return 0xFFFF0000; // red: hue 0
        if (x == 1) return 0xFFFFFFFF; // white: no saturation
        if (x == 2) return 0xFF050505; // near-black: below minValue
        return 0xFFB46E3C; // a second shade inside the window
      });
      final source = SpriteStack.fromImage(image, sliceCount: 1);

      final shifted = await source.withHueShift(fromHue: 0, toHue: 240);
      final pixels = await _rawPixels(shifted.image);

      expect(_pixelAt(pixels, 4, 0, 0), 0xFF0000FF); // red -> blue
      expect(_pixelAt(pixels, 4, 1, 0), 0xFFFFFFFF); // white untouched
      expect(_pixelAt(pixels, 4, 2, 0), 0xFF050505); // near-black untouched

      // The extra red shade moved with the window instead of being flattened
      // to one colour: it keeps its own brightness.
      final shade = _pixelAt(pixels, 4, 3, 0);
      expect(shade, isNot(0xFFB46E3C));
      expect((shade >> 16) & 0xFF, lessThan(0xB4));

      shifted.dispose();
      source.dispose();
    });
  });
}

Future<ui.Image> _solidImage(int width, int height, int argb) =>
    _imageFromPixels(width, height, (x, y) => argb);

Future<ui.Image> _imageFromPixels(
  int width,
  int height,
  int Function(int x, int y) argbAt,
) async {
  final pixels = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final argb = argbAt(x, y);
      final offset = (y * width + x) * 4;
      pixels[offset] = (argb >> 16) & 0xFF;
      pixels[offset + 1] = (argb >> 8) & 0xFF;
      pixels[offset + 2] = argb & 0xFF;
      pixels[offset + 3] = (argb >> 24) & 0xFF;
    }
  }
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

Future<Uint8List> _rawPixels(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

int _pixelAt(Uint8List pixels, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return (pixels[offset + 3] << 24) |
      (pixels[offset] << 16) |
      (pixels[offset + 1] << 8) |
      pixels[offset + 2];
}
