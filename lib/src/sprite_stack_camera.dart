import 'dart:math' as math;

import 'sprite_stack_point.dart';

/// An orbiting camera for a `SpriteStackScene`.
///
/// The camera looks at [target] from a sphere of radius [distance]. [yaw] moves
/// it around the vertical axis and [pitch] raises it towards a top-down view
/// (`pi / 2` is clamped just short of straight down, where the basis would
/// degenerate).
///
/// World units are art pixels (see [SpriteStackPoint]), so a scene can place
/// props at their natural size.
///
/// For a camera that frames a whole scene the way a diorama is shot — pulled
/// far back so the projection reads parallel, zoom and target solved for the
/// canvas — use [SpriteStackScene.fitCamera].
class SpriteStackCamera {
  SpriteStackCamera.orbit({
    double yaw = 0.6,
    double pitch = 0.55,
    double distance = 900,
    SpriteStackPoint target = SpriteStackPoint.zero,
    this.near = 1,
  })  : _yaw = yaw,
        _pitch = _clampPitch(pitch),
        _distance = distance,
        _target = target;

  /// Highest allowed pitch: just short of `pi / 2`.
  static const double maxPitch = math.pi / 2 - 0.001;

  static double _clampPitch(double value) =>
      value.clamp(0.0, maxPitch).toDouble();

  SpriteStackPoint? _cachedEye;
  SpriteStackCameraBasis? _cachedBasis;

  void _invalidate() {
    _cachedEye = null;
    _cachedBasis = null;
  }

  double _yaw;
  double _pitch;
  double _distance;
  SpriteStackPoint _target;

  /// Rotation around the vertical axis, in radians.
  double get yaw => _yaw;
  set yaw(double value) {
    if (_yaw != value) _invalidate();
    _yaw = value;
  }

  /// Distance from [target] to the camera, in world units.
  double get distance => _distance;
  set distance(double value) {
    if (_distance != value) _invalidate();
    _distance = value;
  }

  /// Point the camera looks at.
  SpriteStackPoint get target => _target;
  set target(SpriteStackPoint value) {
    if (_target != value) _invalidate();
    _target = value;
  }

  /// Anything closer than this to the camera is clipped.
  final double near;

  /// Elevation above the ground plane, in radians (`0..pi / 2`).
  double get pitch => _pitch;
  set pitch(double value) {
    value = _clampPitch(value);
    if (_pitch != value) _invalidate();
    _pitch = value;
  }

  /// Camera position in world space.
  SpriteStackPoint get eye => _cachedEye ??= _computeEye();

  SpriteStackPoint _computeEye() {
    final cosPitch = math.cos(_pitch);
    return SpriteStackPoint(
      target.x + distance * math.sin(yaw) * cosPitch,
      target.y - distance * math.cos(yaw) * cosPitch,
      target.z + distance * math.sin(_pitch),
    );
  }

  /// Orthonormal camera basis, reused until the orbit changes.
  SpriteStackCameraBasis get basis => _cachedBasis ??= _computeBasis();

  SpriteStackCameraBasis _computeBasis() {
    final eye = this.eye;
    final forward = (target - eye).normalized;
    var right = forward.cross(const SpriteStackPoint(0, 0, 1));
    if (right.length < 1e-9) {
      // Looking straight down/up: any horizontal axis works as "right".
      right = const SpriteStackPoint(1, 0, 0);
    } else {
      right = right.normalized;
    }
    final up = right.cross(forward).normalized;
    return SpriteStackCameraBasis(
      eye: eye,
      forward: forward,
      right: right,
      up: up,
    );
  }
}

/// Orthonormal basis of a [SpriteStackCamera]: where it is and which way its
/// axes point.
class SpriteStackCameraBasis {
  const SpriteStackCameraBasis({
    required this.eye,
    required this.forward,
    required this.right,
    required this.up,
  });

  /// Camera position in world space.
  final SpriteStackPoint eye;

  /// Unit vector from [eye] towards the target.
  final SpriteStackPoint forward;

  /// Unit vector pointing right on screen.
  final SpriteStackPoint right;

  /// Unit vector pointing up on screen.
  final SpriteStackPoint up;

  double _coordinate(SpriteStackPoint point, SpriteStackPoint axis) =>
      (point.x - eye.x) * axis.x +
      (point.y - eye.y) * axis.y +
      (point.z - eye.z) * axis.z;

  /// Camera-space depth of [point]: smaller is closer, negative is behind.
  double depthOf(SpriteStackPoint point) => _coordinate(point, forward);

  /// Camera-space horizontal coordinate of [point].
  double horizontalOf(SpriteStackPoint point) => _coordinate(point, right);

  /// Camera-space vertical coordinate of [point].
  double verticalOf(SpriteStackPoint point) => _coordinate(point, up);
}
