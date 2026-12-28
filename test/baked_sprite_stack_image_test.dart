import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('bakeImage', () {
    test('rasterises the projected bounds and draws the ground point',
        () async {
      final stack = SpriteStack.fromImage(await _solidImage(4, 4, 0xFFFF0000),
          sliceCount: 1);

      final frame = await stack.bakeImage(
        pitch: math.pi / 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );

      // 4x4 slice + the documented 3 px bleed on each side.
      expect(
        frame.image.width,
        (frame.bounds.size.width + 6).ceil(),
      );
      expect(
        frame.image.height,
        (frame.bounds.size.height + 6).ceil(),
      );
      expect(frame.bounds.size.width, closeTo(4, 1e-9));
      expect(frame.bounds.size.height, closeTo(4, 1e-9));

      final pixels = await _drawAt(frame, const ui.Offset(12, 20), 24);
      // Ground at (12, 20): rows 16..20, columns 10..14.
      expect(_pixelAt(pixels, 24, 12, 18), 0xFFFF0000);
      expect(_pixelAt(pixels, 24, 12, 15), 0x00000000);

      frame.dispose();
      expect(frame.isDisposed, isTrue);
      frame.dispose(); // idempotent
      stack.dispose();
    });

    test('a SliceCut shrinks the baked texture', () async {
      final stack = SpriteStack.fromImage(
        await _solidImage(16, 4, 0xFF00FF00),
        sliceCount: 4,
      );

      final full = await stack.bakeImage(
        pitch: math.pi / 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );
      final cut = await stack.bakeImage(
        pitch: math.pi / 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
        cut: const SliceCut(top: 2),
      );

      expect(cut.image.width, full.image.width);
      expect(cut.image.height, lessThan(full.image.height));
      expect(cut.bounds.size.height, lessThan(full.bounds.size.height));

      final pixels = await _drawAt(cut, const ui.Offset(12, 20), 24);
      expect(_inkRect(pixels, 24, 24), isNotNull);

      cut.dispose();
      full.dispose();
      stack.dispose();
    });
  });

  group('SpriteStackImageTurntable', () {
    test('bakes every bucket, reuses them and falls back before warm-up',
        () async {
      final stack = SpriteStack.fromImage(
        await _solidImage(4, 4, 0xFFFF0000),
        sliceCount: 1,
      );
      final turntable = SpriteStackImageTurntable(
        stack,
        buckets: 8,
        pitch: math.pi / 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );

      expect(turntable.isReady, isFalse);
      expect(turntable.bakedFrameCount, 0);
      expect(turntable.frameFor(0), isNull);

      // Before warm-up the draw falls back to a live render, so the prop is
      // never invisible while the textures bake.
      final before = await _drawTurntable(turntable, const ui.Offset(12, 20));
      expect(_pixelAt(before, 24, 12, 18), 0xFFFF0000);

      await turntable.warmUp();
      expect(turntable.isReady, isTrue);
      expect(turntable.bakedFrameCount, 8);

      expect(
        identical(turntable.frameFor(0), turntable.frameFor(0.01)),
        isTrue,
      );
      expect(turntable.bucketFor(-math.pi / 4), 7);
      expect(turntable.bucketFor(math.pi / 4 + 2 * math.pi), 1);

      await turntable.warmUp(); // shared future, no rebake
      expect(turntable.bakedFrameCount, 8);

      final after = await _drawTurntable(turntable, const ui.Offset(12, 20));
      expect(_pixelAt(after, 24, 12, 18), 0xFFFF0000);

      turntable.dispose();
      expect(turntable.bakedFrameCount, 0);
      stack.dispose();
    });

    test('bakeYaw rasterises one bucket and never the rest', () async {
      final stack = SpriteStack.fromImage(
        await _solidImage(4, 4, 0xFFFF0000),
        sliceCount: 1,
      );
      final turntable = SpriteStackImageTurntable(
        stack,
        buckets: 8,
        pitch: math.pi / 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );

      await turntable.bakeYaw(0);
      expect(turntable.bakedFrameCount, 1);
      expect(turntable.isReady, isFalse);
      expect(turntable.frameFor(0), isNotNull);

      // Asking again for the same bucket must not rasterise it twice.
      await turntable.bakeYaw(0.01);
      expect(turntable.bakedFrameCount, 1);

      // A full warm-up still fills the rest.
      await turntable.warmUp();
      expect(turntable.isReady, isTrue);
      expect(turntable.bakedFrameCount, 8);

      turntable.dispose();
      stack.dispose();
    });

    test('paintBounds is the rect the baked texture covers', () async {
      final stack = SpriteStack.fromImage(
        await _solidImage(4, 4, 0xFFFF0000),
        sliceCount: 1,
      );
      final turntable = SpriteStackImageTurntable(
        stack,
        buckets: 4,
        pitch: math.pi / 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );
      await turntable.warmUp();

      final frame = turntable.frameFor(0)!;
      // The image is drawn with its anchor at the ground point, so the rect it
      // covers at the origin is what culling is handed.
      expect(turntable.paintBounds(0), frame.destinationAt(ui.Offset.zero));

      turntable.dispose();
      stack.dispose();
    });
  });
}

Future<ui.Image> _solidImage(int width, int height, int argb) async {
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    pixels[i * 4] = (argb >> 16) & 0xFF;
    pixels[i * 4 + 1] = (argb >> 8) & 0xFF;
    pixels[i * 4 + 2] = argb & 0xFF;
    pixels[i * 4 + 3] = (argb >> 24) & 0xFF;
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

Future<Uint8List> _drawAt(
  BakedSpriteStackImage frame,
  ui.Offset position,
  int size,
) async {
  final recorder = ui.PictureRecorder();
  frame.draw(ui.Canvas(recorder), position);
  return _rasterise(recorder, size);
}

Future<Uint8List> _drawTurntable(
  SpriteStackImageTurntable turntable,
  ui.Offset position,
) async {
  final recorder = ui.PictureRecorder();
  turntable.draw(ui.Canvas(recorder), position, 0);
  return _rasterise(recorder, 24);
}

Future<Uint8List> _rasterise(ui.PictureRecorder recorder, int size) async {
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

ui.Rect? _inkRect(Uint8List pixels, int width, int height) {
  var minX = width;
  var minY = height;
  var maxX = -1;
  var maxY = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (pixels[(y * width + x) * 4 + 3] == 0) continue;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  if (maxX < 0) return null;
  return ui.Rect.fromLTRB(
    minX.toDouble(),
    minY.toDouble(),
    maxX + 1.0,
    maxY + 1.0,
  );
}

int _pixelAt(Uint8List pixels, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return (pixels[offset + 3] << 24) |
      (pixels[offset] << 16) |
      (pixels[offset + 1] << 8) |
      pixels[offset + 2];
}
