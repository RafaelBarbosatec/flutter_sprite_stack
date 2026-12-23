import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opaque green: the shadow colour the tests look for.
const Color _kShadow = Color(0xFF00FF00);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('shadowOffset', () {
    test('throws the ground shadow to the side the light points', () async {
      // Both stacks: one with raw pixels (the software rasterizer reads the
      // footprint mask) and one from an image (the canvas path draws the
      // ground slice). Both have to honour the offset.
      for (final stack in await _bothStacks()) {
        final right = await _renderStack(
          stack,
          shadowOffset: const Offset(12, 0),
        );
        final left = await _renderStack(
          stack,
          shadowOffset: const Offset(-12, 0),
        );

        final rightBox = _greenBounds(right)!;
        final leftBox = _greenBounds(left)!;
        // Body is a 4x4 square scaled 2x on the 200x200 canvas, centred at
        // (100, 100) — the shadow thrown 12 art px to a side clears it.
        expect(rightBox.left, greaterThan(100), reason: 'shadow to the right');
        expect(leftBox.right, lessThan(100), reason: 'shadow to the left');
        // Same blob, just on the other side.
        expect(rightBox.width, closeTo(leftBox.width, 1));
        expect(rightBox.height, closeTo(leftBox.height, 1));

        stack.dispose();
      }
    });

    test('keeps the prop where it was while only the shadow moves', () async {
      final stack = (await _bothStacks()).first;
      // Shadowless body bounds with the default offset against a wild one:
      // the prop's own pixels are at the same place either way.
      final a = await _renderStack(stack, shadowOffset: const Offset(12, 0));
      final b = await _renderStack(stack, shadowOffset: const Offset(-12, 0));
      final bodyA = _whiteBounds(a)!;
      final bodyB = _whiteBounds(b)!;
      expect(bodyA.left, bodyB.left);
      expect(bodyA.top, bodyB.top);
      expect(bodyA.width, bodyB.width);
      stack.dispose();
    });

    test('the scene throws every prop shadow with scene.shadowOffset',
        () async {
      final stack = await _imageStack();
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0.6, distance: 100),
        shadowOffset: const Offset(0, 12),
      )..objects.add(
          SpriteStackSceneObject(stack: stack, shadowColor: _kShadow),
        );

      final down =
          _greenBounds(await _renderScene(scene, const Size(200, 200)));
      expect(down, isNotNull, reason: 'the scene drew a green shadow');
      expect(down!.top, greaterThan(100), reason: 'thrown downwards');

      scene.shadowOffset = const Offset(0, -12);
      final up = _greenBounds(await _renderScene(scene, const Size(200, 200)));
      expect(up, isNotNull);
      expect(up!.bottom, lessThan(100), reason: 'thrown upwards');
      stack.dispose();
    });

    test('an object shadowOffset overrides the scene one', () async {
      final stack = await _imageStack();
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0.6, distance: 100),
        shadowOffset: const Offset(0, 12),
      );
      final object = SpriteStackSceneObject(
        stack: stack,
        shadowColor: _kShadow,
        shadowOffset: const Offset(-14, 0),
      );
      scene.objects.add(object);

      final box = _greenBounds(await _renderScene(scene, const Size(200, 200)));
      expect(box, isNotNull);
      expect(box!.right, lessThan(100), reason: 'the prop own light wins');
      stack.dispose();
    });

    test('the still-frame cache hashes the shadow offset', () async {
      final stack = await _imageStack();
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0.6, distance: 100),
      )..objects.add(SpriteStackSceneObject(stack: stack));
      scene.cacheStillFrames = true;
      const size = Size(200, 200);

      scene.paint(ui.Canvas(ui.PictureRecorder()), size);
      scene.paint(ui.Canvas(ui.PictureRecorder()), size);
      expect(scene.stillFrameHits, 1);

      // A different light is a different frame: the next paint misses the
      // cache, and the one after it caches again.
      scene.shadowOffset = const Offset(-6, -4);
      scene.paint(ui.Canvas(ui.PictureRecorder()), size);
      expect(scene.stillFrameHits, 1);
      scene.paint(ui.Canvas(ui.PictureRecorder()), size);
      expect(scene.stillFrameHits, 2);
      stack.dispose();
    });

    test('a group throws its union shadow with the same offset', () async {
      final stack = await _pixelStack();
      final group = SpriteStackGroup(stack);
      final right = _greenBounds(
        await _renderGroup(group, shadowOffset: const Offset(14, 0)),
      );
      expect(right, isNotNull);
      expect(right!.left, greaterThan(100), reason: 'shadow to the right');
      final left = _greenBounds(
        await _renderGroup(group, shadowOffset: const Offset(-14, 0)),
      );
      expect(left, isNotNull);
      expect(left!.right, lessThan(100), reason: 'shadow to the left');
      stack.dispose();
    });

    test('boundsFor follows the shadow down but keeps the default box',
        () async {
      final stack = await _imageStack();
      const pitch = 0.6;
      final standard =
          stack.boundsFor(pitch: pitch, shadowOffset: const Offset(2, 3));
      final long =
          stack.boundsFor(pitch: pitch, shadowOffset: const Offset(2, 12));
      expect(long.size.height, greaterThan(standard.size.height));
      // Default (2, 3) is exactly what boundsFor has always used.
      final implicit = stack.boundsFor(pitch: pitch);
      expect(implicit.size.height, standard.size.height);
      expect(implicit.size.width, standard.size.width);
      stack.dispose();
    });
  });
}

