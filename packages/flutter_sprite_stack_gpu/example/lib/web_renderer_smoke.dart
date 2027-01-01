import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
// The instanced record width is an internal detail the smoke asserts on.
// ignore: implementation_imports
import 'package:flutter_sprite_stack_gpu/src/slice_quad_builder.dart'
    show sliceInstanceFloats;

/// Run with `flutter run -d chrome -t lib/web_renderer_smoke.dart`.
/// A real browser app is used so Flutter runs the WebGL shader asset hook
/// for the consuming target (VM/widget tests do not simulate this backend).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (!kIsWeb) {
      runApp(_result('Testing GPU'));
      await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    }
    await _exerciseRenderer();
    const result = 'GPU_SMOKE_OK';
    debugPrint(result);
    runApp(_result(result));
  } catch (error, stack) {
    debugPrint('GPU_SMOKE_FAILED: $error\n$stack');
    runApp(_result('GPU_SMOKE_FAILED: $error'));
    rethrow;
  }
}

Widget _result(String result) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text(result)),
    );

// Impeller hands out a texture. Read a rasterized Flutter picture so the
// test observes what the compositor sees. Web frames are already snapshots.
Future<ByteData> _pixels(ui.Image image) async {
  const format = ui.ImageByteFormat.rawRgba;
  if (kIsWeb) return (await image.toByteData(format: format))!;
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImage(image, ui.Offset.zero, ui.Paint());
  final picture = recorder.endRecording();
  try {
    final copy = await picture.toImage(image.width, image.height);
    try {
      return (await copy.toByteData(format: format))!;
    } finally {
      copy.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Future<void> _exerciseRenderer() async {
  final background = await _stack((_, __) => const ui.Color(0xFF00FF00));
  final foreground = await _stack((x, y) {
    if (x == 0) return const ui.Color(0x00000000);
    return y < 2 ? const ui.Color(0xFFFF0000) : const ui.Color(0xFF0000FF);
  });
  final atlas = await SpriteStackAtlas.pack([background, foreground]);
  final renderer = SpriteStackGpuRenderer(
    atlas: atlas,
    footprints: SpriteStackFootprintAtlas.pack([background, foreground]),
    pixelArt: GpuPixelArt.off,
  );
  final images = <ui.Image>[];
  try {
    // Disposal cancels pending work without repopulating the renderer.
    final staleInit = renderer.initialize();
    _expectEqual(identical(staleInit, renderer.initialize()), true);
    final staleGround = renderer.prepareGroundTexture(atlas.image);
    renderer.dispose();
    await Future.wait([staleInit, staleGround]);
    _expectEqual(renderer.isInitialized, false);
    _expectEqual(renderer.hasGroundTexture(atlas.image), false);

    await renderer.initialize();
    final ground = renderer.prepareGroundTexture(atlas.image);
    _expectEqual(
        identical(ground, renderer.prepareGroundTexture(atlas.image)), true);
    await ground;
    _expectEqual(renderer.hasGroundTexture(atlas.image), true);
    renderer.dispose();
    renderer.dispose();
    _expectEqual(renderer.hasGroundTexture(atlas.image), false);
    await renderer.initialize();

    final draws = [
      GpuSpriteStackDraw(
        stack: background,
        position: const ui.Offset(32, 40),
        pitch: math.pi / 2,
        scale: 4,
        depth: 0,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      ),
      GpuSpriteStackDraw(
        stack: foreground,
        position: const ui.Offset(32, 40),
        pitch: math.pi / 2,
        scale: 4,
        depth: 1,
        outline: false,
        shadow: SpriteStackShadowMode.none,
      ),
    ];

    // Interior texels must stay solid in all three snapping modes.
    for (final mode in GpuPixelArt.values) {
      renderer.pixelArt = mode;
      final image = renderer.render(width: 64, height: 64, draws: draws);
      images.add(image);
      _expectEqual(image.width, 64);
      _expectEqual(image.height, 64);
      final rgba = await _pixels(image);
      _expectEqual(_pixel(rgba, 64, 32, 28), const ui.Color(0xFFFF0000));
      _expectEqual(_pixel(rgba, 64, 32, 36), const ui.Color(0xFF0000FF));
      _expectEqual(_pixel(rgba, 64, 25, 28), const ui.Color(0xFF00FF00));
      _expectEqual(_pixel(rgba, 64, 5, 5), const ui.Color(0x00000000));
    }
    final image = images.last;
    // Exercise the ring at a new size; the original WebGL snapshot must not
    // change even after the textures for its size have been released.
    final resized = renderer.render(
      width: 80,
      height: 72,
      draws: [],
      clearColor: const ui.Color(0xFF112233),
    );
    images.add(resized);
    _expectEqual(resized.width, 80);
    _expectEqual(resized.height, 72);
    final newPixels = await _pixels(resized);
    _expectEqual(_pixel(newPixels, 80, 5, 5), const ui.Color(0xFF112233));
    final oldPixels = await _pixels(image);
    _expectEqual(_pixel(oldPixels, 64, 32, 28), const ui.Color(0xFFFF0000));

    const instanced =
        bool.fromEnvironment('SPRITE_STACK_INSTANCING', defaultValue: true);
    const persistent = instanced &&
        bool.fromEnvironment('SPRITE_STACK_PERSISTENT', defaultValue: true);
    const partial = persistent && bool.fromEnvironment('SPRITE_STACK_PARTIAL');
    // Cycle every staging slot twice. Each pass has exactly one instance,
    // and the same quad must pick up the current position, mask and shift.
    for (var i = 0; i < 11; i++) {
      final x = i < 8
          ? 16 + i
          : i < 10
              ? 23
              : 16;
      final frame = renderer.render(width: 64, height: 64, draws: [
        GpuSpriteStackDraw(
          stack: background,
          position: ui.Offset(x.toDouble(), 40),
          pitch: math.pi / 2,
          scale: 4,
          outlineColor: const ui.Color(0xFFFF00FF),
          shadowOffset: const ui.Offset(6, 0),
          shadowColor: const ui.Color(0xFF00FFFF),
        ),
      ]);
      try {
        final pixels = await _pixels(frame);
        _expectEqual(_pixel(pixels, 64, x, 32), const ui.Color(0xFF00FF00));
        _expectEqual(
            _pixel(pixels, 64, x - 10, 32), const ui.Color(0xFFFF00FF));
        _expectEqual(
            _pixel(pixels, 64, x + 24, 32), const ui.Color(0xFF00FFFF));
        _expectEqual(
            _pixel(pixels, 64, x - 13, 32), const ui.Color(0x00000000));
        // Three quads, viewport, cutout, zero shift and four ink shifts.
        _expectEqual(
            renderer.lastUploadBytes,
            i == 9 && persistent
                ? 80
                : 3 *
                        (instanced
                            ? sliceInstanceFloats * 4
                            : 6 * kSpriteStackVertexFloats * 4) +
                    80);
      } finally {
        frame.dispose();
      }
    }

    // Only the middle prop moves. All three streams must patch a nonzero
    // offset without disturbing either neighbour or leaving the old pixels.
    var sawPatch = false;
    for (var i = 0; i < 12; i++) {
      final y = i.isEven ? 32 : 64;
      final frame = renderer.render(width: 320, height: 96, draws: [
        for (var j = 0; j < 5; j++)
          GpuSpriteStackDraw(
            stack: background,
            depth: j.toDouble(),
            position: ui.Offset(32.0 + 64 * j, j == 2 ? y.toDouble() : 32),
            pitch: math.pi / 2,
            scale: 4,
            outlineColor: const ui.Color(0xFFFF00FF),
            shadowOffset: const ui.Offset(6, 0),
            shadowColor: const ui.Color(0xFF00FFFF),
          ),
      ]);
      try {
        final pixels = await _pixels(frame);
        for (var j = 0; j < 5; j++) {
          final x = 32 + 64 * j, row = (j == 2 ? y : 32) - 8;
          _expectEqual(_pixel(pixels, 320, x, row), const ui.Color(0xFF00FF00));
          _expectEqual(
              _pixel(pixels, 320, x - 10, row), const ui.Color(0xFFFF00FF));
          _expectEqual(
              _pixel(pixels, 320, x + 24, row), const ui.Color(0xFF00FFFF));
        }
        _expectEqual(
            _pixel(pixels, 320, 160, 96 - y - 8), const ui.Color(0x00000000));
        if (renderer.lastUploadBytes == 80 + 3 * sliceInstanceFloats * 4) {
          sawPatch = true;
        }
      } finally {
        frame.dispose();
      }
      // Let the backend deliver its command completion callback.
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    _expectEqual(sawPatch, partial);

    // The first column of foreground is transparent. Cropping its footprint
    // must not stretch the remaining three columns over that empty space.
    renderer.pixelArt = GpuPixelArt.soft;
    final sparse = renderer.render(width: 64, height: 64, draws: [
      GpuSpriteStackDraw(
        stack: foreground,
        position: const ui.Offset(16, 40),
        pitch: math.pi / 2,
        scale: 4,
        outlineColor: const ui.Color(0xFFFF00FF),
        shadowOffset: const ui.Offset(6, 0),
        shadowColor: const ui.Color(0xFF00FFFF),
      ),
    ]);
    images.add(sparse);
    final sparsePixels = await _pixels(sparse);
    _expectEqual(_pixel(sparsePixels, 64, 10, 32), const ui.Color(0xFFFF00FF));
    _expectEqual(_pixel(sparsePixels, 64, 14, 28), const ui.Color(0xFFFF0000));
    _expectEqual(_pixel(sparsePixels, 64, 34, 32), const ui.Color(0x00000000));
    _expectEqual(_pixel(sparsePixels, 64, 36, 32), const ui.Color(0xFF00FFFF));
    _expectEqual(_pixel(sparsePixels, 64, 47, 32), const ui.Color(0xFF00FFFF));
    _expectEqual(_pixel(sparsePixels, 64, 48, 32), const ui.Color(0x00000000));

    final scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0.7, distance: 300),
      objects: [SpriteStackSceneObject(stack: foreground)],
    );
    final sceneImage = renderer.renderScene(
      scene: scene,
      width: 64,
      height: 64,
    );
    images.add(sceneImage);
    _expectEqual(renderer.lastSceneStats.drawn, 1);
    _expectEqual(sceneImage.width, 64);

    // Two 50% black footprints over white should leave 25% white across
    // the entire intersection, regardless of triangle interpolation or order.
    final shadowScene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(distance: 300),
      shadowOffset: ui.Offset.zero,
      objects: [
        for (final x in [-0.4, 0.4])
          SpriteStackSceneObject(
            stack: background,
            position: SpriteStackPoint(x, 0, 0),
            shadow: SpriteStackShadowMode.only,
            shadowColor: const ui.Color(0x80000000),
            yaw: x,
          ),
      ],
    );
    for (var step = 0; step < 12; step++) {
      shadowScene.camera.yaw = step * math.pi / 6;
      shadowScene.zoom = 8 + step % 3 * 2.0;
      final frame = renderer.renderScene(
        scene: shadowScene,
        width: 64,
        height: 64,
        clearColor: const ui.Color(0xFFFFFFFF),
      );
      try {
        final rgba = await _pixels(frame);
        for (var y = 30; y < 34; y++) {
          for (var x = 30; x < 34; x++) {
            final value = rgba.getUint8((y * 64 + x) * 4);
            if ((value - 63).abs() > 2) {
              throw StateError(
                  'Shadow overlap at ($x, $y), step $step: $value');
            }
          }
        }
      } finally {
        frame.dispose();
      }
    }

    // The front outline must still cover the rear body after the 8-bit
    // stencil reference wraps. Extra opaque props share a distant footprint.
    Future<ByteData> overlap(int copies, {double zoom = 4}) async {
      final layered = SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 1.2, distance: 300),
        zoom: zoom,
        objects: [
          SpriteStackSceneObject(stack: background),
          for (var i = 0; i < copies; i++)
            SpriteStackSceneObject(
              stack: background,
              position: const SpriteStackPoint(8, 0, 1),
            ),
          SpriteStackSceneObject(
            stack: foreground,
            position: const SpriteStackPoint(0, 0, 3),
            outlineColor: const ui.Color(0xFFFF00FF),
          ),
        ],
      )..drawShadows = false;
      final frame = renderer.renderScene(scene: layered, width: 96, height: 64);
      images.add(frame);
      _expectEqual(renderer.lastSceneStats.drawn, copies + 2);
      return _pixels(frame);
    }

    final reference = await overlap(1);
    // Hit retained ranges, then change zoom and return. Every pixel of the
    // overlapping bodies and their outlines must match the original view.
    for (final zoom in [4.0, 4.0, 2.0, 1.0, 0.5, 1.0, 2.0, 4.0]) {
      final pixels = await overlap(1, zoom: zoom);
      if (zoom == 4) {
        for (var i = 0; i < reference.lengthInBytes; i += 4) {
          _expectEqual(pixels.getUint32(i), reference.getUint32(i));
        }
      }
    }
    final recycled = await overlap(257);
    var inkPixels = 0;
    for (var y = 0; y < 64; y++) {
      for (var x = 0; x < 96; x++) {
        final expected = _pixel(reference, 96, x, y);
        if (expected == const ui.Color(0xFFFF00FF)) inkPixels++;
        _expectEqual(_pixel(recycled, 96, x, y), expected);
      }
    }
    if (inkPixels == 0) throw StateError('Missing front outline');
  } finally {
    for (final image in images) {
      image.dispose();
    }
    renderer.dispose();
    atlas.dispose();
    background.dispose();
    foreground.dispose();
  }
}

