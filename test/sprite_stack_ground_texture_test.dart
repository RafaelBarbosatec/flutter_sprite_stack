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
