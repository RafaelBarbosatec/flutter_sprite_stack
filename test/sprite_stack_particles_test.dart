import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

const SpriteStackPoint _origin = SpriteStackPoint(0, 0, 0);

SpriteStackParticleSystem _system({
  int capacity = 32,
  int seed = 1,
  SpriteStackPoint gravity = _origin,
  double drag = 0,
}) =>
    SpriteStackParticleSystem(
      capacity: capacity,
      seed: seed,
      gravity: gravity,
      drag: drag,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpriteStackParticleSystem', () {
    test('the snapshot carries the fade fractions of the particle', () {
      final system = _system();
      system.emit(position: _origin, life: 1, fadeIn: 0.2, fadeOut: 0.4);
      final particle = system.particleAt(0);
      // Float32 storage: the fractions come back as close as a float holds.
      expect(particle.fadeIn, closeTo(0.2, 1e-6));
      expect(particle.fadeOut, closeTo(0.4, 1e-6));
      // A snapshot built by hand defaults to no fade at all.
      const bare = SpriteStackParticle(
        position: _origin,
        velocity: _origin,
        age: 0,
        life: 1,
        size: 1,
        color: Color(0xFFFFFFFF),
        angle: 0,
        stack: null,
        frame: 0,
      );
      expect(bare.fadeIn, 0);
      expect(bare.fadeOut, 0);
    });

    test('a particle lives its lifetime and then leaves the pool', () {
      final system = _system();
      system.emit(position: _origin, life: 1, fadeIn: 0, fadeOut: 0);
      expect(system.count, 1);
      expect(system.isEmpty, isFalse);

      system.update(0.5);
      expect(system.count, 1);
      expect(system.particleAt(0).age, closeTo(0.5, 1e-6));

      system.update(0.6);
      expect(system.count, 0);
      expect(system.isEmpty, isTrue);
    });

    test('gravity accelerates and drag decays the velocity', () {
      final system = _system(gravity: const SpriteStackPoint(0, 0, -10));
      system.emit(position: const SpriteStackPoint(0, 0, 10), life: 5);
      system.update(0.5);
      // v = -5 after the step, z = 10 - 2.5.
      expect(system.particleAt(0).position.z, closeTo(7.5, 1e-4));
      expect(system.particleAt(0).velocity.z, closeTo(-5, 1e-4));

      final dragged = _system(drag: 2);
      dragged.emit(
        position: _origin,
        velocity: const SpriteStackPoint(100, 0, 0),
        life: 5,
      );
      dragged.update(0.5);
      expect(
        dragged.particleAt(0).velocity.x,
        closeTo(100 * math.exp(-1), 1e-3),
      );
    });

    test('emit with scatter keeps the spread inside its cone', () {
      final system = _system(capacity: 200, seed: 3);
      system.emit(
        position: _origin,
        count: 200,
        scatter: 50,
        spread: 0.5,
        speedJitter: 0,
        life: 10,
      );
      // Cone around +Z of half-angle 0.5: z >= cos(0.5) * speed, and the
      // horizontal speed is at most sin(0.5) * speed.
      final minZ = 50 * math.cos(0.5);
      for (var i = 0; i < system.count; i++) {
        final v = system.particleAt(i).velocity;
        expect(v.length, closeTo(50, 1e-3));
        expect(v.z, greaterThanOrEqualTo(minZ - 1e-3));
      }
    });

    test('the spawn radius scatters on the ground plane, not in z', () {
      final system = _system(capacity: 100, seed: 5);
      system.emit(
        position: const SpriteStackPoint(10, 20, 30),
        count: 100,
        radius: 8,
        life: 10,
      );
      for (var i = 0; i < system.count; i++) {
        final p = system.particleAt(i).position;
        expect(p.z, closeTo(30, 1e-6));
        expect(math.sqrt(math.pow(p.x - 10, 2) + math.pow(p.y - 20, 2)),
            lessThanOrEqualTo(8.001));
      }
    });

    test('the same seed replays the same particles', () {
      List<String> run() {
        final system = _system(capacity: 64, seed: 42);
        system.emit(
          position: _origin,
          count: 20,
          scatter: 30,
          spread: 1.2,
          radius: 4,
          life: 2,
          size: 2,
          endSize: 5,
          spin: 3,
          color: const Color(0xFFFFAA00),
          endColor: const Color(0x00FF0000),
        );
        for (var i = 0; i < 10; i++) {
          system.update(0.05);
        }
        return <String>[
          for (var i = 0; i < system.count; i++)
            '${system.particleAt(i).position.x.toStringAsFixed(4)},'
                '${system.particleAt(i).position.y.toStringAsFixed(4)},'
                '${system.particleAt(i).position.z.toStringAsFixed(4)}',
        ];
      }

      expect(run(), run());
      expect(run(), isNot(equals(<String>[])));
    });

    test('a full pool recycles its oldest slots round-robin', () {
      final system = _system(capacity: 4);
      system.emit(position: _origin, count: 4, life: 10, scatter: 0);
      expect(system.count, 4);
      system.emit(
          position: const SpriteStackPoint(99, 0, 0),
          count: 4,
          life: 10,
          scatter: 0);
      expect(system.count, 4);
      // Every slot was replaced by the second emission.
      for (var i = 0; i < system.count; i++) {
        expect(system.particleAt(i).position.x, closeTo(99, 1e-6));
      }
    });

    test('size and colour ramp over the lifetime and alpha fades in and out',
        () {
      final system = _system();
      system.emit(
        position: _origin,
        life: 1,
        lifeJitter: 0,
        size: 2,
        endSize: 6,
        color: const Color(0xFFFF0000),
        endColor: const Color(0xFF0000FF),
        fadeIn: 0.2,
        fadeOut: 0.4,
      );
      system.update(0.1); // t = 0.1: half way into the fade in
      var p = system.particleAt(0);
      var argb = p.color.toARGB32();
      expect(p.size, closeTo(2 + 4 * 0.1, 1e-4));
      expect((argb >> 24) & 0xFF, closeTo(255 * 0.5, 12));
      expect((argb >> 16) & 0xFF, greaterThan(argb & 0xFF));

      system.update(0.4); // t = 0.5: full alpha, half way through the ramp
      p = system.particleAt(0);
      argb = p.color.toARGB32();
      expect(p.size, closeTo(4, 1e-3));
      expect((argb >> 24) & 0xFF, closeTo(255, 1));
      expect(((argb >> 16) & 0xFF) - (argb & 0xFF), inInclusiveRange(-2, 2));

      system.update(0.4); // t = 0.9: 0.1 of 0.4 fade out left
      p = system.particleAt(0);
      argb = p.color.toARGB32();
      expect((argb >> 24) & 0xFF, closeTo(255 * 0.25, 12));
      expect(argb & 0xFF, greaterThan((argb >> 16) & 0xFF));
    });

    test('paused freezes the simulation, clear empties it', () {
      final system = _system(gravity: const SpriteStackPoint(0, 0, -10));
      system.emit(position: const SpriteStackPoint(0, 0, 10), life: 5);
      system.paused = true;
      system.update(1);
      expect(system.particleAt(0).age, 0);
      expect(system.particleAt(0).position.z, closeTo(10, 1e-6));

      system.paused = false;
      system.clear();
      expect(system.count, 0);
      expect(() => system.particleAt(0), throwsRangeError);
    });

    test('revision moves with the simulation and stalls while paused', () {
      final system = _system();
      system.emit(position: _origin, life: 5);
      final afterEmit = system.revision;
      system.update(0.1);
      expect(system.revision, greaterThan(afterEmit));

      system.paused = true;
      final paused = system.revision;
      system.update(0.1);
      expect(system.revision, paused);
    });
  });

  group('SpriteStackScene.particles', () {
    test('the scene advances the system and counts what it paints', () async {
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0, distance: 100),
        background: const Color(0xFF000000),
        particles: _system(gravity: const SpriteStackPoint(0, 0, -10)),
      );
      scene.particles!.emit(
        position: _origin,
        count: 3,
        life: 2,
        size: 4,
        color: const Color(0xFFFF0000),
        fadeIn: 0,
        fadeOut: 0,
      );

      scene.update(0.5);
      expect(scene.particles!.particleAt(0).age, closeTo(0.5, 1e-6));
      expect(scene.particles!.particleAt(0).position.z, lessThan(0));

      final pixels = await _render(scene);
      expect(scene.stats.particles, 3);
      // The pixel particle lands on the projection of its world point.
      final screen = scene.projectPoint(
          scene.particles!.particleAt(0).position, const Size(200, 200))!;
      final argb = _pixelAt(pixels, 200, screen.dx.round(), screen.dy.round());
      expect(argb >> 24, 0xFF);
      expect((argb >> 16) & 0xFF, greaterThan(200));
      expect(argb & 0xFF, lessThan(40));
    });

    test('a particle with no scene around it paints through the scene',
        () async {
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0, distance: 100),
        background: const Color(0xFF000000),
        particles: _system(),
      );
      scene.particles!.emit(
        position: _origin,
        count: 1,
        life: 2,
        size: 6,
        color: const Color(0xFF00FF00),
        fadeIn: 0,
        fadeOut: 0,
      );
      final pixels = await _render(scene);
      expect(scene.stats.particles, 1);
      expect((_pixelAt(pixels, 200, 100, 100) >> 8) & 0xFF, greaterThan(200));
    });

    test('the still-frame cache notices the particle system moving', () {
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0, distance: 100),
        background: const Color(0xFF000000),
        particles: _system(),
      );
      scene.cacheStillFrames = true;
      scene.particles!.emit(position: _origin, life: 2, fadeIn: 0, fadeOut: 0);

      scene.paint(ui.Canvas(ui.PictureRecorder()), const ui.Size(200, 200));
      scene.paint(ui.Canvas(ui.PictureRecorder()), const ui.Size(200, 200));
      expect(scene.stillFrameHits, 1);

      // The simulation moved: the cached picture is stale and must not replay.
      scene.particles!.update(0.1);
      scene.paint(ui.Canvas(ui.PictureRecorder()), const ui.Size(200, 200));
      expect(scene.stillFrameHits, 1, reason: 'a moving system invalidates it');

      // Once the system has died back to empty, the frame is still again.
      scene.particles!.update(2);
      scene.paint(ui.Canvas(ui.PictureRecorder()), const ui.Size(200, 200));
      scene.paint(ui.Canvas(ui.PictureRecorder()), const ui.Size(200, 200));
      expect(scene.stillFrameHits, 2);
    });

    test('stack particles draw a stack and dissolve out by slices', () async {
      final stack = await _solidStack(0xFFFF00FF, sliceCount: 4);
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0.6, distance: 200),
        background: const Color(0xFF000000),
        particles: _system(capacity: 4),
      );
      scene.particles!.emit(
        position: _origin,
        count: 1,
        life: 1,
        lifeJitter: 0,
        size: 4,
        stack: stack,
        fadeIn: 0,
        fadeOut: 0.5,
      );
      final pixels = await _render(scene);
      expect(scene.stats.particles, 1);
      expect(_pixelAt(pixels, 200, 100, 100) >> 24, 0xFF);
      expect(_pixelAt(pixels, 200, 100, 100) >> 16 & 0xFF, greaterThan(200));

      // Half way through the fade-out the top slice is gone and the frame has
      // fewer lit pixels than the fresh one.
      scene.particles!.update(0.8);
      final fading = await _render(scene);
      expect(scene.stats.particles, 1);
      expect(_litPixels(fading, 200), lessThan(_litPixels(pixels, 200)));
    });
  });
}

