import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opaque green: the shadow colour these tests look for.
const Color _kShadow = Color(0xFF00FF00);

const Size _size = Size(200, 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('shadow on the ground while the body lifts', () {
    test('a shadow-only twin keeps the shadow at z = 0, the body at height',
        () async {
      final stack = await _pixelStack();
      final body = const SpriteStackPoint(0, 0, 60);
      final ground = const SpriteStackPoint(0, 0, 0);

      // Naive: one object at height, shadow included — the shadow rises with
      // the body, which is the behaviour this spike is trying to work around.
      final naive = _scene();
      naive.objects.add(
        SpriteStackSceneObject(
          stack: stack,
          position: body,
          scale: 3,
          outline: false,
          shadowColor: _kShadow,
        ),
      );
      final naivePixels = await _render(naive);
      final naiveShadow = _greenBounds(naivePixels);
      final naiveBody = _whiteBounds(naivePixels);
      expect(naiveShadow, isNotNull);
      expect(naiveBody, isNotNull);

      // Twin: the body draws without a shadow and a second object, cut down to
      // zero slices, draws only its footprint shadow on the ground.
      final scene = _scene();
      scene.objects.addAll([
        SpriteStackSceneObject(
          stack: stack,
          position: body,
          scale: 3,
          outline: false,
          shadow: false,
        ),
        SpriteStackSceneObject(
          stack: stack,
          position: ground,
          scale: 3,
          cut: const SliceCut(top: 0),
          outline: false,
          shadowColor: _kShadow,
        ),
      ]);
      final pixels = await _render(scene);
      final shadow = _greenBounds(pixels);
      final prop = _whiteBounds(pixels);
      final groundPoint = scene.projectPoint(ground, _size)!;
      final bodyPoint = scene.projectPoint(body, _size)!;

      expect(shadow, isNotNull, reason: 'the twin still draws a shadow');
      expect(prop, isNotNull, reason: 'the body still draws its slices');

      // The body stays at the lifted position, the same place as the naive
      // scene's body.
      expect(prop!.center.dy, closeTo(bodyPoint.dy, 12));
      expect(prop.center.dy, closeTo(naiveBody!.center.dy, 4));
      expect(prop.center.dy, lessThan(groundPoint.dy - 20));

      // The shadow sits on the ground, not up with the body: the naive shadow
      // is around the body, the twin's is around the ground point (plus the
      // default (2, 3) art-pixel light offset, scaled).
      expect(naiveShadow!.center.dy, lessThan(groundPoint.dy - 20));
      expect(shadow!.center.dy, closeTo(groundPoint.dy + 9, 12));

      stack.dispose();
    });

    test('the twin also works on the image (canvas) path', () async {
      final stack = await _imageStack();
      final scene = _scene();
      scene.objects.addAll([
        SpriteStackSceneObject(
          stack: stack,
          position: const SpriteStackPoint(0, 0, 60),
          scale: 3,
          outline: false,
          shadow: false,
        ),
        SpriteStackSceneObject(
          stack: stack,
          position: const SpriteStackPoint(0, 0, 0),
          scale: 3,
          cut: const SliceCut(top: 0),
          outline: false,
          shadowColor: _kShadow,
        ),
      ]);
      final pixels = await _render(scene);
      final shadow = _greenBounds(pixels);
      final groundPoint =
          scene.projectPoint(const SpriteStackPoint(0, 0, 0), _size)!;

      expect(shadow, isNotNull);
      expect(shadow!.center.dy, closeTo(groundPoint.dy + 9, 12));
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
  final picture = recorder.endRecording();
  final image = await picture.toImage(200, 200);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// A 4x4 opaque white footprint, 4 slices tall, with pixels kept (software
/// rasterizer) and one from an image (canvas path).
Future<SpriteStack> _pixelStack() async {
  final image = await _decodeImage(_whitePixels(), 16, 4);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final decoded =
      await SpriteStack.decode(png!.buffer.asUint8List(), sliceCount: 4);
  image.dispose();
  return decoded;
}

Future<SpriteStack> _imageStack() async {
  final image = await _decodeImage(_whitePixels(), 16, 4);
  return SpriteStack.fromImage(image, sliceCount: 4);
}

Uint8List _whitePixels() {
  final pixels = Uint8List(16 * 4 * 4);
  for (var i = 0; i < 16 * 4; i++) {
    pixels[i * 4] = 0xFF;
    pixels[i * 4 + 1] = 0xFF;
    pixels[i * 4 + 2] = 0xFF;
    pixels[i * 4 + 3] = 0xFF;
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