void _expectEqual(Object actual, Object expected) {
  if (actual != expected) {
    String describe(Object value) => value is ui.Color
        ? '0x${value.toARGB32().toRadixString(16).padLeft(8, '0')}'
        : value.toString();
    throw StateError('Expected ${describe(expected)}, got ${describe(actual)}');
  }
}

Future<SpriteStack> _stack(ui.Color Function(int x, int y) color) {
  final bytes = Uint8List(4 * 4 * 4);
  for (var y = 0; y < 4; y++) {
    for (var x = 0; x < 4; x++) {
      final argb = color(x, y).toARGB32();
      final i = (y * 4 + x) * 4;
      bytes[i] = (argb >> 16) & 0xff;
      bytes[i + 1] = (argb >> 8) & 0xff;
      bytes[i + 2] = argb & 0xff;
      bytes[i + 3] = (argb >> 24) & 0xff;
    }
  }
  return SpriteStack.fromPixels(bytes, width: 4, height: 4, sliceCount: 1);
}

ui.Color _pixel(ByteData bytes, int width, int x, int y) {
  final i = (y * width + x) * 4;
  return ui.Color.fromARGB(
    bytes.getUint8(i + 3),
    bytes.getUint8(i),
    bytes.getUint8(i + 1),
    bytes.getUint8(i + 2),
  );
}
