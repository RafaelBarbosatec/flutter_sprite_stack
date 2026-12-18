import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

/// The GPU quad path: the same stack drawn as textured quads the canvas
/// samples, compared against the software rasterizer it replaces.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('draws the same pixels as the software rasterizer when axis aligned',
      () async {
    final stack = await _twoSliceStack();
    addTearDown(stack.dispose);

    const position = ui.Offset(32, 60);
    final software = await _render(
      stack,
      quads: false,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      spacing: 8,
      pitch: math.pi / 2,
      outline: false,
      shadow: false,
    );
    final quads = await _render(
      stack,
      quads: true,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      spacing: 8,
      pitch: math.pi / 2,
      outline: false,
      shadow: false,
    );

    // Ground slice: 8x8 at scale 4, centred on (32, 44). Top slice: 8 art px
    // higher, so it ends at y = 52 and the red ground shows below it.
    expect(_pixelAt(quads, 64, 32, 24), _pixelAt(software, 64, 32, 24));
    expect(_pixelAt(quads, 64, 32, 56), _pixelAt(software, 64, 32, 56));
    expect(_pixelAt(quads, 64, 32, 24), 0xFF00FF00);
    expect(_pixelAt(quads, 64, 32, 56), 0xFFFF0000);

    expect(
      _opaqueCount(quads, 64, 80),
      _opaqueCount(software, 64, 80),
    );
  });

  test('rotates with the same silhouette (nearest neighbours, no AA)',
      () async {
    final stack = await _twoSliceStack();
    addTearDown(stack.dispose);

    const position = ui.Offset(48, 72);
    final software = await _render(
      stack,
      quads: false,
      position: position,
      width: 96,
      height: 96,
      scale: 4,
      pitch: 0.9,
      yaw: 0.6,
      outline: true,
      shadow: false,
    );
    final quads = await _render(
      stack,
      quads: true,
      position: position,
      width: 96,
      height: 96,
      scale: 4,
      pitch: 0.9,
      yaw: 0.6,
      outline: true,
      shadow: false,
    );

    // The rasterizer quantises the rotated silhouette to the art grid (one
    // art pixel is `scale` device pixels); the GPU samples per device pixel,
    // so an edge can land up to one art pixel away.
    final softwareInk = _inkRect(software, 96, 96)!;
    final quadsInk = _inkRect(quads, 96, 96)!;
    expect(quadsInk.left, closeTo(softwareInk.left, 5));
    expect(quadsInk.top, closeTo(softwareInk.top, 5));
    expect(quadsInk.right, closeTo(softwareInk.right, 5));
    expect(quadsInk.bottom, closeTo(softwareInk.bottom, 5));

    final softwareCount = _opaqueCount(software, 96, 96);
    final quadsCount = _opaqueCount(quads, 96, 96);
    expect(quadsCount, greaterThan(softwareCount * 0.85));
    expect(quadsCount, lessThan(softwareCount * 1.15));

    // Nearest sampling: every opaque pixel is the ink tint or one of the two
    // slice colours — no blended edge.
    const ink = 0xFF181C24;
    for (var y = 0; y < 96; y++) {
      for (var x = 0; x < 96; x++) {
        final color = _pixelAt(quads, 96, x, y);
        if ((color >> 24) == 0) continue;
        expect(
          color,
          anyOf(ink, 0xFFFF0000, 0xFF00FF00),
          reason: 'pixel ($x, $y) is $color',
        );
      }
    }
  });

  test('paints the projected ground shadow in the footprint', () async {
    final stack = await _twoSliceStack();
    addTearDown(stack.dispose);

    const position = ui.Offset(32, 60);
    final software = await _render(
      stack,
      quads: false,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      pitch: math.pi / 2,
      outline: false,
      shadow: true,
    );
    final quads = await _render(
      stack,
      quads: true,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      pitch: math.pi / 2,
      outline: false,
      shadow: true,
    );

    // The shadow sits 8 px right and 12 px down from the ground centre and
    // this pixel is below the body, so only the shadow can paint it.
    final alpha = _pixelAt(quads, 64, 30, 68) >>> 24;
    expect(alpha, closeTo(0x55, 2));
    expect(alpha, closeTo(_pixelAt(software, 64, 30, 68) >>> 24, 2));
  });

  test('has no gap between slices at a shallow pitch', () async {
    final stack = await _thinSliceStack();
    addTearDown(stack.dispose);

    const position = ui.Offset(32, 80);
    final software = await _render(
      stack,
      quads: false,
      position: position,
      width: 64,
      height: 96,
      scale: 4,
      pitch: 0.05,
      outline: false,
      shadow: false,
    );
    final quads = await _render(
      stack,
      quads: true,
      position: position,
      width: 64,
      height: 96,
      scale: 4,
      pitch: 0.05,
      outline: false,
      shadow: false,
    );

    // Four slices, each an opaque band of 4 rows inside a 40-row slice. At
    // squash 0.08 that band is 0.32 art px — shorter than the 1 px lift — so
    // the raw quads would leave a line of background between slices. The
    // column through the middle has to be solid in both paths.
    for (var y = 63; y <= 73; y++) {
      expect(_pixelAt(quads, 64, 32, y) >>> 24, 255, reason: 'quads row $y');
      expect(_pixelAt(software, 64, 32, y) >>> 24, 255,
          reason: 'software row $y');
    }
  });

  test('the group quad path matches the merged render', () async {
    final parent = await _sliceStack([0xFFFF0000, 0xFF00FF00]);
    final child = await _sliceStack([0xFF0000FF, 0xFFFFFF00]);
    addTearDown(parent.dispose);
    addTearDown(child.dispose);
    final group = SpriteStackGroup(
      parent,
      children: [
        SpriteStackChild(
          name: 'child',
          stack: child,
          offset: const ui.Offset(6, 0),
        ),
      ],
    );

    const position = ui.Offset(64, 96);
    final software = await _renderGroup(
      group,
      quads: false,
      position: position,
      width: 128,
      height: 128,
      scale: 4,
      pitch: 0.9,
      yaw: 0.5,
      shadow: false,
    );
    final quads = await _renderGroup(
      group,
      quads: true,
      position: position,
      width: 128,
      height: 128,
      scale: 4,
      pitch: 0.9,
      yaw: 0.5,
      shadow: false,
    );

    final softwareInk = _inkRect(software, 128, 128)!;
    final quadsInk = _inkRect(quads, 128, 128)!;
    expect(quadsInk.left, closeTo(softwareInk.left, 5));
    expect(quadsInk.top, closeTo(softwareInk.top, 5));
    expect(quadsInk.right, closeTo(softwareInk.right, 5));
    expect(quadsInk.bottom, closeTo(softwareInk.bottom, 5));

    final softwareCount = _opaqueCount(software, 128, 128);
    final quadsCount = _opaqueCount(quads, 128, 128);
    expect(quadsCount, greaterThan(softwareCount * 0.8));
    expect(quadsCount, lessThan(softwareCount * 1.2));

    // Nearest sampling: only the two stacks' colours and the ink.
    const ink = 0xFF181C24;
    for (var y = 0; y < 128; y++) {
      for (var x = 0; x < 128; x++) {
        final color = _pixelAt(quads, 128, x, y);
        if ((color >> 24) == 0) continue;
        expect(
          color,
          anyOf(ink, 0xFFFF0000, 0xFF00FF00, 0xFF0000FF, 0xFFFFFF00),
          reason: 'pixel ($x, $y) is $color',
        );
      }
    }
  });

  test('the group shadow of overlapping footprints is one shadow', () async {
    final stack = await _sliceStack([0xFFFF0000, 0xFF00FF00]);
    addTearDown(stack.dispose);
    final group = SpriteStackGroup(
      stack,
      children: [SpriteStackChild(name: 'same', stack: stack)],
    );

    final quads = await _renderGroup(
      group,
      quads: true,
      position: const ui.Offset(32, 60),
      width: 64,
      height: 80,
      scale: 2,
      spacing: 8,
      pitch: math.pi / 2,
      outline: false,
    );
    // Below the body, right of the shadow's centre: only shadow can paint it.
    final alpha = _pixelAt(quads, 64, 42, 64) >>> 24;
    expect(alpha, closeTo(0x55, 3));
  });

  test('falls back to the software rasterizer when the strip does not fit',
      () async {
    final stack = await _twoSliceStack();
    addTearDown(stack.dispose);
    final previous = SpriteStack.maxGpuTextureWidth;
    addTearDown(() => SpriteStack.maxGpuTextureWidth = previous);

    SpriteStack.maxGpuTextureWidth = 8; // the strip is 16 px wide
    expect(stack.fitsGpuTexture, isFalse);

    const position = ui.Offset(32, 60);
    final software = await _render(
      stack,
      quads: false,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      outline: false,
      shadow: false,
    );
    final quads = await _render(
      stack,
      quads: true,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      outline: false,
      shadow: false,
    );
    expect(quads, software);
  });

  test('the stepped quad path repaints the software pixels exactly', () async {
    final stack = await _twoSliceStack();
    addTearDown(stack.dispose);

    const position = ui.Offset(32, 60);
    final software = await _render(
      stack,
      quads: false,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      spacing: 8,
      pitch: math.pi / 2,
      outline: false,
      shadow: false,
    );
    final stepped = await _render(
      stack,
      quads: true,
      stepped: true,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      spacing: 8,
      pitch: math.pi / 2,
      outline: false,
      shadow: false,
    );

    expect(stepped, software);
  });

  test('the stepped quad path keeps the silhouette in art-pixel blocks',
      () async {
    final stack = await _twoSliceStack();
    addTearDown(stack.dispose);

    // position (32, 72) at pitch pi/2 and scale 4 puts the ground slice centre
    // at (32, 56): both multiples of 4, so the art grid is a 4 px block grid.
    const position = ui.Offset(32, 72);
    final software = await _render(
      stack,
      quads: false,
      position: position,
      width: 64,
      height: 96,
      scale: 4,
      pitch: math.pi / 2,
      yaw: 0.6,
      outline: true,
      shadow: false,
    );
    final smooth = await _render(
      stack,
      quads: true,
      position: position,
      width: 64,
      height: 96,
      scale: 4,
      pitch: math.pi / 2,
      yaw: 0.6,
      outline: true,
      shadow: false,
    );
    final stepped = await _render(
      stack,
      quads: true,
      stepped: true,
      position: position,
      width: 64,
      height: 96,
      scale: 4,
      pitch: math.pi / 2,
      yaw: 0.6,
      outline: true,
      shadow: false,
    );

    // The stepped image is constant inside every 4x4 art-pixel block: that is
    // the staircase. The same quads drawn straight to the device grid cut
    // through blocks, so they cannot be.
    expect(_blocksUniform(stepped, 64, 96, 4), isTrue);
    expect(_blocksUniform(smooth, 64, 96, 4), isFalse);

    // And the blocks sit where the software rasterizer puts them.
    final softwareInk = _inkRect(software, 64, 96)!;
    final steppedInk = _inkRect(stepped, 64, 96)!;
    expect(steppedInk.left, closeTo(softwareInk.left, 4));
    expect(steppedInk.top, closeTo(softwareInk.top, 4));
    expect(steppedInk.right, closeTo(softwareInk.right, 4));
    expect(steppedInk.bottom, closeTo(softwareInk.bottom, 4));
    final softwareCount = _opaqueCount(software, 64, 96);
    final steppedCount = _opaqueCount(stepped, 64, 96);
    expect(steppedCount, greaterThan(softwareCount * 0.85));
    expect(steppedCount, lessThan(softwareCount * 1.15));

    const ink = 0xFF181C24;
    for (var y = 0; y < 96; y++) {
      for (var x = 0; x < 64; x++) {
        final color = _pixelAt(stepped, 64, x, y);
        if ((color >> 24) == 0) continue;
        expect(color, anyOf(ink, 0xFFFF0000, 0xFF00FF00));
      }
    }
  });

  test('the stepped group path matches the merged render', () async {
    final parent = await _sliceStack([0xFFFF0000, 0xFF00FF00]);
    final child = await _sliceStack([0xFF0000FF, 0xFFFFFF00]);
    addTearDown(parent.dispose);
    addTearDown(child.dispose);
    final group = SpriteStackGroup(
      parent,
      children: [
        SpriteStackChild(
          name: 'child',
          stack: child,
          offset: const ui.Offset(6, 0),
        ),
      ],
    );

    // pitch pi/2 and position (64, 96) put the ground centre at (64, 80).
    const position = ui.Offset(64, 96);
    final software = await _renderGroup(
      group,
      quads: false,
      position: position,
      width: 128,
      height: 128,
      scale: 4,
      pitch: math.pi / 2,
      yaw: 0.5,
      shadow: false,
    );
    final stepped = await _renderGroup(
      group,
      quads: true,
      stepped: true,
      position: position,
      width: 128,
      height: 128,
      scale: 4,
      pitch: math.pi / 2,
      yaw: 0.5,
      shadow: false,
    );

    expect(_blocksUniform(stepped, 128, 128, 4), isTrue);

    final softwareInk = _inkRect(software, 128, 128)!;
    final steppedInk = _inkRect(stepped, 128, 128)!;
    expect(steppedInk.left, closeTo(softwareInk.left, 4));
    expect(steppedInk.top, closeTo(softwareInk.top, 4));
    expect(steppedInk.right, closeTo(softwareInk.right, 4));
    expect(steppedInk.bottom, closeTo(softwareInk.bottom, 4));
    final softwareCount = _opaqueCount(software, 128, 128);
    final steppedCount = _opaqueCount(stepped, 128, 128);
    expect(steppedCount, greaterThan(softwareCount * 0.85));
    expect(steppedCount, lessThan(softwareCount * 1.15));
  });

  test('the stepped quad path paints the footprint shadow', () async {
    final stack = await _twoSliceStack();
    addTearDown(stack.dispose);

    const position = ui.Offset(32, 60);
    final stepped = await _render(
      stack,
      quads: true,
      stepped: true,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      spacing: 8,
      pitch: math.pi / 2,
      outline: false,
      shadow: true,
    );
    final software = await _render(
      stack,
      quads: false,
      position: position,
      width: 64,
      height: 80,
      scale: 4,
      spacing: 8,
      pitch: math.pi / 2,
      outline: false,
      shadow: true,
    );
    final alpha = _pixelAt(stepped, 64, 30, 68) >>> 24;
    expect(alpha, closeTo(0x55, 2));
    expect(alpha, closeTo(_pixelAt(software, 64, 30, 68) >>> 24, 2));
  });

  test('the scene can switch every prop to the stepped quad path', () async {
    final stack = await _twoSliceStack();
    addTearDown(stack.dispose);

    SpriteStackScene buildScene() {
      return SpriteStackScene(
        camera: SpriteStackCamera.orbit(
          yaw: 0.4,
          pitch: 0.9,
          distance: 400,
        ),
        zoom: 2,
      )..objects.add(
          SpriteStackSceneObject(
            stack: stack,
            position: const SpriteStackPoint(0, 0, 0),
            scale: 2,
          ),
        );
    }

    final scene = buildScene()
      ..gpuQuads = true
      ..gpuQuadsStepped = true;

    final pixels = await _paintScene(scene);
    expect(scene.stats.drawn, 1);
    expect(_opaqueCount(pixels, 96, 96), greaterThan(0));
  });

  test('the scene can switch every prop to the quad path', () async {
    final stack = await _twoSliceStack();
    addTearDown(stack.dispose);

    SpriteStackScene buildScene() {
      return SpriteStackScene(
        camera: SpriteStackCamera.orbit(
          yaw: 0.4,
          pitch: 0.9,
          distance: 400,
        ),
        zoom: 2,
      )..objects.add(
          SpriteStackSceneObject(
            stack: stack,
            position: const SpriteStackPoint(0, 0, 0),
            scale: 2,
          ),
        );
    }

    final softwareScene = buildScene();
    final quadsScene = buildScene()..gpuQuads = true;

    final software = await _paintScene(softwareScene);
    final quads = await _paintScene(quadsScene);
    expect(softwareScene.stats.drawn, 1);
    expect(quadsScene.stats.drawn, 1);
    expect(_opaqueCount(software, 96, 96), greaterThan(0));
    expect(_opaqueCount(quads, 96, 96), greaterThan(0));
  });
}

