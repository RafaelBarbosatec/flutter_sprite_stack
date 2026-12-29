import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('transparent corners do not block selection at different angles',
      () async {
    const w = 24, h = 24, n = 5;
    final pixels = Uint8List(w * n * h * 4);
    for (var z = 0; z < n; z++) {
      for (var y = 9; y < 15; y++) {
        for (var x = 9; x < 15; x++) {
          final i = (y * w * n + z * w + x) * 4;
          pixels[i] = 255;
          pixels[i + 3] = 255;
        }
      }
    }
    final stack = await SpriteStack.fromPixels(pixels,
        width: w * n, height: h, sliceCount: n);
    addTearDown(stack.dispose);
    final prop = SpriteStackSceneObject(stack: stack, scale: 4);
    final scene = SpriteStackScene(objects: [prop]);
    const size = Size(900, 600);
    for (var i = 0; i < 24; i++) {
      scene.camera.yaw = i * math.pi / 12;
      final p = scene.projectObject(prop, size)!;
      final corner = p.bounds.topLeft + const Offset(1, 1);
      expect(scene.objectAt(corner, size, hitSlop: 0), isNull,
          reason: 'angle $i');
      expect(scene.objectAt(corner, size, pixelPerfect: false), same(prop),
          reason: 'rectangle at angle $i');
      expect(scene.objectAt(p.position - const Offset(0, 2), size, hitSlop: 0),
          same(prop),
          reason: 'visible center at angle $i');
    }
    expect(
        scene.objectAt(scene.projectObject(prop, size)!.position, size,
            where: (_) => false),
        isNull);
  });
  test('screen-space slop helps small targets without filling empty space',
      () async {
    const w = 24, h = 24;
    final pixels = Uint8List(w * h * 4);
    for (var y = 9; y < 15; y++) {
      for (var x = 9; x < 15; x++) {
        pixels[(y * w + x) * 4 + 3] = 255;
      }
    }
    final stack = await SpriteStack.fromPixels(pixels,
        width: w, height: h, sliceCount: 1);
    addTearDown(stack.dispose);
    final prop =
        SpriteStackSceneObject(stack: stack, scale: 4, billboard: true);
    final scene = SpriteStackScene(objects: [prop]);
    const size = Size(900, 600);
    final p = scene.projectObject(prop, size)!;
    final position = p.position +
        stack.anchorOffset(
            anchor: SpriteStackAnchor.footprintCentre,
            yaw: p.yaw,
            pitch: p.pitch,
            scale: p.scale);
    final ax = position.dx.roundToDouble();
    final ay = (position.dy - h * SpriteStack.squashFor(p.pitch) * p.scale / 2)
        .roundToDouble();
    final justOutside = Offset(ax + 3 * p.scale + 1, ay);
    expect(scene.objectAt(justOutside, size, hitSlop: 0), isNull);
    expect(scene.objectAt(justOutside, size, hitSlop: 3), same(prop));
    expect(scene.objectAt(justOutside + const Offset(30, 0), size, hitSlop: 3),
        isNull);
  });
}
