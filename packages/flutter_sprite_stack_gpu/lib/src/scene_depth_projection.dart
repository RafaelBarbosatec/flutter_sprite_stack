import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// Reference projection for depth testing horizontal voxel slices.
///
/// A screen sample defines a camera ray. Intersecting that ray with a slice's
/// world-space Z plane gives camera-space depth at that sample. This is
/// independent of the order or bounding boxes of other scene objects.
///
/// Scene batches store an inverse-depth plane per slice for the vertex shader.
class SceneDepthProjection {
  SceneDepthProjection({
    required this.basis,
    required this.viewport,
    required this.focalLength,
    required this.near,
  })  : assert(focalLength > 0),
        assert(near > 0);

  final SpriteStackCameraBasis basis;
  final Size viewport;
  final double focalLength;
  final double near;

  // Capture only the camera components used by inverseDepthPlane. A fresh
  // projection is constructed each frame, even when the camera is still.
  late final planeKey = (
    basis.eye.z,
    basis.forward.z,
    basis.right.z,
    basis.up.z,
    viewport,
    focalLength
  );

  /// Camera-space depth at the intersection, or null outside the visible ray.
  double? depthAt(Offset screen, double worldZ) {
    final ray = basis.forward +
        basis.right * ((screen.dx - viewport.width / 2) / focalLength) -
        basis.up * ((screen.dy - viewport.height / 2) / focalLength);
    if (ray.z.abs() < 1e-10) return null;
    final depth = (worldZ - basis.eye.z) / ray.z;
    if (!depth.isFinite || depth < near) return null;
    return depth;
  }

  /// Inverse camera depth is affine in screen coordinates on a horizontal
  /// plane. A GPU can interpolate this value before mapping it to its depth
  /// buffer. Null denotes a plane through the eye, which needs clipping.
  ({double x, double y, double constant})? inverseDepthPlane(double worldZ) {
    final dz = worldZ - basis.eye.z;
    if (dz.abs() < 1e-10) return null;
    final x = basis.right.z / (focalLength * dz);
    final y = -basis.up.z / (focalLength * dz);
    return (
      x: x,
      y: y,
      constant: basis.forward.z / dz -
          x * viewport.width / 2 -
          y * viewport.height / 2,
    );
  }
}
