import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Color, Offset, Size;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('texture sampling', () {
    // 2x2 tiles, 100 world units per tile:
    //   red    green
    //   blue   white
    final texture = _texture(
      const [
        [0xFFFF0000, 0xFF00FF00],
        [0xFF0000FF, 0xFFFFFFFF],
      ],
      tileSize: 100,
    );

    test('each world cell reads the texel under its centre', () {
      expect(texture.colorAt(25, 25), const Color(0xFFFF0000));
      expect(texture.colorAt(75, 25), const Color(0xFF00FF00));
      expect(texture.colorAt(25, 75), const Color(0xFF0000FF));
      expect(texture.colorAt(75, 75), const Color(0xFFFFFFFF));
    });

    test('the tile repeats past its edge', () {
      expect(texture.colorAt(125, 25), const Color(0xFFFF0000));
      // 275 = row 1 of the second tile: the y axis repeats too.
      expect(texture.colorAt(25, 275), const Color(0xFF0000FF));
    });

    test('negative coordinates wrap too', () {
      expect(texture.colorAt(-25, 25), const Color(0xFF00FF00));
      expect(texture.colorAt(-25, -25), const Color(0xFFFFFFFF));
    });

    test('the offset moves the tile', () {
      // Shifted by half a tile: x = 75 is texel 0 instead of texel 1.
      final shifted = _texture(
        const [
          [0xFFFF0000, 0xFF00FF00],
          [0xFF0000FF, 0xFFFFFFFF],
        ],
        tileSize: 100,
        offset: const Offset(50, 0),
      );

      expect(texture.colorAt(75, 25), const Color(0xFF00FF00));
      expect(shifted.colorAt(75, 25), const Color(0xFFFF0000));
    });

    test('a transparent texel returns null so the floor can show through', () {
      final holed = _texture(
        const [
          [0x00000000, 0xFF00FF00],
        ],
        tileSize: 100,
      );

      expect(holed.colorAt(25, 25), isNull);
      expect(holed.colorAt(75, 25), const Color(0xFF00FF00));
    });

    test('without repeat, outside the image is null', () {
      final single = _texture(
        const [
          [0xFFFF0000],
        ],
        tileSize: 100,
        repeat: false,
      );

      expect(single.colorAt(50, 50), const Color(0xFFFF0000));
      expect(single.colorAt(150, 50), isNull);
      expect(single.colorAt(-50, 50), isNull);
    });

    test('a zero tile size samples nothing', () {
      final broken = _texture(
        const [
          [0xFFFF0000],
        ],
        tileSize: 0,
      );

      expect(broken.colorAt(10, 10), isNull);
    });
  });

  group('ground integration', () {
    test('a texture alone is enough to paint the floor', () {
      final texture = _texture(
        const [
          [0xFFFF0000],
        ],
      );

      expect(SpriteStackGround(texture: texture).paintsFloor, isTrue);
      expect(const SpriteStackGround().paintsFloor, isFalse);
    });

    test('the mosaic reaches the canvas', () async {
      final texture = _texture(
        const [
          [0xFFFF0000, 0xFF00FF00],
          [0xFF0000FF, 0xFFFFFFFF],
        ],
        tileSize: 200,
      );
      final painted = await _render(
        SpriteStackScene(
          camera: SpriteStackCamera.orbit(
            yaw: 0,
            pitch: 1.2,
            distance: 600,
            target: const SpriteStackPoint(0, 0, 0),
          ),
          background: const ui.Color(0xFFFF00FF),
          ground: SpriteStackGround(
            extent: 800,
            step: 0,
            cellSize: 100,
            texture: texture,
          ),
        ),
        canvas,
      );

      for (final argb in [0xFF0000, 0x00FF00, 0x0000FF, 0xFFFFFF]) {
        expect(
          _count(painted, argb),
          greaterThan(0),
          reason: 'texture colour 0x$argb missing from the floor',
        );
      }
    });

    test('colorAt still wins over the texture', () async {
      final texture = _texture(
        const [
          [0xFFFF0000, 0xFFFF0000],
          [0xFFFF0000, 0xFFFF0000],
        ],
        tileSize: 200,
      );
      final painted = await _render(
        SpriteStackScene(
          camera: SpriteStackCamera.orbit(
            yaw: 0,
            pitch: 1.2,
            distance: 600,
            target: const SpriteStackPoint(0, 0, 0),
          ),
          background: const ui.Color(0xFFFF00FF),
          ground: SpriteStackGround(
            extent: 800,
            step: 0,
            cellSize: 100,
            texture: texture,
            colorAt: (x, y) => const Color(0xFF00FFFF),
          ),
        ),
        canvas,
      );

      expect(_count(painted, 0x00FFFF), greaterThan(0));
      expect(_count(painted, 0xFF0000), 0);
    });
  });

  group('perspective mode', () {
    test('each texel lands on its own world position', () async {
      final image = await _image(const [
        [0xFFFF0000, 0xFF00FF00],
        [0xFF0000FF, 0xFFFFFFFF],
      ]);
      // 2x2 over 400 world units: every texel covers 200 units, so the centres
      // are at (100,100), (300,100), (100,300) and (300,300).
      final texture = SpriteStackGroundTexture.image(
        image,
        tileSize: 400,
        filterQuality: ui.FilterQuality.none,
      );
      final scene = SpriteStackScene(
        camera: SpriteStackCamera.orbit(
          yaw: 0,
          pitch: 1.1,
          distance: 600,
          target: const SpriteStackPoint(200, 200, 0),
        ),
        background: const ui.Color(0xFFFF00FF),
        ground: SpriteStackGround(
          extent: 600,
          step: 0,
          // Ignored by this mode, on purpose: the grid no longer limits detail.
          cellSize: 100,
          texture: texture,
          textureMode: SpriteStackGroundTextureMode.perspective,
        ),
      );

      final painted = await _render(scene, canvas);

      for (final (world, argb) in const [
        (Offset(100, 100), 0xFF0000),
        (Offset(300, 100), 0x00FF00),
        (Offset(100, 300), 0x0000FF),
        (Offset(300, 300), 0xFFFFFF),
      ]) {
        final screen = scene.projectPoint(
          SpriteStackPoint(world.dx, world.dy, 0),
          canvas,
        );
        expect(screen, isNotNull, reason: 'texel centre off screen: $world');
        expect(
          _pixelAt(painted, screen!),
          argb,
          reason: 'wrong colour at $world (screen $screen)',
        );
      }
    });

    test('without an image it falls back to the mosaic', () async {
      // A texture built from raw bytes has no `image`, so the perspective path
      // cannot sample it; the floor must still be painted, by the cells.
      final texture = _texture(
        const [
          [0xFFFF0000],
        ],
        tileSize: 200,
      );
      final painted = await _render(
        SpriteStackScene(
          camera: SpriteStackCamera.orbit(
            yaw: 0,
            pitch: 1.1,
            distance: 600,
            target: const SpriteStackPoint(0, 0, 0),
          ),
          background: const ui.Color(0xFFFF00FF),
          ground: SpriteStackGround(
            extent: 600,
            step: 0,
            cellSize: 100,
            texture: texture,
            textureMode: SpriteStackGroundTextureMode.perspective,
          ),
        ),
        canvas,
      );

      expect(_count(painted, 0xFF0000), greaterThan(0));
    });
  });
}

