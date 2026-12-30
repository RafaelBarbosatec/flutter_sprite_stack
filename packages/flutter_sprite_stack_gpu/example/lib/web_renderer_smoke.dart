import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';

/// Run with `flutter run -d chrome -t lib/web_renderer_smoke.dart`.
/// A real browser app is used so Flutter runs the WebGL shader asset hook
/// for the consuming target (VM/widget tests do not simulate this backend).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (!kIsWeb) throw UnsupportedError('This smoke app requires a browser.');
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

Future<void> _exerciseRenderer() async {
  final background = await _stack((_, __) => const ui.Color(0xFF00FF00));
  final foreground = await _stack((x, y) {
    if (x == 0) return const ui.Color(0x00000000);
    return y < 2 ? const ui.Color(0xFFFF0000) : const ui.Color(0xFF0000FF);
  });
  final atlas = await SpriteStackAtlas.pack([background, foreground]);
  final renderer = SpriteStackGpuRenderer(
    atlas: atlas,
    pixelArt: GpuPixelArt.off,
  );
  final images = <ui.Image>[];
  try {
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

    final image = renderer.render(width: 64, height: 64, draws: draws);
    images.add(image);
    _expectEqual(image.width, 64);
    _expectEqual(image.height, 64);
    final rgba = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    _expectEqual(_pixel(rgba, 64, 32, 28), const ui.Color(0xFFFF0000));
    _expectEqual(_pixel(rgba, 64, 32, 36), const ui.Color(0xFF0000FF));
    _expectEqual(_pixel(rgba, 64, 25, 28), const ui.Color(0xFF00FF00));
    _expectEqual(_pixel(rgba, 64, 5, 5), const ui.Color(0x00000000));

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
    final newPixels = (await resized.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    _expectEqual(_pixel(newPixels, 80, 5, 5), const ui.Color(0xFF112233));
    final oldPixels = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    _expectEqual(_pixel(oldPixels, 64, 32, 28), const ui.Color(0xFFFF0000));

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
    throw StateError('Expected $expected, got $actual');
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
