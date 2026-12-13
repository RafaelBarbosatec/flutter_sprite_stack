import 'dart:math' as math;

import 'sprite_stack_camera.dart';
import 'sprite_stack_point.dart';
import 'sprite_stack_raycast.dart';
import 'sprite_stack_scene.dart';

/// Outcome of one [SpriteStackCameraOcclusion.update].
class SpriteStackCameraOcclusionResult {
  const SpriteStackCameraOcclusionResult({
    required this.distance,
    required this.requestedDistance,
    required this.occluded,
    this.hit,
  });

  /// Effective boom distance applied to the camera.
  final double distance;

  /// Distance the caller asked for, before occlusion.
  final double requestedDistance;

  /// Whether something stood between the subject and the camera.
  final bool occluded;

  /// Nearest body that blocked the view, or `null` when the line was clear.
  final SpriteStackRayHit? hit;

  /// The prop behind [hit], when the body came from a scene object.
  SpriteStackSceneObject? get occluder => hit?.object;

  @override
  String toString() => 'SpriteStackCameraOcclusionResult('
      'distance: ${distance.toStringAsFixed(1)}, '
      'requested: ${requestedDistance.toStringAsFixed(1)}, '
      'occluded: $occluded)';
}

/// Pulls a chase camera in when a prop stands between it and the subject.
///
/// A third-person camera trails the subject on a boom. In a street or a
/// courtyard a building, house or tree can end up exactly on that boom: the
/// subject disappears behind it even though the camera is doing what it was
/// told. This helper casts a ray from the subject to the desired eye and, when
/// it hits a collider, shortens the boom to keep the camera in front of it.
///
/// ```dart
/// final occlusion = SpriteStackCameraOcclusion(
///   desiredDistance: 900,
///   ignore: playerObject, // the avatar has a collider too
/// );
///
/// // per frame, after the follow camera moved the target/yaw
/// occlusion.update(
///   scene,
///   scene.camera,
///   subject: player.position,
///   dt: dt,
/// );
/// ```
///
/// The pull-in is immediate — clipping is worse than a sudden zoom — while the
/// way back out is smoothed by [recoveryRate], so passing a lamppost does not
/// make the camera pump. Pass `dt: 0` to snap both ways.
///
/// Only **blocking colliders** occlude: a prop needs a
/// [SpriteStackSceneObject.collider], and triggers never count. Bodies no
/// taller than [stepHeight] are skipped, matching [SpriteStackScene.move].
///
/// The helper owns [SpriteStackCamera.distance] while it is in use: set
/// [desiredDistance] to zoom instead of writing `camera.distance` directly.
class SpriteStackCameraOcclusion {
  SpriteStackCameraOcclusion({
    this.desiredDistance,
    this.margin = 14,
    this.minDistance = 48,
    this.recoveryRate = 6,
    this.probeHeight = 20,
    this.stepHeight = 0,
    this.ignore,
  })  : assert(margin >= 0, 'margin must not be negative'),
        assert(minDistance >= 0, 'minDistance must not be negative'),
        assert(recoveryRate >= 0, 'recoveryRate must not be negative'),
        assert(probeHeight >= 0, 'probeHeight must not be negative');

  /// Boom distance the camera should use when nothing blocks the view.
  ///
  /// When `null`, the first [update] captures the camera's current distance and
  /// keeps it as the requested distance.
  double? desiredDistance;

  /// Gap kept between the camera and the occluder, in world units.
  double margin;

  /// The camera never comes closer than this to the subject.
  double minDistance;

  /// How fast the boom returns to [desiredDistance] once the view clears, per
  /// second. `0` keeps the camera where it was until something else moves it.
  double recoveryRate;

  /// Height above the subject where the occlusion ray starts, in world units.
  ///
  /// This is roughly the subject's chest: casting from the feet would let a
  /// curb block the camera, casting from the head would let it see over walls
  /// that still hide the body.
  double probeHeight;

  /// Bodies no taller than this are ignored, matching `scene.move`.
  double stepHeight;

  /// The subject's own scene object, skipped by the ray.
  SpriteStackSceneObject? ignore;

  double? _requested;
  double _distance = double.nan;
  SpriteStackRayHit? _lastHit;

  /// Effective distance applied to the camera by the last [update].
  double get distance => _distance;

  /// Whether the last [update] found an occluder.
  bool get isOccluded => _lastHit != null;

  /// Nearest body that blocked the last [update], if any.
  SpriteStackRayHit? get lastHit => _lastHit;

  /// Casts the ray, resolves the boom distance and writes it to [camera].
  ///
  /// [subject] is the point that must stay visible — usually the avatar's feet
  /// or its ground position. [desiredDistance] overrides the field for this
  /// call. Returns the result so callers can react (fade the occluder, play a
  /// sound, show a marker).
  SpriteStackCameraOcclusionResult update(
    SpriteStackScene scene,
    SpriteStackCamera camera, {
    required SpriteStackPoint subject,
    double? desiredDistance,
    double dt = 0,
  }) {
    final requested = desiredDistance ??
        this.desiredDistance ??
        _requested ??
        camera.distance;
    _requested = requested;

    // The eye at the requested distance, on the camera's boom.
    final cosPitch = math.cos(camera.pitch);
    final boom = SpriteStackPoint(
      math.sin(camera.yaw) * cosPitch,
      -math.cos(camera.yaw) * cosPitch,
      math.sin(camera.pitch),
    );
    final eye = camera.target + boom * requested;
    final origin = subject + SpriteStackPoint(0, 0, probeHeight);
    final toEye = eye - origin;
    final length = toEye.length;

    SpriteStackRayHit? hit;
    if (length > 1e-6 && requested > minDistance) {
      hit = scene.raycast(
        origin,
        toEye * (1 / length),
        maxDistance: length,
        ignore: ignore,
        stepHeight: stepHeight,
      );
    }

    var allowed = requested;
    if (hit != null) {
      // Pull back by the blocked part of the ray plus the safety margin.
      final blocked = length - hit.distance + margin;
      allowed = math.max(minDistance, requested - blocked);
      if (allowed > requested) allowed = requested;
    }

    // Pull in immediately; ease back out so passing a prop does not pump.
    if (_distance.isNaN || allowed < _distance || dt <= 0) {
      _distance = allowed;
    } else {
      final factor = 1 - math.exp(-recoveryRate * dt);
      _distance += (allowed - _distance) * factor;
    }
    if (_distance > requested) _distance = requested;
    camera.distance = _distance;
    _lastHit = hit;

    return SpriteStackCameraOcclusionResult(
      distance: _distance,
      requestedDistance: requested,
      occluded: hit != null,
      hit: hit,
    );
  }
}
