import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/garage/car_spec.dart';
import 'package:sprite_stack_race/race/render/cached_group.dart';

/// Builds the F1 chassis + front wheels exactly like the car does.
Future<(SpriteStack, SpriteStack, SpriteStack, SpriteStackGroup)>
    _loadF1() async {
  final split = CarSpec.f1.wheels!;
  final chassis =
      await SpriteStack.load(split.chassis, sliceCount: CarSpec.f1.slices);
  final left = await SpriteStack.load(split.left, sliceCount: split.slices);
  final right = await SpriteStack.load(split.right, sliceCount: split.slices);
  final group = SpriteStackGroup(
    chassis,
    sockets: {
      'wheelFL': SpriteStackSocket(offset: split.leftOffset),
      'wheelFR': SpriteStackSocket(offset: split.rightOffset),
    },
    children: [
      SpriteStackChild(name: 'wheelFL', stack: left, socket: 'wheelFL'),
      SpriteStackChild(name: 'wheelFR', stack: right, socket: 'wheelFR'),
    ],
  );
  return (chassis, left, right, group);
}

Future<Uint8List> _render(CachedGroup cache, double yaw, double steer) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.translate(120, 120);
  cache.paint(canvas, yaw, steer);
  final picture = recorder.endRecording();
  final image = await picture.toImage(240, 240);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

int _opaque(Uint8List pixels) {
  var n = 0;
  for (var i = 3; i < pixels.length; i += 4) {
    if (pixels[i] > 0) n++;
  }
  return n;
}

void main() {
  testWidgets('a cached group bakes yaw x steering into images',
      (tester) async {
    await tester.runAsync(() async {
      final (chassis, left, right, group) = await _loadF1();
      final cache = CachedGroup(group, scale: 3, buckets: 4, steerBuckets: 3);
      expect(cache.frameCount, 12);
      expect(cache.bakedFrames, 0);

      await cache.bake();

      expect(cache.bakedFrames, 12);
      cache.dispose();
      chassis.dispose();
      left.dispose();
      right.dispose();
    });
  });

  testWidgets('the steering buckets really turn the front wheels',
      (tester) async {
    await tester.runAsync(() async {
      final (chassis, left, right, group) = await _loadF1();
      final cache = CachedGroup(group, scale: 3, buckets: 4, steerBuckets: 3);
      await cache.bake();

      final straight = await _render(cache, 0, 0);
      final locked = await _render(cache, 0, 1);

      expect(_opaque(straight), greaterThan(200));
      expect(_opaque(locked), greaterThan(200));
      // Same yaw, different steering: the chassis is identical, the wheels are
      // not, so the frames must differ somewhere.
      expect(straight, isNot(equals(locked)));

      cache.dispose();
      chassis.dispose();
      left.dispose();
      right.dispose();
    });
  });
}
