import 'dart:math' as math;
import 'dart:ui';

import 'sprite_stack_point.dart';

/// A playable region on the ground plane, with an optional soft edge.
///
/// [SpriteStackScene.move] resolves props; it has no idea where the world ends.
/// A bounds adds that limit without turning it into a wall in the middle of a
/// field:
///
/// * inside the region, nothing happens;
/// * up to [softMargin] past the edge, the move is allowed but
///   [SpriteStackWorldBoundsResult.penetration] reports how far out the body
///   is, which is the hook for grass friction, a warning HUD or a steering
///   nudge;
/// * past [softMargin], the move is clamped back to the soft edge.
///
/// ```dart
/// final bounds = SpriteStackWorldBounds.rect(track, softMargin: 120);
///
/// final moved = scene.move(
///   car.position,
///   delta: velocity * dt,
///   radius: 14,
///   bounds: bounds,
/// );
/// car.position = moved.position;
/// if (moved.bounds case final contact? when contact.outside) {
///   speed *= 1 - 0.06 * (contact.penetration / bounds.softMargin); // grass
/// }
/// ```
///
/// Like every other volume in the package, the region constrains the **body**,
/// not its centre: a circle of `radius` must fit inside the region, so the
/// effective edge is pulled in by that radius.
class SpriteStackWorldBounds {
  /// A rectangular region. [rect] is in world units, on the ground plane.
  const SpriteStackWorldBounds.rect(Rect rect, {this.softMargin = 0})
      : _rect = rect,
        _centre = null,
        _radius = 0;

  /// A circular region centred on [centre], in world units on the ground
  /// plane.
  const SpriteStackWorldBounds.circle(
    SpriteStackPoint centre,
    double radius, {
    this.softMargin = 0,
  })  : _rect = null,
        _centre = centre,
        _radius = radius;

  final Rect? _rect;
  final SpriteStackPoint? _centre;
  final double _radius;

  /// How far a body may travel past the edge before the move is clamped, in
  /// world units.
  ///
  /// `0` makes the edge hard. `0 < softMargin < ∞` leaves a band the caller can
  /// use for friction, warnings or a push-back force.
  final double softMargin;

  /// Whether this is a circular region.
  bool get isCircle => _centre != null;

  /// The rectangle, for [SpriteStackWorldBounds.rect]. `null` when circular.
  Rect? get rect => _rect;

  /// The centre, for [SpriteStackWorldBounds.circle]. `null` when rectangular.
  SpriteStackPoint? get circleCentre => _centre;

  /// The radius, for [SpriteStackWorldBounds.circle]. `0` when rectangular.
  double get circleRadius => _radius;

  /// Whether a body of [radius] centred on [point] is inside the region.
  bool contains(Offset point, {double radius = 0}) =>
      _pushToInside(point, radius) == Offset.zero;

  /// How far a body of [radius] centred on [point] is outside the region, in
  /// world units. `0` when it fits.
  ///
  /// For a corner this is the radial distance to the nearest valid centre, so
  /// it stays correct for a circular body.
  double penetrationOf(Offset point, {double radius = 0}) =>
      _pushToInside(point, radius).distance;

  /// Applies the region to [point] and describes the result.
  ///
  /// The returned position is inside the region or exactly on its soft edge;
  /// the caller keeps it only if it wants the clamp. Read
  /// [SpriteStackWorldBoundsResult.penetration] to react *before* the hard
  /// limit.
  SpriteStackWorldBoundsResult constrain(
    Offset point, {
    double radius = 0,
  }) {
    final push = _pushToInside(point, radius);
    final penetration = push.distance;
    if (penetration <= softMargin) {
      return SpriteStackWorldBoundsResult(
        position: point,
        penetration: penetration,
        pushDirection: penetration > 0 ? push / penetration : Offset.zero,
        softMargin: softMargin,
      );
    }
    final direction = push / penetration;
    final amount = penetration - softMargin;
    return SpriteStackWorldBoundsResult(
      position: point + direction * amount,
      penetration: penetration,
      pushDirection: direction,
      softMargin: softMargin,
    );
  }

  /// Smallest translation that puts the body back inside the region.
  ///
  /// Non-zero only when the body centre is outside the region deflated by
  /// [radius]. Its length is the penetration and its direction points inward.
  Offset _pushToInside(Offset point, double radius) {
    final rect = _rect;
    if (rect == null) {
      final centre = _centre!;
      final dx = point.dx - centre.x;
      final dy = point.dy - centre.y;
      final distance = math.sqrt(dx * dx + dy * dy);
      final allowed = math.max(0.0, _radius - radius);
      if (distance <= allowed) return Offset.zero;
      final scale = (distance - allowed) / distance;
      return Offset(-dx * scale, -dy * scale);
    }

    final minX = rect.left + radius;
    final maxX = rect.right - radius;
    final minY = rect.top + radius;
    final maxY = rect.bottom - radius;

    final dx = minX > maxX
        ? rect.center.dx - point.dx
        : point.dx < minX
            ? minX - point.dx
            : point.dx > maxX
                ? maxX - point.dx
                : 0.0;
    final dy = minY > maxY
        ? rect.center.dy - point.dy
        : point.dy < minY
            ? minY - point.dy
            : point.dy > maxY
                ? maxY - point.dy
                : 0.0;
    return Offset(dx, dy);
  }

  @override
  String toString() => isCircle
      ? 'SpriteStackWorldBounds.circle(${_centre!}, $_radius, '
          'softMargin: $softMargin)'
      : 'SpriteStackWorldBounds.rect($_rect, softMargin: $softMargin)';
}

/// Where a body ended up relative to a [SpriteStackWorldBounds].
class SpriteStackWorldBoundsResult {
  const SpriteStackWorldBoundsResult({
    required this.position,
    required this.penetration,
    required this.pushDirection,
    required this.softMargin,
  });

  /// The input point, or the point clamped to the soft edge.
  final Offset position;

  /// How far the input was outside the region, in world units. `0` when it fit.
  final double penetration;

  /// Unit vector pointing from the body towards the inside of the region.
  ///
  /// `Offset.zero` when the body is inside.
  final Offset pushDirection;

  /// The [SpriteStackWorldBounds.softMargin] this result was computed with.
  final double softMargin;

  /// Whether the input was outside the region, even if only in the soft band.
  bool get outside => penetration > 1e-9;

  /// Whether the input was past the soft edge, so [position] was clamped.
  bool get clamped => penetration - softMargin > 1e-9;

  /// How far into the soft band the body is, from `0` to [softMargin].
  double get band => math.min(penetration, softMargin);

  @override
  String toString() => 'SpriteStackWorldBoundsResult(position: $position, '
      'penetration: ${penetration.toStringAsFixed(2)}, '
      'clamped: $clamped)';
}