/// A 4x4 opaque white square as a single slice, in the two flavours the
/// library rasterises: pixels kept (software path) and image only (canvas
/// path).
Future<List<SpriteStack>> _bothStacks() async {
  final image = await _decodeImage(_whitePixels(), 4, 4);
  final fromImage = SpriteStack.fromImage(image, sliceCount: 1);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final decoded =
      await SpriteStack.decode(png!.buffer.asUint8List(), sliceCount: 1);
  // The `fromImage` stack wraps `image`: disposing it here would leave the
  // stack pointing at a freed image.
  return <SpriteStack>[decoded, fromImage];
}

Future<SpriteStack> _pixelStack() async {
  final image = await _decodeImage(_whitePixels(), 4, 4);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final decoded =
      await SpriteStack.decode(png!.buffer.asUint8List(), sliceCount: 1);
  image.dispose();
  return decoded;
}

Future<SpriteStack> _imageStack() async {
  final image = await _decodeImage(_whitePixels(), 4, 4);
  return SpriteStack.fromImage(image, sliceCount: 1);
}

Uint8List _whitePixels() {
  final pixels = Uint8List(4 * 4 * 4);
  for (var i = 0; i < 16; i++) {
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

Future<Uint8List> _renderStack(
  SpriteStack stack, {
  required Offset shadowOffset,
}) async {
  const size = 200;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  stack.render(
    canvas,
    position: const Offset(100, 100),
    yaw: 0,
    pitch: 0.6,
    scale: 2,
    outline: false,
    shadowColor: _kShadow,
    shadowOffset: shadowOffset,
    anchor: SpriteStackAnchor.footprintCentre,
  );
  return _rasterise(recorder, size, size);
}

Future<Uint8List> _renderGroup(
  SpriteStackGroup group, {
  required Offset shadowOffset,
}) async {
  const size = 200;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  group.render(
    canvas,
    position: const Offset(100, 100),
    yaw: 0,
    pitch: 0.6,
    scale: 2,
    outline: false,
    shadowColor: _kShadow,
    shadowOffset: shadowOffset,
    anchor: SpriteStackAnchor.footprintCentre,
  );
  return _rasterise(recorder, size, size);
}

Future<Uint8List> _renderScene(SpriteStackScene scene, Size size) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  scene.paint(canvas, size);
  return _rasterise(recorder, size.width.toInt(), size.height.toInt());
}

Future<Uint8List> _rasterise(
  ui.PictureRecorder recorder,
  int width,
  int height,
) async {
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// Bounding box of the shadow-coloured pixels (green) on a 200x200 frame.
Rect? _greenBounds(Uint8List pixels) => _bounds(pixels, 200, 200, (
      int r,
      int g,
      int b,
      int a,
    ) {
      return g > 100 && r < 80 && b < 80 && a > 0;
    });

/// Bounding box of the prop's own pixels (white) on a 200x200 frame.
Rect? _whiteBounds(Uint8List pixels) => _bounds(pixels, 200, 200, (
      int r,
      int g,
      int b,
      int a,
    ) {
      return r > 150 && g > 150 && b > 150 && a > 0;
    });

Rect? _bounds(
  Uint8List pixels,
  int width,
  int height,
  bool Function(int r, int g, int b, int a) matches,
) {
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
