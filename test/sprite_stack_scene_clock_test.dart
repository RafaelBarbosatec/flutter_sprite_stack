import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SpriteStack still;
  late SpriteStack frames;

  setUpAll(() async {
    still = await _stack(width: 4, height: 4);
    // Three stacked frames of 4x4, so `frameCount` is real.
    frames = await _stack(width: 4, height: 12, frameCount: 3);
  });

  tearDownAll(() {
    still.dispose();
    frames.dispose();
  });

  group('SpriteStackScene.update', () {
    test('accumulates the scene clock and every prop clock', () {
      final scene = SpriteStackScene();
      final a = SpriteStackSceneObject(stack: still);
      final b = SpriteStackSceneObject(stack: still);
      scene.objects.addAll([a, b]);

      scene.update(0.25);
      scene.update(0.5);

      expect(scene.time, closeTo(0.75, 1e-12));
      expect(a.time, closeTo(0.75, 1e-12));
      expect(b.time, closeTo(0.75, 1e-12));
    });

    test('ignores zero, negative and non-finite deltas', () {
      final scene = SpriteStackScene();
      final object = SpriteStackSceneObject(stack: still);
      scene.objects.add(object);

      scene.update(0);
      scene.update(-1);
      scene.update(double.nan);
      scene.update(double.infinity);

      expect(scene.time, 0);
      expect(object.time, 0);
    });

    test('steps the prop animation and copies its frame', () {
      final animation = SpriteStackAnimation(frames, frameDuration: 0.1);
      final object =
          SpriteStackSceneObject(stack: frames, animation: animation);
      final scene = SpriteStackScene()..objects.add(object);

      expect(object.frame, 0);

      scene.update(0.1);
      expect(object.frame, 1);

      scene.update(0.1);
      expect(object.frame, 2);
    });

    test('a prop without an animation keeps the frame you set', () {
      final object = SpriteStackSceneObject(stack: frames, frame: 2);
      final scene = SpriteStackScene()..objects.add(object);

      scene.update(1);

      expect(object.frame, 2);
    });

    test('an animator swaps the prop stack when the clip changes', () async {
      final idle = await _stack(width: 4, height: 4);
      final run = await _stack(width: 4, height: 8, frameCount: 2);
      addTearDown(() {
        idle.dispose();
        run.dispose();
      });
      final animator = SpriteStackAnimator({
        'idle': SpriteStackClip(idle, frameDuration: 0.1),
        'run': SpriteStackClip(run, frameDuration: 0.05),
      });
      final object = SpriteStackSceneObject(stack: idle, animation: animator);
      final scene = SpriteStackScene()..objects.add(object);

      scene.update(0.1);
      expect(object.stack, same(idle));
      expect(object.frame, 0);

      animator.play('run');
      scene.update(0.05);
      expect(object.stack, same(run));
      expect(object.frame, 1);

      animator.play('idle');
      scene.update(0.01);
      expect(object.stack, same(idle));
      expect(object.frame, 0);
    });

    test('an empty scene still advances the clock', () {
      final scene = SpriteStackScene();

      scene.update(0.4);

      expect(scene.time, closeTo(0.4, 1e-12));
    });
  });
}

Future<SpriteStack> _stack({
  required int width,
  required int height,
  int frameCount = 1,
}) async {
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    final offset = i * 4;
    pixels[offset] = 0xFF;
    pixels[offset + 3] = 0xFF;
  }
  final image = await _decodeImage(pixels, width, height);
  return SpriteStack.fromImage(image, sliceCount: 1, frameCount: frameCount);
}

Future<ui.Image> _decodeImage(Uint8List pixels, int width, int height) {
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
