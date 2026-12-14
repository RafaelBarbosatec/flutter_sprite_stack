import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/render/cached_stack.dart';

void main() {
  testWidgets('a cached stack bakes every bucket into an image',
      (tester) async {
    await tester.runAsync(() async {
      final stack = await SpriteStack.load(
        'sprites/house/slices.png',
        sliceCount: 29,
      );
      final cache = CachedStack(stack, scale: 2, buckets: 4);
      expect(cache.bakedBuckets, 0);

      await cache.bake();

      expect(cache.isBaked, isTrue);
      expect(cache.bakedBuckets, 4);

      cache.dispose();
      stack.dispose();
    });
  });

  testWidgets('the baked image really draws the sprite', (tester) async {
    await tester.runAsync(() async {
      final stack = await SpriteStack.load(
        'sprites/house/slices.png',
        sliceCount: 29,
      );
      final cache = CachedStack(stack, scale: 2, buckets: 4);
      await cache.bake();

      // Paint into a 240x240 frame with the ground point at the centre.
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.translate(120, 120);
      cache.paint(canvas, 0);
      final picture = recorder.endRecording();
      final image = await picture.toImage(240, 240);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);

      expect(data, isNotNull);
      final pixels = data!.buffer.asUint8List();
      expect(_opaquePixels(pixels), greaterThan(200));

      image.dispose();
      picture.dispose();
      cache.dispose();
      stack.dispose();
    });
  });

  testWidgets('bakeYaw rasterises only the bucket a fixed prop uses',
      (tester) async {
    await tester.runAsync(() async {
      final stack = await SpriteStack.load(
        'sprites/house/slices.png',
        sliceCount: 29,
      );
      final cache = CachedStack(stack, scale: 2, buckets: 8);

      await cache.bakeYaw(0);

      expect(cache.bakedBuckets, 1);
      expect(cache.isBaked, isFalse);

      // A second call for the same bucket must not rasterise it again.
      await cache.bakeYaw(0);
      expect(cache.bakedBuckets, 1);

      cache.dispose();
      stack.dispose();
    });
  });
}

int _opaquePixels(Uint8List rgba) {
  var opaque = 0;
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] != 0) opaque++;
  }
  return opaque;
}
