import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

const ui.Size _size = ui.Size(200, 200);
const int _green = 0xFF00E000;
const int _red = 0xFFE00000;

void main() {
  late SpriteStack subjectStack;
  late SpriteStack propStack;

  setUpAll(() async {
    subjectStack = await _solidStack(_green, sliceCount: 8);
    // Tall enough to still cover the subject once the window's aim point is
    // projected: a prop closer to the eye sits lower on screen, and a short
    // block would end above the hole.
    propStack = await _solidStack(_red, sliceCount: 24);
  });

  group('SpriteStackSceneCutout.resolve', () {
    test('centres on the subject and follows it', () async {
      final scene = _scene();
      final subject = SpriteStackSceneObject(
        stack: subjectStack,
        position: const SpriteStackPoint(0, 0, 0),
      );
      final cutout = SpriteStackSceneCutout(
        subject: subject,
        subjectHeight: 8,
        radius: 40,
      );

      final first = cutout.resolve(scene, _size);
      expect(first, isNotNull);
      expect(
        first!.center,
        scene.projectPoint(const SpriteStackPoint(0, 0, 8), _size),
      );

      subject.position = const SpriteStackPoint(60, 0, 0);
      final moved = cutout.resolve(scene, _size);
      expect(
        moved!.center,
        scene.projectPoint(const SpriteStackPoint(60, 0, 8), _size),
      );
      expect(moved.center, isNot(first.center));
    });

    test('applies the screen offset', () async {
      final scene = _scene();
      final cutout = SpriteStackSceneCutout(
        center: const SpriteStackPoint(0, 0, 0),
        radius: 40,
        screenOffset: const ui.Offset(0, -24),
      );

      final window = cutout.resolve(scene, _size)!;
      final plain = scene.projectPoint(const SpriteStackPoint(0, 0, 0), _size)!;
      expect(window.center, plain + const ui.Offset(0, -24));
    });

    test('returns null when disabled', () async {
      final scene = _scene();
      final cutout = SpriteStackSceneCutout(
        center: const SpriteStackPoint(0, 0, 0),
        enabled: false,
      );
      expect(cutout.resolve(scene, _size), isNull);
    });

    test('returns null when the aim point is behind the camera', () async {
      final scene = _scene();
      final eye = scene.camera.basis.eye;
      final behind = SpriteStackPoint(eye.x, eye.y, eye.z + 400);
      final cutout = SpriteStackSceneCutout(center: behind);
      expect(cutout.resolve(scene, _size), isNull);
    });
  });

  group('SpriteStackScene cutout', () {
    test('cuts the prop between the camera and the subject', () async {
      final scene = _scene();
      final eye = scene.camera.basis.eye;
      final towardsEye = SpriteStackPoint(eye.x, eye.y, 0).normalized;
      final subject = SpriteStackSceneObject(
        stack: subjectStack,
        position: const SpriteStackPoint(0, 0, 0),
      );
      final prop = SpriteStackSceneObject(
        stack: propStack,
        position: towardsEye * 40,
      );
      scene.objects.addAll([subject, prop]);
      scene.cutout = SpriteStackSceneCutout(
        subject: subject,
        radius: 40,
      );

      await _render(scene);

      expect(scene.stats.cutouts, 1);

      scene.cutout = null;
      await _render(scene);
      expect(scene.stats.cutouts, 0);
    });

    test('never cuts a prop behind the subject', () async {
      final scene = _scene();
      final eye = scene.camera.basis.eye;
      final towardsEye = SpriteStackPoint(eye.x, eye.y, 0).normalized;
      final subject = SpriteStackSceneObject(
        stack: subjectStack,
        position: const SpriteStackPoint(0, 0, 0),
      );
      final prop = SpriteStackSceneObject(
        stack: propStack,
        position: towardsEye * -40,
      );
      scene.objects.addAll([subject, prop]);
      scene.cutout = SpriteStackSceneCutout(
        subject: subject,
        radius: 40,
      );

      await _render(scene);

      expect(scene.stats.cutouts, 0);
    });

    test('does not cut props that miss the window', () async {
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(
          yaw: 0,
          pitch: SpriteStack.defaultPitch,
          distance: 600,
          target: const SpriteStackPoint(0, 0, 20),
        ),
        zoom: 1,
        background: const ui.Color(0xFF000000),
      );
      final eye = scene.camera.basis.eye;
      final towardsEye = SpriteStackPoint(eye.x, eye.y, 0).normalized;
      final subject = SpriteStackSceneObject(
        stack: subjectStack,
        position: const SpriteStackPoint(0, 0, 0),
      );
      // Nearer than the subject — so depth alone would allow a cut — but far
      // off to the side of the window.
      final sideways = SpriteStackPoint(towardsEye.y, -towardsEye.x, 0);
      final prop = SpriteStackSceneObject(
        stack: propStack,
        position: sideways * 200,
      );
      scene.objects.addAll([subject, prop]);
      scene.cutout = SpriteStackSceneCutout(
        subject: subject,
        radius: 40,
      );

      final pixels = await _render(scene, size: const ui.Size(400, 400));

      expect(scene.stats.cutouts, 0);
      expect(pixels, isNotEmpty);
    });

    test('the hole reveals the subject behind the prop', () async {
      final scene = _scene();
      final eye = scene.camera.basis.eye;
      final towardsEye = SpriteStackPoint(eye.x, eye.y, 0).normalized;
      final subject = SpriteStackSceneObject(
        stack: subjectStack,
        position: const SpriteStackPoint(0, 0, 0),
        scale: 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );
      final prop = SpriteStackSceneObject(
        stack: propStack,
        position: towardsEye * 40,
        scale: 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );
      scene.objects.addAll([subject, prop]);

      final cutout = SpriteStackSceneCutout(
        subject: subject,
        subjectHeight: 8,
        radius: 40,
        feather: 0.4,
      );
      final window = cutout.resolve(scene, _size)!;

      final blocked = await _render(scene);
      final blockedPixel = _pixelAt(blocked, window.center);

      scene.cutout = cutout;
      final punched = await _render(scene);
      final punchedPixel = _pixelAt(punched, window.center);

      expect(blockedPixel, isNot(punchedPixel));
      expect(_redOf(blockedPixel), greaterThan(200));
      expect(_greenOf(blockedPixel), lessThan(60));
      expect(_greenOf(punchedPixel), greaterThan(150));
    });

    test('fade lets the subject through, dimmer than a hole', () async {
      final scene = _scene();
      final eye = scene.camera.basis.eye;
      final towardsEye = SpriteStackPoint(eye.x, eye.y, 0).normalized;
      final subject = SpriteStackSceneObject(
        stack: subjectStack,
        position: const SpriteStackPoint(0, 0, 0),
        scale: 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );
      final prop = SpriteStackSceneObject(
        stack: propStack,
        position: towardsEye * 40,
        scale: 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );
      scene.objects.addAll([subject, prop]);
      final cutout = SpriteStackSceneCutout(
        subject: subject,
        subjectHeight: 8,
        radius: 40,
        mode: SpriteStackCutoutMode.fade,
        fadeOpacity: 0.25,
      );
      final window = cutout.resolve(scene, _size)!;

      final blocked = _pixelAt(await _render(scene), window.center);
      scene.cutout = cutout;
      final faded = _pixelAt(await _render(scene), window.center);

      expect(_redOf(faded), lessThan(_redOf(blocked)));
      expect(_redOf(faded), greaterThan(0));
      expect(_greenOf(faded), greaterThan(_greenOf(blocked)));
    });

    test('still-frame cache repaints when a fixed centre moves', () async {
      final scene = _scene();
      final prop = SpriteStackSceneObject(
        stack: propStack,
        position: const SpriteStackPoint(0, 0, 0),
        scale: 2,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );
      scene.objects.add(prop);
      final cutout = SpriteStackSceneCutout(
        center: const SpriteStackPoint(0, 0, 20),
        radius: 20,
      );
      scene
        ..cutout = cutout
        ..cacheStillFrames = true;

      final window = cutout.resolve(scene, _size)!;
      final first = _pixelAt(await _render(scene), window.center);
      // Same key twice: the scene records and replays the identical frame.
      await _render(scene);
      expect(scene.stillFrameHits, greaterThan(0));

      cutout.center = const SpriteStackPoint(300, 0, 20);
      final third = _pixelAt(await _render(scene), window.center);

      expect(first, isNot(third));
    });

    test('pixel style dithers the hole instead of blending it', () async {
      // A wall wide and tall enough that the whole window sits on it; aiming
      // half-way up keeps the disc clear of the base.
      final wallStack = await _solidStack(_red, sliceCount: 40, sliceWidth: 40);
      final scene = _scene();
      scene.objects.add(
        SpriteStackSceneObject(
          stack: wallStack,
          position: const SpriteStackPoint(0, 0, 0),
          scale: 4,
          outline: false,
          shadow: SpriteStackShadowMode.none,
        ),
      );

      SpriteStackSceneCutout cutout(SpriteStackCutoutStyle style) =>
          SpriteStackSceneCutout(
            center: const SpriteStackPoint(0, 0, 20),
            radius: 20,
            feather: 0.6,
            style: style,
            pixelSize: 2,
          );

      final window =
          cutout(SpriteStackCutoutStyle.pixel).resolve(scene, _size)!;

      // Without a cutout the wall covers the whole ring.
      final blocked = _ring(await _render(scene), window);
      expect(blocked.every(_isRed), isTrue);

      // The soft edge blends the prop with the background inside the ring...
      scene.cutout = cutout(SpriteStackCutoutStyle.soft);
      final soft = _ring(await _render(scene), window);
      expect(
        soft.any((c) => _redOf(c) > 40 && _redOf(c) < 190),
        isTrue,
        reason: 'the gradient should leave partly transparent pixels',
      );

      // ...while the dither leaves every cell either whole or gone.
      scene.cutout = cutout(SpriteStackCutoutStyle.pixel);
      final dithered = _ring(await _render(scene), window);
      expect(dithered.every((c) => _isRed(c) || _isBlack(c)), isTrue);
      expect(dithered.where(_isRed), isNotEmpty);
      expect(dithered.where(_isBlack), isNotEmpty);
      // The core of the window is fully cut.
      expect(
        _isBlack(_pixelAt(await _render(scene), window.center)),
        isTrue,
      );
    });

    test('still-frame cache notices a cutout style change', () async {
      final wallStack = await _solidStack(_red, sliceCount: 40, sliceWidth: 40);
      final scene = _scene();
      scene.objects.add(
        SpriteStackSceneObject(
          stack: wallStack,
          position: const SpriteStackPoint(0, 0, 0),
          scale: 4,
          outline: false,
          shadow: SpriteStackShadowMode.none,
        ),
      );
      final cutout = SpriteStackSceneCutout(
        center: const SpriteStackPoint(0, 0, 20),
        radius: 20,
        feather: 0.6,
        pixelSize: 2,
      );
      final window = cutout.resolve(scene, _size)!;
      scene
        ..cutout = cutout
        ..cacheStillFrames = true;

      await _render(scene);
      cutout.style = SpriteStackCutoutStyle.pixel;
      final dithered = _ring(await _render(scene), window);

      expect(scene.stillFrameHits, 0);
      expect(dithered.every((c) => _isRed(c) || _isBlack(c)), isTrue);
    });
  });
}

