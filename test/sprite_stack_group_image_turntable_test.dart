import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpriteStackGroupImageTurntable', () {
    test('bakes yaw x steering, reuses each pose and falls back before warm-up',
        () async {
      final parent = SpriteStack.fromImage(
        await _solidImage(8, 8, 0xFFFF0000),
        sliceCount: 1,
      );
      final wheel = SpriteStack.fromImage(
        await _solidImage(4, 4, 0xFF0000FF),
        sliceCount: 1,
      );
      final group = SpriteStackGroup(
        parent,
        children: [
          SpriteStackChild(
              name: 'wheel', stack: wheel, offset: const ui.Offset(0, 2)),
        ],
      );
      final poses = SpriteStackGroupImageTurntable(
        group,
        buckets: 4,
        steerBuckets: 3,
        pitch: math.pi / 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );

      expect(poses.frameCount, 12);
      expect(poses.bakedFrameCount, 0);
      expect(poses.isReady, isFalse);
      expect(poses.imageFor(0, 0), isNull);

      // Before warm-up the draw falls back to a live group render, so the car
      // is never missing while the poses bake.
      final before = await _drawPose(poses, 0, 0);
      expect(_opaque(before), greaterThan(0));

      await poses.warmUp();
      expect(poses.bakedFrameCount, 12);
      expect(poses.isReady, isTrue);
      expect(poses.imageFor(0, 0), isNotNull);

      // Buckets are shared: same yaw and steering, same pose.
      expect(
        identical(poses.imageFor(0.01, 0), poses.imageFor(0, 0)),
        isTrue,
      );
      // And the children are left straight after the bake.
      expect(group.child('wheel')!.yaw, 0);

      // Full steering changes the pose; so does a different yaw at the same
      // steering.
      final straight = await _drawPose(poses, 0, 0);
      final locked = await _drawPose(poses, 0, 1);
      final turned = await _drawPose(poses, math.pi / 2, 0);
      expect(straight, isNot(equals(locked)));
      expect(straight, isNot(equals(turned)));

      poses.dispose();
      expect(poses.bakedFrameCount, 0);
      parent.dispose();
      wheel.dispose();
    });

    test('paintBounds is the rect the baked texture covers', () async {
      final parent = SpriteStack.fromImage(
        await _solidImage(8, 8, 0xFF00FF00),
        sliceCount: 1,
      );
      final wheel = SpriteStack.fromImage(
        await _solidImage(4, 4, 0xFF0000FF),
        sliceCount: 1,
      );
      final group = SpriteStackGroup(
        parent,
        children: [
          SpriteStackChild(
              name: 'wheel', stack: wheel, offset: const ui.Offset(6, 2)),
        ],
      );
      final poses = SpriteStackGroupImageTurntable(
        group,
        buckets: 4,
        steerBuckets: 3,
        pitch: math.pi / 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );
      await poses.warmUp();

      final frame = poses.imageFor(0, 0)!;
      // The image is drawn with its anchor at the ground point, so the rect it
      // covers at the origin is exactly what culling is given.
      final bounds = poses.paintBounds(0, 0);
      expect(bounds.width, frame.width.toDouble());
      expect(bounds.height, frame.height.toDouble());
      // Same for a steered pose: the wheels swing, so each pose has its own
      // box.
      final locked = poses.imageFor(0, 1)!;
      expect(poses.paintBounds(0, 1).width, locked.width.toDouble());
      expect(poses.paintBounds(0, 1).height, locked.height.toDouble());

      poses.dispose();
      parent.dispose();
      wheel.dispose();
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

Future<Uint8List> _drawPose(
  SpriteStackGroupImageTurntable poses,
  double yaw,
  double steer,
) async {
  final recorder = ui.PictureRecorder();
  poses.draw(ui.Canvas(recorder), const ui.Offset(32, 32), yaw, steer);
  final picture = recorder.endRecording();
  final image = await picture.toImage(64, 64);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

int _opaque(Uint8List pixels) {
  var n = 0;
  for (var i = 3; i < pixels.length; i += 4) {
    if (pixels[i] != 0) n++;
  }
  return n;
}