const canvas = Size(400, 300);

SpriteStackGroundTexture _texture(
  List<List<int>> argb, {
  double tileSize = 100,
  Offset offset = Offset.zero,
  bool repeat = true,
}) {
  final height = argb.length;
  final width = argb.first.length;
  final bytes = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final value = argb[y][x];
      final index = (y * width + x) * 4;
      bytes[index] = (value >> 16) & 0xFF;
      bytes[index + 1] = (value >> 8) & 0xFF;
      bytes[index + 2] = value & 0xFF;
      bytes[index + 3] = (value >> 24) & 0xFF;
    }
  }
  return SpriteStackGroundTexture(
    width: width,
    height: height,
    rgba: bytes,
    tileSize: tileSize,
    offset: offset,
    repeat: repeat,
  );
}

int _count(Uint8List rgba, int argb) {
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  var count = 0;
  for (var i = 0; i < rgba.length; i += 4) {
    if (rgba[i] == r && rgba[i + 1] == g && rgba[i + 2] == b) count++;
  }
  return count;
}

int _pixelAt(Uint8List rgba, Offset at) {
  final x = at.dx.round().clamp(0, canvas.width.toInt() - 1);
  final y = at.dy.round().clamp(0, canvas.height.toInt() - 1);
  final offset = (y * canvas.width.toInt() + x) * 4;
  return (rgba[offset] << 16) | (rgba[offset + 1] << 8) | rgba[offset + 2];
}

Uint8List _bytes(List<List<int>> argb) {
  final height = argb.length;
  final width = argb.first.length;
  final bytes = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final value = argb[y][x];
      final index = (y * width + x) * 4;
      bytes[index] = (value >> 16) & 0xFF;
      bytes[index + 1] = (value >> 8) & 0xFF;
      bytes[index + 2] = value & 0xFF;
      bytes[index + 3] = (value >> 24) & 0xFF;
    }
  }
  return bytes;
}

Future<ui.Image> _image(List<List<int>> argb) {
  final pixels = _bytes(argb);
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    argb.first.length,
    argb.length,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

Future<Uint8List> _render(SpriteStackScene scene, Size size) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  scene.paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    size.width.toInt(),
    size.height.toInt(),
  );
  final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return rgba!.buffer.asUint8List();
}