/// One solid-coloured 8x8 slice per entry of [colors], ground first.
Future<SpriteStack> _sliceStack(List<int> colors) async {
  const width = 8;
  const height = 8;
  final pixels = Uint8List(width * colors.length * height * 4);
  for (var z = 0; z < colors.length; z++) {
    final color = colors[z];
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final offset = (y * width * colors.length + z * width + x) * 4;
        pixels[offset] = (color >> 16) & 0xFF;
        pixels[offset + 1] = (color >> 8) & 0xFF;
        pixels[offset + 2] = color & 0xFF;
        pixels[offset + 3] = 0xFF;
      }
    }
  }
  final image = await _decode(pixels, width * colors.length, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return SpriteStack.decode(
    png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    sliceCount: colors.length,
  );
}

Future<Uint8List> _renderGroup(
  SpriteStackGroup group, {
  required bool quads,
  required ui.Offset position,
  required int width,
  required int height,
  double yaw = 0,
  double pitch = SpriteStack.defaultPitch,
  double scale = 1,
  double spacing = 1,
  bool outline = true,
  bool shadow = true,
  bool stepped = false,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  if (quads) {
    group.renderQuads(
      canvas,
      position: position,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      outline: outline,
      shadow: shadow,
      stepped: stepped,
    );
  } else {
    group.render(
      canvas,
      position: position,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      outline: outline,
      shadow: shadow,
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// Four 4x40 slices, each opaque only on rows 18..21: a band much shorter
/// than the slice box, so the quads are shorter than the lift at a low pitch.
Future<SpriteStack> _thinSliceStack() async {
  const sliceWidth = 4;
  const sliceHeight = 40;
  const slices = 4;
  const width = sliceWidth * slices;
  final pixels = Uint8List(width * sliceHeight * 4);
  for (var z = 0; z < slices; z++) {
    for (var y = 18; y <= 21; y++) {
      for (var x = 0; x < sliceWidth; x++) {
        final offset = (y * width + z * sliceWidth + x) * 4;
        pixels[offset] = 255;
        pixels[offset + 1] = 0;
        pixels[offset + 2] = 0;
        pixels[offset + 3] = 255;
      }
    }
  }
  final image = await _decode(pixels, width, sliceHeight);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return SpriteStack.decode(
    png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    sliceCount: slices,
  );
}

/// Two solid 8x8 slices: red on the ground, green on top.
Future<SpriteStack> _twoSliceStack() async {
  const sliceWidth = 8;
  const sliceHeight = 8;
  const width = sliceWidth * 2;
  final pixels = Uint8List(width * sliceHeight * 4);
  for (var y = 0; y < sliceHeight; y++) {
    for (var x = 0; x < width; x++) {
      final offset = (y * width + x) * 4;
      final green = x >= sliceWidth;
      pixels[offset] = green ? 0 : 255;
      pixels[offset + 1] = green ? 255 : 0;
      pixels[offset + 2] = 0;
      pixels[offset + 3] = 255;
    }
  }
  final image = await _decode(pixels, width, sliceHeight);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return SpriteStack.decode(
    png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    sliceCount: 2,
  );
}

Future<ui.Image> _decode(Uint8List pixels, int width, int height) {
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
  SpriteStack stack, {
  required bool quads,
  required ui.Offset position,
  required int width,
  required int height,
  double yaw = 0,
  double pitch = SpriteStack.defaultPitch,
  double scale = 1,
  double spacing = 1,
  bool outline = true,
  bool shadow = true,
  bool stepped = false,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  if (quads) {
    stack.renderQuads(
      canvas,
      position: position,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      outline: outline,
      shadow: shadow,
      stepped: stepped,
    );
  } else {
    stack.render(
      canvas,
      position: position,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      outline: outline,
      shadow: shadow,
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

Future<Uint8List> _paintScene(SpriteStackScene scene) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  scene.paint(canvas, const ui.Size(96, 96));
  final picture = recorder.endRecording();
  final image = await picture.toImage(96, 96);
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

int _opaqueCount(Uint8List pixels, int width, int height) {
  var count = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (pixels[(y * width + x) * 4 + 3] != 0) count++;
    }
  }
  return count;
}

/// Whether the image is constant inside every [block] x [block] cell of the
/// grid anchored at the top-left (the art-pixel grid when the origin is a
/// multiple of [block]).
bool _blocksUniform(Uint8List pixels, int width, int height, int block) {
  for (var y = 0; y < height; y += block) {
    for (var x = 0; x < width; x += block) {
      final first = _pixelAt(pixels, width, x, y);
      for (var dy = 0; dy < block; dy++) {
        for (var dx = 0; dx < block; dx++) {
          if (_pixelAt(pixels, width, x + dx, y + dy) != first) return false;
        }
      }
    }
  }
  return true;
}

ui.Rect? _inkRect(Uint8List pixels, int width, int height) {
  var minX = width;
  var minY = height;
  var maxX = -1;
  var maxY = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (pixels[(y * width + x) * 4 + 3] == 0) continue;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  if (maxX < 0) return null;
  return ui.Rect.fromLTRB(
    minX.toDouble(),
    minY.toDouble(),
    maxX + 1.0,
    maxY + 1.0,
  );
}
