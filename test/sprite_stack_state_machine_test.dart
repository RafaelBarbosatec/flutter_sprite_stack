import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpriteStackStateMachine', () {
    late SpriteStack idleStack;
    late SpriteStack runStack;
    late SpriteStack attackStack;

    setUp(() async {
      idleStack = await _stack(frames: 2);
      runStack = await _stack(frames: 4);
      attackStack = await _stack(frames: 3);
    });

    tearDown(() {
      idleStack.dispose();
      runStack.dispose();
      attackStack.dispose();
    });

    SpriteStackAnimator animator() => SpriteStackAnimator({
          'idle': SpriteStackClip(idleStack, frameDuration: 0.1),
          'run': SpriteStackClip(runStack, frameDuration: 0.1),
          'attack': SpriteStackClip(
            attackStack,
            frameDuration: 0.1,
            loop: false,
          ),
        });

    SpriteStackStateMachine hero(SpriteStackAnimator animator) =>
        SpriteStackStateMachine(animator)
          ..addState('idle')
          ..addState('run')
          ..addState('attack', speed: 2)
          ..addTransition('idle', 'run', when: (m) => m.isTrue('moving'))
          ..addTransition('run', 'idle', when: (m) => !m.isTrue('moving'))
          ..addTransition('idle', 'attack', onTrigger: 'attack')
          ..addTransition('attack', 'idle', onComplete: true);

    test('enters the initial state on the first update', () async {
      final anim = animator();
      final machine = hero(anim);

      expect(machine.state, isNull);
      machine.update(0.1);
      expect(machine.state, 'idle');
      expect(anim.clip, 'idle');
      expect(machine.stack, same(idleStack));
      // The animator was stepped after the state entered its clip.
      expect(machine.frame, 1);
      expect(machine.isPlaying, isTrue);
      expect(machine.isFinished, isFalse);
    });

    test('a guarded transition follows a parameter', () async {
      final anim = animator();
      final machine = hero(anim);
      machine.update(0.1);
      expect(machine.state, 'idle');

      machine.setParameter('moving', true);
      machine.update(0.01);
      expect(machine.state, 'run');
      expect(anim.clip, 'run');

      machine.setParameter('moving', false);
      machine.update(0.01);
      expect(machine.state, 'idle');
      expect(anim.clip, 'idle');

      // isTrue only accepts a boolean true; number reads numbers.
      machine.setParameter('moving', 1);
      expect(machine.isTrue('moving'), isFalse);
      expect(machine.number('moving'), 1);
      machine.removeParameter('moving');
      expect(machine.isTrue('moving'), isFalse);
      expect(machine.parameter('moving'), isNull);
    });

    test('a trigger fires once and is cleared', () async {
      final anim = animator();
      final machine = hero(anim);
      machine.update(0.1);

      machine.trigger('attack');
      expect(machine.isTriggered('attack'), isTrue);
      machine.update(0.01);
      expect(machine.state, 'attack');
      expect(anim.clip, 'attack');
      expect(machine.isTriggered('attack'), isFalse);

      // The attack state carries speed 2 on the animator.
      expect(anim.speed, 2);
      // A second update does not retrigger it.
      machine.update(0.01);
      expect(machine.state, 'attack');
    });

    test('onComplete returns to idle when the one-shot ends', () async {
      final anim = animator();
      final machine = hero(anim);
      machine.update(0.1);
      machine.trigger('attack');
      machine.update(0.01);
      expect(machine.state, 'attack');

      // Three frames at 0.1 s and speed 2 (0.05 s each): 1 s finishes it.
      machine.update(1);
      expect(machine.state, 'idle');
      expect(anim.clip, 'idle');
      expect(anim.speed, 1);
      expect(anim.isFinished, isFalse);
    });

    test('the first matching transition wins, one per update', () async {
      final anim = animator();
      final machine = SpriteStackStateMachine(anim)
        ..addState('idle')
        ..addState('run')
        ..addState('attack')
        ..addTransition('idle', 'run', when: (m) => m.isTrue('moving'))
        ..addTransition('idle', 'attack', onTrigger: 'go')
        ..addTransition('run', 'attack', onTrigger: 'go');

      machine
        ..setParameter('moving', true)
        ..trigger('go');
      machine.update(0.01);
      // idle -> run is declared before idle -> attack, and the machine takes
      // at most one transition per update.
      expect(machine.state, 'run');
      // Triggers are one-shot and cleared at the end of the update.
      expect(machine.isTriggered('go'), isFalse);
      machine.update(0.01);
      expect(machine.state, 'run');
    });

    test('a state sets the animator speed and reverse', () async {
      final anim = animator();
      final machine = SpriteStackStateMachine(anim)
        ..addState('idle')
        ..addState('rewind', clip: 'attack', speed: 2, reverse: true)
        ..addTransition('idle', 'rewind', onTrigger: 'back');

      machine.update(0.1);
      machine.trigger('back');
      machine.update(0.01);

      expect(machine.state, 'rewind');
      expect(anim.speed, 2);
      expect(anim.reverse, isTrue);
      // A reversed one-shot starts on its last frame (frame 2 of the clip).
      expect(machine.frame, 2);
    });

    test('rejects unknown clips, duplicate states and unguarded transitions',
        () async {
      final anim = animator();
      expect(
        () => SpriteStackStateMachine(anim)..addState('walk'),
        throwsArgumentError,
      );
      expect(() => SpriteStackStateMachine(anim).update(0.1), throwsStateError);

      final machine = SpriteStackStateMachine(anim)..addState('idle');
      expect(() => machine.addState('idle'), throwsArgumentError);
      expect(
        () => machine.addState('other', clip: 'missing'),
        throwsArgumentError,
      );
      expect(() => machine.addState('slow', speed: 0), throwsArgumentError);
      expect(
        () => machine.addTransition('idle', 'nope', onTrigger: 'x'),
        throwsArgumentError,
      );
      expect(
        () => machine.addTransition('idle', 'idle'),
        throwsArgumentError,
        reason: 'a transition needs a condition',
      );
    });

    test('implements SpriteStackFramePlayer so the scene can drive it',
        () async {
      final anim = animator();
      final machine = hero(anim);
      final object = SpriteStackSceneObject(
        stack: idleStack,
        animation: machine,
      );
      final scene = SpriteStackScene(objects: [object]);

      machine.setParameter('moving', true);
      scene.update(0.1);

      expect(machine.state, 'run');
      expect(object.stack, same(runStack));
      expect(object.frame, machine.frame);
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
