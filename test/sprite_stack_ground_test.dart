import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Offset, Size;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const canvas = Size(400, 300);
  const backdrop = 0x00FF00; // green, easy to spot against any floor colour
  const floor = 0x000000;

  SpriteStackScene scene({
    required bool followCamera,
    required SpriteStackPoint target,
    List<int> checker = const [floor],
  }) =>
      SpriteStackScene(
        camera: SpriteStackCamera.orbit(
          yaw: 0,
          pitch: 0.5,
          distance: 600,
          target: target,
        ),
        zoom: 1.5,
        background: const ui.Color(0xFF00FF00),
        ground: SpriteStackGround(
          // Wide enough that the near ground under the camera is inside the
          // window even when the eye is 5 km from the origin.
          extent: 1000,
          step: 0,
          cellSize: 100,
          checker: [for (final value in checker) ui.Color(0xFF000000 | value)],
          followCamera: followCamera,
        ),
      );

  /// Pixel colour at a canvas position, as 0xRRGGBB.
  int pixelAt(Uint8List rgba, Offset at) {
    final x = at.dx.round().clamp(0, canvas.width.toInt() - 1);
    final y = at.dy.round().clamp(0, canvas.height.toInt() - 1);
    final offset = (y * canvas.width.toInt() + x) * 4;
    return (rgba[offset] << 16) | (rgba[offset + 1] << 8) | rgba[offset + 2];
  }

  // A camera that has travelled far past the anchored floor's edge.
  const farTarget = SpriteStackPoint(5000, 3000, 0);
  final bottomCentre = Offset(canvas.width / 2, canvas.height * 0.9);

  test('an anchored floor leaves a hole once the camera travels past it',
      () async {
    final painted = await _render(
      scene(followCamera: false, target: farTarget),
      canvas,
    );

    // This is the bug: the floor is 5 km behind, so the near ground under the
    // camera is backdrop showing through.
    expect(pixelAt(painted, bottomCentre), backdrop);
  });

  test('followCamera keeps the floor under a camera that travelled away',
      () async {
    final painted = await _render(
      scene(followCamera: true, target: farTarget),
      canvas,
    );

    expect(pixelAt(painted, bottomCentre), floor);
  });

  test('the checker stays locked to world coordinates when the window snaps',
      () async {
    // Two colours, no fade, so a parity slip shows up immediately.
    const red = 0xFF0000;
    const blue = 0x0000FF;
    final point = const SpriteStackPoint(50, 50, 0);

    final atOrigin = scene(
      followCamera: true,
      target: SpriteStackPoint.zero,
      checker: const [red, blue],
    );
    final oneCellOver = scene(
      followCamera: true,
      target: const SpriteStackPoint(100, 0, 0),
      checker: const [red, blue],
    );

    // The window shifted by exactly one cell between these two cameras, which
    // used to be where a naive implementation flipped every colour.
    final first = await _render(atOrigin, canvas);
    final second = await _render(oneCellOver, canvas);

    final firstScreen = atOrigin.projectPoint(point, canvas)!;
    final secondScreen = oneCellOver.projectPoint(point, canvas)!;

    expect(pixelAt(first, firstScreen), pixelAt(second, secondScreen));
  });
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
