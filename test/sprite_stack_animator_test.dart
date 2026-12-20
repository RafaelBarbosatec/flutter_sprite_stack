import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpriteStackAnimator', () {
    test('plays the active clip and switches stacks with play', () async {
      final idleStack = await _stack(frames: 3);
      final runStack = await _stack(frames: 4);
      final player = SpriteStackAnimator({
        'idle': SpriteStackClip(idleStack, frameDuration: 0.1),
        'run': SpriteStackClip(runStack, frameDuration: 0.05),
      });

      expect(player.clip, 'idle');
      expect(player.stack, same(idleStack));
      expect(player.frame, 0);
      expect(player.isPlaying, isTrue);

      player.update(0.1);
      expect(player.frame, 1);

      player.play('run');
      expect(player.clip, 'run');
      expect(player.stack, same(runStack));
      expect(player.frame, 0);

      player.update(0.05);
      expect(player.frame, 1);
      player.update(0.05);
      expect(player.frame, 2);
      player.update(0.05);
      expect(player.frame, 3);
      // The fourth step wraps back to the first frame.
      player.update(0.05);
      expect(player.frame, 0);
    });

    test('play on the running clip keeps its clock, restart rewinds', () async {
      final stack = await _stack(frames: 4);
      final player = SpriteStackAnimator({
        'idle': SpriteStackClip(stack, frameDuration: 0.1),
        'run': SpriteStackClip(stack, frameDuration: 0.05),
      });

      player.update(0.1);
      player.update(0.1);
      expect(player.frame, 2);

      // Calling play with the clip already running only resumes it.
      player.play('idle');
      expect(player.frame, 2);

      player.update(0.1);
      expect(player.frame, 3);

      player.play('idle', restart: true);
      expect(player.frame, 0);
    });

    test('a clip can be a frame range of one stack', () async {
      final sheet = await _stack(frames: 10);
      final player = SpriteStackAnimator({
        'idle': SpriteStackClip(
          sheet,
          firstFrame: 0,
          frameCount: 4,
          frameDuration: 0.1,
        ),
        'run': SpriteStackClip(
          sheet,
          firstFrame: 4,
          frameCount: 6,
          frameDuration: 0.1,
        ),
      });

      player.update(0.1);
      player.update(0.1);
      player.update(0.1);
      expect(player.frame, 3);
      // The idle clip wraps to its own first frame, not to frame 4.
      player.update(0.1);
      expect(player.frame, 0);

      player.play('run');
      expect(player.frame, 4);
      player.update(0.1);
      expect(player.frame, 5);
      player.update(0.1);
      expect(player.frame, 6);
    });

    test('a non-looping clip finishes once and can hand over', () async {
      final idleStack = await _stack(frames: 2);
      final attackStack = await _stack(frames: 3);
      final completions = <String>[];
      final player = SpriteStackAnimator({
        'idle': SpriteStackClip(idleStack, frameDuration: 0.1),
        'attack': SpriteStackClip(
          attackStack,
          frameDuration: 0.05,
          loop: false,
        ),
      });
      player.onComplete = (clip) {
        completions.add(clip);
        player.play('idle');
      };

      player.play('attack');
      player.update(1);

      expect(completions, ['attack']);
      // The callback switched clips, so the player is running again.
      expect(player.clip, 'idle');
      expect(player.isPlaying, isTrue);
      expect(player.isFinished, isFalse);

      // A finished clip reports once, never twice.
      player.update(1);
      expect(completions, ['attack']);
    });

    test('a finished non-looping clip restarts on play', () async {
      final stack = await _stack(frames: 3);
      final player = SpriteStackAnimator({
        'attack': SpriteStackClip(
          stack,
          frameDuration: 0.1,
          loop: false,
        ),
      });

      player.update(1);
      expect(player.isFinished, isTrue);
      expect(player.isPlaying, isFalse);
      expect(player.frame, 2);

      player.play('attack');
      expect(player.isFinished, isFalse);
      expect(player.isPlaying, isTrue);
      expect(player.frame, 0);
    });

    test('pingPong and onFrame report the clip frames', () async {
      final stack = await _stack(frames: 12);
      final changed = <int>[];
      final player = SpriteStackAnimator({
        'run': SpriteStackClip(
          stack,
          firstFrame: 4,
          frameCount: 4,
          frameDuration: 0.1,
          pingPong: true,
        ),
      }, clip: 'run');
      player.onFrame = changed.add;

      final seen = <int>[];
      for (var i = 0; i < 7; i++) {
        seen.add(player.frame);
        player.update(0.1);
      }

      expect(seen, [4, 5, 6, 7, 6, 5, 4]);
      expect(changed, [5, 6, 7, 6, 5, 4, 5]);
    });

    test('stacks lists the distinct stacks in clip order', () async {
      final a = await _stack(frames: 2);
      final b = await _stack(frames: 3);
      final player = SpriteStackAnimator({
        'idle': SpriteStackClip(a),
        'run': SpriteStackClip(b),
        'fast': SpriteStackClip(a, firstFrame: 1, frameCount: 1),
      });

      expect(player.stacks, hasLength(2));
      expect(player.stacks[0], same(a));
      expect(player.stacks[1], same(b));
    });

    test('play, stop and reset control playback', () async {
      final stack = await _stack(frames: 4);
      final player = SpriteStackAnimator({
        'idle': SpriteStackClip(stack, frameDuration: 0.1),
      });

      player.update(0.1);
      player.stop();
      player.update(0.5);
      expect(player.frame, 1);

      player.play('idle');
      player.update(0.1);
      expect(player.frame, 2);

      player.reset();
      expect(player.frame, 0);
      expect(player.isPlaying, isFalse);
      expect(player.isFinished, isFalse);
    });

    test('rejects an empty map, an unknown clip and bad ranges', () async {
      final stack = await _stack(frames: 3);
      final clip = SpriteStackClip(stack);

      expect(() => SpriteStackAnimator({}), throwsArgumentError);
      expect(
        () => SpriteStackAnimator({'idle': clip}, clip: 'run'),
        throwsArgumentError,
      );
      final player = SpriteStackAnimator({'idle': clip});
      expect(() => player.play('run'), throwsArgumentError);

      expect(
        () => SpriteStackClip(stack, firstFrame: -1),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => SpriteStackClip(stack, frameCount: 0),
        throwsA(isA<AssertionError>()),
      );
      // Three frames cannot hold a clip starting at frame 2 with two frames.
      expect(
        () => SpriteStackClip(stack, firstFrame: 2, frameCount: 2),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => SpriteStackClip(stack, frameDuration: 0),
        throwsA(isA<AssertionError>()),
      );
    });
  });
}

Future<SpriteStack> _stack({int frames = 1}) async {
  const width = 4;
  final height = 4 * frames;
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    pixels[i * 4] = 0xFF;
    pixels[i * 4 + 3] = 0xFF;
  }
  final image = await _decodeImage(pixels, width, height);
  return SpriteStack.fromImage(image, sliceCount: 1, frameCount: frames);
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
