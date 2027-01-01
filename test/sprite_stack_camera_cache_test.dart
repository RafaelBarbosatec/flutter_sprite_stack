import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('orbit changes invalidate both snapshots and preserve coordinates', () {
    final camera = SpriteStackCamera.orbit();
    const point = SpriteStackPoint(14, -31, 22);
    for (final change in [
      () => camera.yaw = 2.4,
      () => camera.pitch = 2,
      () => camera.distance = 580,
      () => camera.target = point,
      () => camera.pitch = -1,
    ]) {
      final previous = camera.basis;
      change();
      final fresh = SpriteStackCamera.orbit(
        yaw: camera.yaw,
        pitch: camera.pitch,
        distance: camera.distance,
        target: camera.target,
      ).basis;
      final eye = camera.eye;
      final basis = camera.basis;
      expect(basis, isNot(same(previous)));
      expect(eye, isNot(same(previous.eye)));
      expect(basis.eye, same(eye));
      expect(eye, fresh.eye);
      final relative = point - fresh.eye;
      expect(basis.depthOf(point), relative.dot(fresh.forward));
      expect(basis.horizontalOf(point), relative.dot(fresh.right));
      expect(basis.verticalOf(point), relative.dot(fresh.up));
      expect(camera.basis, same(basis));
    }
  });

  test('equivalent orbit settings and scene zoom reuse the camera basis', () {
    final camera = SpriteStackCamera.orbit(pitch: 2);
    final scene = SpriteStackScene(camera: camera);
    final basis = camera.basis;
    expect(SpriteStackCamera.orbit(pitch: 2).basis, isNot(same(basis)));
    const size = Size(480, 320);
    const point = SpriteStackPoint(40, 10, 0);
    final before = scene.projectPoint(point, size)!;
    camera
      ..pitch = 3
      ..yaw = 0.6
      ..distance = 900
      ..target = SpriteStackPoint(0, 0, 0);
    scene.zoom = 2;
    expect(camera.basis, same(basis));
    expect(camera.eye, same(basis.eye));
    final after = scene.projectPoint(point, size)!;
    expect(after.dx - 240, closeTo(2 * (before.dx - 240), 1e-9));
    expect(after.dy - 160, closeTo(2 * (before.dy - 160), 1e-9));
  });
}
