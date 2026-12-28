import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/painting.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opaque green: the shadow colour these tests look for.
const Color _kShadow = Color(0xFF00FF00);

const Size _size = Size(200, 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('shadowAnchor: ground', () {
    test('keeps the shadow on the floor while the body lifts', () async {
      final stack = await _solidStack(const Color(0xFFFFFFFF));
      final scene = _scene();
      final object = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(0, 0, 60),
        scale: 3,
        outline: false,
        shadowColor: _kShadow,
      );
      scene.objects.add(object);

      // Default: the shadow travels with the body.
      final lifted = await _render(scene);
      final liftedShadow = _greenBounds(lifted);
      expect(liftedShadow, isNotNull);
      final groundPoint =
          scene.projectPoint(const SpriteStackPoint(0, 0, 0), _size)!;
      expect(liftedShadow!.center.dy, lessThan(groundPoint.dy - 20));

      object.shadowAnchor = SpriteStackShadowAnchor.ground;
      final grounded = await _render(scene);
      final shadow = _greenBounds(grounded);
      final body = _whiteBounds(grounded);
      final bodyPoint =
          scene.projectPoint(const SpriteStackPoint(0, 0, 60), _size)!;

      expect(shadow, isNotNull);
      expect(body, isNotNull);
      // The body stays up...
      expect(body!.center.dy, closeTo(bodyPoint.dy, 12));
      // ...and the shadow lands on the ground under it (plus the default
      // (2, 3) art-pixel light offset, scaled by 3).
      expect(shadow!.center.dy, closeTo(groundPoint.dy + 9, 14));

      stack.dispose();
    });

    test('shadowHeightFalloff shrinks and fades the shadow', () async {
      final stack = await _solidStack(const Color(0xFFFFFFFF));
      final scene = _scene();
      final object = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(0, 0, 60),
        scale: 3,
        outline: false,
        shadowColor: _kShadow,
        shadowAnchor: SpriteStackShadowAnchor.ground,
      );
      scene.objects.add(object);

      final plain = await _render(scene);
      final plainBox = _greenBounds(plain)!;
      final plainPeak = _maxShadowGreen(plain);

      object.shadowHeightFalloff = 0.01; // 1 / (1 + 0.6) = 0.625
      final faded = await _render(scene);
      final fadedBox = _greenBounds(faded)!;
      final fadedPeak = _maxShadowGreen(faded);

      expect(fadedBox.width, lessThan(plainBox.width));
      expect(fadedBox.height, lessThan(plainBox.height));
      expect(fadedPeak, lessThan(plainPeak));
      expect(fadedPeak, greaterThan(80),
          reason: 'still a shadow, just lighter');

      stack.dispose();
    });

    test('the falloff is ignored while the shadow travels with the prop',
        () async {
      final stack = await _solidStack(const Color(0xFFFFFFFF));
      final scene = _scene();
      final object = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(0, 0, 60),
        scale: 3,
        outline: false,
        shadowColor: _kShadow,
      );
      scene.objects.add(object);

      final before = await _render(scene);
      object.shadowHeightFalloff = 0.05;
      final after = await _render(scene);

      expect(listEquals(before, after), isTrue);
      stack.dispose();
    });

    test('the still-frame cache hashes the anchor and the falloff', () async {
      final stack = await _solidStack(const Color(0xFFFFFFFF));
      final scene = _scene();
      final object = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(0, 0, 60),
        scale: 3,
        outline: false,
        shadowColor: _kShadow,
        shadowAnchor: SpriteStackShadowAnchor.ground,
      );
      scene
        ..objects.add(object)
        ..cacheStillFrames = true;

      await _render(scene);
      await _render(scene);
      expect(scene.stillFrameHits, 1);

      object.shadowHeightFalloff = 0.01;
      await _render(scene);
      expect(scene.stillFrameHits, 1,
          reason: 'a different falloff is a new frame');
      await _render(scene);
      expect(scene.stillFrameHits, 2);

      object.shadowAnchor = SpriteStackShadowAnchor.prop;
      await _render(scene);
      expect(scene.stillFrameHits, 2,
          reason: 'a different anchor is a new frame');

      stack.dispose();
    });

    test('a nearer prop still covers the shadow on the ground', () async {
      final stack = await _solidStack(const Color(0xFFFFFFFF));
      final scene = _scene()..shadowOffset = Offset.zero;
      final lifted = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(0, 0, 60),
        scale: 3,
        outline: false,
        shadowColor: _kShadow,
        shadowAnchor: SpriteStackShadowAnchor.ground,
      );
      final eye = scene.camera.basis.eye;
      final towardsEye = SpriteStackPoint(eye.x, eye.y, 0).normalized;
      final blocker = SpriteStackSceneObject(
        stack: await _solidStack(const Color(0xFF0000FF), width: 8, slices: 16),
        position: towardsEye * 30,
        scale: 3,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      );
      scene.objects.addAll([blocker, lifted]);

      final pixels = await _render(scene);

      // The shadow sorts at its ground point, behind the blocker that stands
      // between it and the eye, so no green is left showing.
      expect(_greenCount(pixels), lessThan(5));

      stack.dispose();
      blocker.stack.dispose();
    });
  });

  group('SpriteStackShadowMode', () {
    test('only draws the footprint and nothing else, on both paths', () async {
      for (final stack in await _bothStacks()) {
        final pixels = await _renderMode(stack, SpriteStackShadowMode.only);
        expect(_greenBounds(pixels), isNotNull, reason: 'the shadow drew');
        expect(_whiteBounds(pixels), isNull, reason: 'no slices drew');
        stack.dispose();
      }
    });

    test('cast draws the prop and its shadow, on both paths', () async {
      for (final stack in await _bothStacks()) {
        final pixels = await _renderMode(stack, SpriteStackShadowMode.cast);
        expect(_greenBounds(pixels), isNotNull, reason: 'the shadow drew');
        expect(_whiteBounds(pixels), isNotNull, reason: 'the prop drew');
        stack.dispose();
      }
    });

    test('none draws the prop and no shadow, on both paths', () async {
      for (final stack in await _bothStacks()) {
        final pixels = await _renderMode(stack, SpriteStackShadowMode.none);
        expect(_greenBounds(pixels), isNull, reason: 'no shadow drew');
        expect(_whiteBounds(pixels), isNotNull, reason: 'the prop drew');
        stack.dispose();
      }
    });

    test('the scene forwards the mode to the prop', () async {
      final stack = await _solidStack(const Color(0xFFFFFFFF));
      final scene = _scene();
      final object = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(0, 0, 0),
        scale: 3,
        outline: false,
        shadowColor: _kShadow,
        shadow: SpriteStackShadowMode.only,
      );
      scene.objects.add(object);

      final caster = await _render(scene);
      expect(_greenBounds(caster), isNotNull, reason: 'the shadow drew');
      expect(_whiteBounds(caster), isNull, reason: 'no body drew');

      object.shadow = SpriteStackShadowMode.none;
      final dark = await _render(scene);
      expect(_greenBounds(dark), isNull, reason: 'no shadow drew');
      expect(_whiteBounds(dark), isNotNull, reason: 'the body drew');

      stack.dispose();
    });
  });
}