SpriteStackScene _scene() => SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: 0,
        pitch: SpriteStack.defaultPitch,
        distance: 600,
        target: const SpriteStackPoint(0, 0, 20),
      ),
      zoom: 1,
      background: const ui.Color(0xFF000000),
    );

Future<SpriteStack> _solidStack(
  int argb, {
  int sliceCount = 1,
  int sliceWidth = 4,
}) async {
  const sliceHeight = 4;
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

Future<Uint8List> _render(
  SpriteStackScene scene, {
  ui.Size size = _size,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  scene.paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

int _pixelAt(Uint8List pixels, ui.Offset point) {
  final width = _size.width.toInt();
  final x = point.dx.round().clamp(0, width - 1);
  final y = point.dy.round().clamp(0, _size.height.toInt() - 1);
  final offset = (y * width + x) * 4;
  return (pixels[offset + 3] << 24) |
      (pixels[offset] << 16) |
      (pixels[offset + 1] << 8) |
      pixels[offset + 2];
}

int _redOf(int argb) => (argb >> 16) & 0xFF;

int _greenOf(int argb) => (argb >> 8) & 0xFF;

/// Samples a few circles inside the window, from [from] to [to] of the radius.
List<int> _ring(
  Uint8List pixels,
  SpriteStackCutoutWindow window, {
  double from = 0.5,
  double to = 0.9,
  int samples = 180,
}) {
  final colors = <int>[];
  for (var i = 0; i < samples; i++) {
    final angle = i * 2 * math.pi / samples;
    for (final t in [from, (from + to) / 2, to]) {
      final point = window.center +
          ui.Offset(math.cos(angle), math.sin(angle)) * (window.radius * t);
      colors.add(_pixelAt(pixels, point));
    }
  }
  return colors;
}

bool _isRed(int argb) => _redOf(argb) > 200 && _greenOf(argb) < 60;

bool _isBlack(int argb) =>
    _redOf(argb) < 40 && _greenOf(argb) < 40 && (argb & 0xFF) < 40;
