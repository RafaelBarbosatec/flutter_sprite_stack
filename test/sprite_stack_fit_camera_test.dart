import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

/// A 200 × 200 plinth with a few props up to 60 units tall: what a diorama has
/// to keep in frame.
final List<SpriteStackPoint> _plinth = <SpriteStackPoint>[
  for (final x in <double>[-100, 100])
    for (final y in <double>[-100, 100]) SpriteStackPoint(x, y, 0),
  for (final (x, y) in const <(double, double)>[
    (-80, 60),
    (70, -40),
    (20, 90),
    (-40, -90),
  ])
    SpriteStackPoint(x, y, 60),
];

void main() {
  test('fitCamera frames every point for any target shape and yaw', () {
    for (final size in <Size>[
      const Size(256, 256),
      const Size(453, 256),
      const Size(256, 455),
      const Size(512, 240),
    ]) {
      for (final yaw in <double>[0.6, 0, 1.9, 3.4]) {
        for (final pitch in <double>[0.55, 0.62]) {
          const margin = 8.0;
          final camera = SpriteStackCamera.orbit();
          final scene = SpriteStackScene(camera: camera);
          final zoom = scene.fitCamera(
            _plinth,
            size,
            yaw: yaw,
            pitch: pitch,
            margin: margin,
          );
          expect(scene.zoom, zoom);
          expect(zoom, greaterThan(0));
          for (final point in _plinth) {
            final screen = scene.projectPoint(point, size);
            expect(screen, isNotNull, reason: '$size @ $yaw: behind the eye');
            expect(
              screen!.dx,
              inInclusiveRange(margin - 1e-6, size.width - margin + 1e-6),
              reason: '$size @ yaw $yaw pitch $pitch: $point -> $screen',
            );
            expect(
              screen.dy,
              inInclusiveRange(margin - 1e-6, size.height - margin + 1e-6),
              reason: '$size @ yaw $yaw pitch $pitch: $point -> $screen',
            );
          }
        }
      }
    }
  });

  test('fitCamera pulls the eye back far enough to read as parallel', () {
    final camera = SpriteStackCamera.orbit();
    final scene = SpriteStackScene(camera: camera);
    scene.fitCamera(_plinth, const Size(256, 256), yaw: 0.75, pitch: 0.62);
    final basis = camera.basis;

    var minScale = double.infinity;
    var maxScale = 0.0;
    var minElevation = double.infinity;
    var maxElevation = 0.0;
    for (final point in _plinth) {
      final depth = basis.depthOf(point);
      expect(depth, greaterThan(0));
      final scale = camera.distance / depth;
      minScale = math.min(minScale, scale);
      maxScale = math.max(maxScale, scale);
      final dx = point.x - basis.eye.x;
      final dy = point.y - basis.eye.y;
      final elevation =
          math.atan2(basis.eye.z - point.z, math.sqrt(dx * dx + dy * dy));
      minElevation = math.min(minElevation, elevation);
      maxElevation = math.max(maxElevation, elevation);
    }
    // Under 0.5% of scale and half a degree of elevation across the props:
    // the same shapes everywhere, which is what a diorama grid needs.
    expect(maxScale / minScale, lessThan(1.005));
    expect(maxElevation - minElevation, lessThan(0.005));
  });

  test('the solved distance follows the size of the scene', () {
    final small = SpriteStackCamera.orbit();
    SpriteStackScene(camera: small).fitCamera(_plinth, const Size(256, 256));
    final large = SpriteStackCamera.orbit();
    SpriteStackScene(camera: large).fitCamera(
      <SpriteStackPoint>[
        for (final point in _plinth)
          SpriteStackPoint(point.x * 10, point.y * 10, point.z * 10),
      ],
      const Size(256, 256),
    );
    expect(large.distance / small.distance, closeTo(10, 1e-6));
  });

  test('an explicit distance is respected and still frames the points', () {
    final camera = SpriteStackCamera.orbit();
    final scene = SpriteStackScene(camera: camera);
    scene.fitCamera(_plinth, const Size(320, 200), distance: 900, margin: 12);
    expect(camera.distance, 900);
    for (final point in _plinth) {
      final screen = scene.projectPoint(point, const Size(320, 200));
      expect(screen, isNotNull);
      expect(screen!.dx, inInclusiveRange(11.999, 308.001));
      expect(screen.dy, inInclusiveRange(11.999, 188.001));
    }
  });

  test('nothing to fit leaves the scene alone', () {
    final camera = SpriteStackCamera.orbit(yaw: 0.3, distance: 450);
    final scene = SpriteStackScene(camera: camera, zoom: 2.5);
    expect(
        scene.fitCamera(const <SpriteStackPoint>[], const Size(256, 256)), 2.5);
    expect(scene.fitCamera(_plinth, Size.zero), 2.5);
    expect(camera.yaw, 0.3);
    expect(camera.distance, 450);
  });

  test('a fitted scene paints the same camera it reports', () {
    final camera = SpriteStackCamera.orbit();
    final scene = SpriteStackScene(camera: camera);
    final zoom = scene.fitCamera(
      _plinth,
      const Size(256, 256),
      yaw: 1.2,
      pitch: 0.5,
    );
    // The camera is the scene's own object: the fit is what gets painted.
    expect(scene.camera, same(camera));
    expect(camera.yaw, 1.2);
    expect(camera.pitch, 0.5);
    expect(scene.zoom, zoom);
  });
}
