import 'dart:ui' show Offset;

import 'sprite_stack_collision.dart';
import 'sprite_stack_point.dart';
import 'sprite_stack_scene.dart';

/// Where a `SpriteStackScene.raycastGround` ray first hit a collider.
///
/// [body] is the oriented box the ray entered, so [object] tells you *which*
/// prop it was — the same identity the move and overlap queries use.
class SpriteStackRayHit {
  const SpriteStackRayHit({
    required this.body,
    required this.point,
    required this.distance,
  });

  /// The box the ray entered.
  final SpriteStackCollisionBody body;

  /// World point where the ray entered the box.
  ///
  /// `raycastGround` leaves it on the ground plane (`z = 0`); the 3D `raycast`
  /// keeps the height at which the ray crossed the face.
  final SpriteStackPoint point;

  /// Distance from the ray origin to [point], in world units.
  final double distance;

  /// The prop behind [body], or `null` when the body was built by hand.
  SpriteStackSceneObject? get object => body.object;

  /// [point] as a ground-plane offset, dropping `z`.
  Offset get offset => Offset(point.x, point.y);

  @override
  String toString() => 'SpriteStackRayHit(distance: '
      '${distance.toStringAsFixed(2)}, point: $point, body: $body)';
}
