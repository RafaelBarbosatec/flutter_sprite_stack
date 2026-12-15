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

  test('a follow floor with grid lines has no holes under the camera',
      () async {
    // Grid lines are the geometry that projects farthest: a line passing next to
    // the eye is clipped at the near plane but still runs kilometres sideways.
    // Before the screen-space clip those coordinates overflowed the rasteriser.
    final painted = await _render(
      SpriteStackScene(
        camera: SpriteStackCamera.orbit(
          yaw: 0.4,
          pitch: 0.5,
          distance: 600,
          target: const SpriteStackPoint(4000, 2500, 0),
        ),
        zoom: 1.5,
        background: const ui.Color(0xFF00FF00),
        ground: const SpriteStackGround(
          extent: 2600,
          step: 100,
          cellSize: 100,
          color: ui.Color(0x332E4050),
          axisColor: ui.Color(0x664E6A84),
          checker: [ui.Color(0xFF101B26), ui.Color(0xFF16232F)],
          followCamera: true,
        ),
      ),
      canvas,
    );

    // Every sample in the lower half is floor or a grid line, never backdrop.
    for (var y = canvas.height * 0.55; y < canvas.height; y += 7) {
      for (var x = 3.0; x < canvas.width; x += 11) {
        expect(
          pixelAt(painted, Offset(x, y)),
          isNot(backdrop),
          reason: 'backdrop showing through the floor at ($x, $y)',
        );
      }
    }

    // And the grid lines still reach the canvas: at least one sample differs
    // from the two checker tones.
    final tones = {0x101B26, 0x16232F};
    var gridPixels = 0;
    for (var y = canvas.height * 0.55; y < canvas.height; y += 1) {
      for (var x = 0.0; x < canvas.width; x += 1) {
        if (!tones.contains(pixelAt(painted, Offset(x, y)))) gridPixels++;
      }
    }
    expect(gridPixels, greaterThan(0), reason: 'grid lines were all clipped');
  });

  test('a dense floor exceeding the initial batch capacity paints every cell',
      () async {
    // 2400 * 2 / 90 = 54x54 = 2916 cells (> 1024 quads / 4096 vertices), so the
    // ground batcher has to grow its vertex buffer mid-frame without dropping
    // earlier cells.
    final dense = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: 0.4,
        pitch: 1.15,
        distance: 520,
        target: SpriteStackPoint.zero,
      ),
      zoom: 1.0,
      background: const ui.Color(0xFF00FF00),
      ground: const SpriteStackGround(
        extent: 2400,
        step: 0,
        cellSize: 90,
        checker: [ui.Color(0xFF101B26), ui.Color(0xFF16232F)],
      ),
    );

    final painted = await _render(dense, canvas);

    // Every sample across the entire lower 80% of the canvas must be floor
    // (never backdrop from a lost/zeroed vertex batch).
    for (var y = canvas.height * 0.25; y < canvas.height; y += 9) {
      for (var x = 4.0; x < canvas.width; x += 13) {
        expect(
          pixelAt(painted, Offset(x, y)),
          isNot(backdrop),
          reason: 'backdrop showing through dense floor at ($x, $y)',
        );
      }
    }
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