Future<SpriteStack> _solidStack(int argb, {int sliceCount = 1}) async {
  const sliceHeight = 4;
  const sliceWidth = 4;
  final width = sliceWidth * sliceCount;
  final pixels = Uint8List(width * sliceHeight * 4);
  for (var i = 0; i < width * sliceHeight; i++) {
    final offset = i * 4;
    pixels[offset] = (argb >> 16) & 0xFF;
    pixels[offset + 1] = (argb >> 8) & 0xFF;
    pixels[offset + 2] = argb & 0xFF;
    pixels[offset + 3] = (argb >> 24) & 0xFF;
  }
  final image = await _decodeImage(pixels, width, sliceHeight);
  return SpriteStack.fromImage(image, sliceCount: sliceCount);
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

Future<Uint8List> _render(SpriteStackScene scene) async {
  const size = ui.Size(200, 200);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  scene.paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(200, 200);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

int _pixelAt(Uint8List pixels, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return (pixels[offset + 3] << 24) |
      (pixels[offset] << 16) |
      (pixels[offset + 1] << 8) |
      pixels[offset + 2];
}

/// Pixels that are not the opaque black background.
int _litPixels(Uint8List pixels, int width) {
  var lit = 0;
  for (var i = 0; i < width * width; i++) {
    if (pixels[i * 4] != 0 ||
        pixels[i * 4 + 1] != 0 ||
        pixels[i * 4 + 2] != 0) {
      lit++;
    }
  }
  return lit;
}