SpriteStackScene _scene() => SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: 0,
        pitch: 0.6,
        distance: 300,
        target: const SpriteStackPoint(0, 0, 20),
      ),
      zoom: 1,
      background: const ui.Color(0xFF000000),
    );

Future<Uint8List> _render(SpriteStackScene scene) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  scene.paint(canvas, _size);
  return _rasterise(recorder, 200, 200);
}

Future<Uint8List> _renderMode(
  SpriteStack stack,
  SpriteStackShadowMode shadow,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  stack.render(
    canvas,
    position: const Offset(100, 120),
    yaw: 0,
    pitch: 0.6,
    scale: 3,
    outline: false,
    shadow: shadow,
    shadowColor: _kShadow,
    anchor: SpriteStackAnchor.footprintCentre,
  );
  return _rasterise(recorder, 200, 200);
}

Future<Uint8List> _rasterise(ui.PictureRecorder recorder, int w, int h) async {
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// A 4x4 white footprint, 4 slices tall, with pixels kept (software rasterizer)
/// and one from an image (canvas path).
Future<List<SpriteStack>> _bothStacks() async {
  final decoded = await _solidStack(const Color(0xFFFFFFFF));
  final image =
      await _decodeImage(_pixels(const Color(0xFFFFFFFF), 16, 4), 16, 4);
  return <SpriteStack>[decoded, SpriteStack.fromImage(image, sliceCount: 4)];
}

Future<SpriteStack> _solidStack(
  Color color, {
  int width = 4,
  int slices = 4,
}) async {
  final image = await _decodeImage(
    _pixels(color, width * slices, 4),
    width * slices,
    4,
  );
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final decoded =
      await SpriteStack.decode(png!.buffer.asUint8List(), sliceCount: slices);
  image.dispose();
  return decoded;
}

Uint8List _pixels(Color color, int width, int height) {
  final pixels = Uint8List(width * height * 4);
  final r = (color.r * 255).round();
  final g = (color.g * 255).round();
  final b = (color.b * 255).round();
  final a = (color.a * 255).round();
  for (var i = 0; i < width * height; i++) {
    pixels[i * 4] = r;
    pixels[i * 4 + 1] = g;
    pixels[i * 4 + 2] = b;
    pixels[i * 4 + 3] = a;
  }
  return pixels;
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

Rect? _greenBounds(Uint8List pixels) => _bounds(pixels, (
      int r,
      int g,
      int b,
      int a,
    ) {
      return g > 100 && r < 80 && b < 80 && a > 0;
    });

Rect? _whiteBounds(Uint8List pixels) => _bounds(pixels, (
      int r,
      int g,
      int b,
      int a,
    ) {
      return r > 150 && g > 150 && b > 150 && a > 0;
    });

int _greenCount(Uint8List pixels) {
  var count = 0;
  for (var i = 0; i < pixels.length; i += 4) {
    if (pixels[i + 1] > 100 && pixels[i] < 80 && pixels[i + 2] < 80) count++;
  }
  return count;
}

/// Peak green of the shadow pixels: the white body would otherwise win the
/// green channel and hide the fade.
int _maxShadowGreen(Uint8List pixels) {
  var max = 0;
  for (var i = 0; i < pixels.length; i += 4) {
    if (pixels[i] > 80 || pixels[i + 2] > 80) continue;
    if (pixels[i + 1] > max) max = pixels[i + 1];
  }
  return max;
}

Rect? _bounds(
  Uint8List pixels,
  bool Function(int r, int g, int b, int a) matches,
) {
  const width = 200;
  const height = 200;
  var minX = width;
  var minY = height;
  var maxX = -1;
  var maxY = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final at = (y * width + x) * 4;
      if (!matches(
        pixels[at],
        pixels[at + 1],
        pixels[at + 2],
        pixels[at + 3],
      )) {
        continue;
      }
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  if (maxX < 0) return null;
  return Rect.fromLTRB(
    minX.toDouble(),
    minY.toDouble(),
    maxX + 1.0,
    maxY + 1.0,
  );
}
