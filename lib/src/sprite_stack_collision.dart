import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'sprite_stack_point.dart';
import 'sprite_stack_scene.dart';
import 'sprite_stack_world_bounds.dart';

/// The layer a [SpriteStackCollider] belongs to when it does not pick one:
/// bit 0. Everything collides with everything by default, so an existing scene
/// keeps behaving the same.
const int kSpriteStackDefaultCollisionLayer = 1;

/// The mask a query uses when it does not pick one: every bit set (`-1`), so
/// every collider is considered.
const int kSpriteStackAllCollisionLayers = -1;

/// Collision proxy authored on a `SpriteStackSceneObject`.
///
/// A prop with a collider blocks movement; a prop without one is walk-through.
/// The proxy is a box on the ground plane (`z = 0`), sized from the stack's
/// `SpriteStackVolume` by default — the volume is the geometry, never the
/// sprite pixels. That keeps collision independent from the yaw the renderer
/// happens to pick and from the pixel art's transparency.
///
/// Every length is in **art pixels**, the same unit as the asset, and is
/// scaled by `SpriteStackSceneObject.scale`. The scene rotates the box by the
/// object's yaw, so it follows the prop as it turns.
///
/// ```dart
/// // Footprint from the volume: tight bounds of the solid voxels.
/// SpriteStackSceneObject(stack: house, collider: const SpriteStackCollider())
///
/// // Hand-authored footprint, for stacks built with SpriteStack.fromImage()
/// // (no raw pixels, so no volume).
/// SpriteStackSceneObject(
///   stack: house,
///   collider: const SpriteStackCollider(size: Size(40, 30), height: 29),
/// )
/// ```
class SpriteStackCollider {
  const SpriteStackCollider({
    this.padding = 0,
    this.size,
    this.offset = Offset.zero,
    this.height,
    this.alphaThreshold = 128,
    this.trigger = false,
    this.layer = kSpriteStackDefaultCollisionLayer,
  });

  /// Extra margin around the footprint, in art pixels.
  ///
  /// Useful for foliage or gaps in the art that should still feel solid.
  final double padding;

  /// Explicit footprint in art pixels: `width` spans the slice `x` axis and
  /// `height` spans the slice `y` (depth) axis.
  ///
  /// When `null`, the footprint is the tight bounds of the stack volume's
  /// solid voxels. Setting it lets a stack built with `SpriteStack.fromImage`
  /// — which cannot be read back — still collide.
  final Size? size;

  /// Offset of the footprint centre from its natural position, in art pixels,
  /// in the prop's local frame.
  ///
  /// The natural position is `SpriteStackSceneObject.position` itself, which is
  /// also where the sprite is drawn from, so `Offset.zero` keeps the proxy
  /// centred on the prop. `+x` is the prop's local right, `+y` its local
  /// forward, and the offset rotates with the prop. Use it to shift the proxy
  /// for art whose solid part is not centred in the strip.
  final Offset offset;

  /// Height of the proxy above the ground, in art pixels (one unit per
  /// slice). `null` derives it from the volume, or leaves it unlimited when
  /// [size] is set.
  ///
  /// Used only by `SpriteStackScene.move(stepHeight:)`: a proxy no taller than
  /// the step height can be walked over.
  final double? height;

  /// Alpha at or above which a voxel counts as solid when deriving the
  /// footprint from the volume.
  final int alphaThreshold;

  /// Whether this proxy is a **trigger** instead of a wall.
  ///
  /// A trigger is a real box that [SpriteStackScene.collisionsAt] and
  /// `SpriteStackCollisionTracker.updateAt` report, but it never blocks:
  /// [SpriteStackScene.move], [SpriteStackScene.blocks], `raycast`,
  /// `raycastGround` and line of sight all skip it. Use it for checkpoints,
  /// boost pads, damage zones and interaction areas — anything that should
  /// notice a body inside without stopping it.
  ///
  /// ```dart
  /// SpriteStackSceneObject(
  ///   stack: pad,
  ///   collider: const SpriteStackCollider(
  ///     size: Size(64, 64),
  ///     trigger: true,
  ///   ),
  /// );
  ///
  /// // in the update loop, with the pad's body in the list:
  /// final contacts = scene.collisionsAt(car.position, radius: 12);
  /// if (contacts.any((body) => body.trigger)) boost();
  /// ```
  ///
  /// Triggers ignore `stepHeight`: they are meant to be driven/walked over.
  final bool trigger;

  /// Bitmask of the collision layers this body belongs to.
  ///
  /// Queries take a `mask` and only see bodies where `(mask & layer) != 0`;
  /// with no mask given a query sees every body, so a scene that never sets a
  /// layer behaves exactly as before. Use it to let a projectile fly over
  /// scenery but stop on enemies, to keep NPCs from pushing each other, or to
  /// let only the player trip a trigger:
  ///
  /// ```dart
  /// const wall = 1 << 0, enemy = 1 << 1, player = 1 << 2, shot = 1 << 3;
  ///
  /// SpriteStackSceneObject(
  ///   stack: robot,
  ///   collider: const SpriteStackCollider(layer: enemy),
  /// );
  ///
  /// // The shot ignores walls and enemies it is not aimed at:
  /// scene.raycast(eye, aim, mask: wall | enemy);
  /// ```
  ///
  /// A layer of `0` belongs to nothing: no query sees it.
  final int layer;

  /// Whether this collider can be resolved without a volume.
  bool get hasExplicitFootprint => size != null;
}

/// A resolved collision proxy in world space.
///
/// This is a box standing on the ground plane: a rectangle of half extents
/// [halfWidth] × [halfDepth] rotated by [yaw] around the vertical axis, from
/// `z = 0` up to [height]. The scene builds one per blocking prop per query
/// (the expensive part, the volume, is cached on the object).
///
/// Only the horizontal footprint is used for movement; [height] feeds the
/// step-height check. There are no slopes, ramps or per-pixel tests.
class SpriteStackCollisionBody {
  const SpriteStackCollisionBody({
    required this.center,
    required this.halfWidth,
    required this.halfDepth,
    this.yaw = 0,
    this.height = double.infinity,
    this.object,
    this.trigger = false,
    this.layer = kSpriteStackDefaultCollisionLayer,
  });

  /// Centre of the footprint on the ground plane, in world units.
  final Offset center;

  /// Half extent along the body's local `x` axis.
  final double halfWidth;

  /// Half extent along the body's local `y` axis.
  final double halfDepth;

  /// Rotation around the vertical axis, in radians.
  ///
  /// The body's local `x` axis points at `(cos(yaw), sin(yaw))` and its local
  /// `y` axis at `(-sin(yaw), cos(yaw))`.
  final double yaw;

  /// Height above `z = 0`, in world units.
  final double height;

  /// The prop this box belongs to, or `null` for a body built by hand.
  ///
  /// Bodies returned by [SpriteStackScene.collisionBodyOf],
  /// [SpriteStackScene.collisionBodies], [SpriteStackScene.collisionsAt] and
  /// [SpriteStackScene.move] carry it, so a hit tells you *which* prop it was:
  ///
  /// ```dart
  /// final result = scene.move(position, delta: step, radius: 12, ignore: player);
  /// for (final body in result.hits) {
  ///   final prop = body.object;
  ///   if (prop?.userData case final Door door) door.open();
  /// }
  /// ```
  final SpriteStackSceneObject? object;

  /// Whether this box is a trigger volume instead of a wall.
  ///
  /// Copied from [SpriteStackCollider.trigger]. Movement, rays and line of
  /// sight skip triggers; [SpriteStackScene.collisionsAt] returns them, which
  /// is how a checkpoint or a boost pad notices the body inside it.
  final bool trigger;

  /// Copied from [SpriteStackCollider.layer]: the bits this body belongs to.
  /// A query's `mask` keeps the bodies where `(mask & layer) != 0`.
  final int layer;

  /// Whether the box has no area and can never block anything.
  bool get isDegenerate => halfWidth <= 0 || halfDepth <= 0;

  /// World-space axis-aligned bounds of the footprint, for broad-phase checks
  /// and debug drawing.
  Rect get bounds {
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    final ex = (halfWidth * c).abs() + (halfDepth * s).abs();
    final ey = (halfWidth * s).abs() + (halfDepth * c).abs();
    return Rect.fromLTRB(
      center.dx - ex,
      center.dy - ey,
      center.dx + ex,
      center.dy + ey,
    );
  }

  /// [point] expressed in the body's local frame.
  Offset toLocal(Offset point) {
    final dx = point.dx - center.dx;
    final dy = point.dy - center.dy;
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    return Offset(dx * c + dy * s, -dx * s + dy * c);
  }

  /// Distance from [origin] to the first face a ground ray enters, or `null`
  /// when it misses.
  ///
  /// [direction] is a **unit** vector on the ground plane (`z = 0`). The ray is
  /// clipped to `0..maxDistance`, so a body beyond the reach of the ray is a
  /// miss. A ray whose origin is already inside the box returns `0`: for line
  /// of sight that reads as "blocked at the caster", which is what you want.
  ///
  /// Height is ignored here — this is the movement/melee query. Use
  /// [rayDistance3D] when the height of the ray matters, so a shot can clear a
  /// low wall or a sentry can see over a crate.
  double? rayDistance(
    Offset origin,
    Offset direction, {
    double maxDistance = double.infinity,
  }) {
    if (isDegenerate || maxDistance <= 0) return null;

    // Work in the body's local frame, where the box is axis-aligned and the
    // test is the standard slab intersection.
    final localOrigin = toLocal(origin);
    final localDirection = toLocalDirection(direction);
    if (localDirection.distance < 1e-12) return null;

    var span = (0.0, maxDistance);
    for (final axis in const [0, 1]) {
      final origin1d = axis == 0 ? localOrigin.dx : localOrigin.dy;
      final direction1d = axis == 0 ? localDirection.dx : localDirection.dy;
      final half = axis == 0 ? halfWidth : halfDepth;
      final clipped = _clipSlab(origin1d, direction1d, -half, half, span);
      if (clipped == null) return null;
      span = clipped;
    }
    return span.$1;
  }

  /// Distance from [origin] to the first face a 3D ray enters, or `null` when
  /// it misses.
  ///
  /// The box spans `z = 0 .. height`, so a ray can pass **over** a short prop
  /// and a body with an unlimited [height] blocks everything above it.
  /// [direction] is a unit vector in world space; [origin] is a world point, so
  /// pass the eye at its real height rather than its ground projection.
  ///
  /// Like [rayDistance], a ray that starts inside returns `0` and the result is
  /// clamped to `0..maxDistance`.
  double? rayDistance3D(
    SpriteStackPoint origin,
    SpriteStackPoint direction, {
    double maxDistance = double.infinity,
  }) {
    if (isDegenerate || maxDistance <= 0) return null;
    if (!origin.x.isFinite ||
        !origin.y.isFinite ||
        !origin.z.isFinite ||
        !direction.x.isFinite ||
        !direction.y.isFinite ||
        !direction.z.isFinite) {
      return null;
    }
    if (direction.length < 1e-12) return null;

    final localOrigin = toLocal(Offset(origin.x, origin.y));
    final localDirection = toLocalDirection(Offset(direction.x, direction.y));

    var span = (0.0, maxDistance);
    for (var axis = 0; axis < 3; axis++) {
      final origin1d = switch (axis) {
        0 => localOrigin.dx,
        1 => localOrigin.dy,
        _ => origin.z,
      };
      final direction1d = switch (axis) {
        0 => localDirection.dx,
        1 => localDirection.dy,
        _ => direction.z,
      };
      // The box stands on the ground: z runs from 0 up to the prop's height.
      final low = switch (axis) {
        0 => -halfWidth,
        1 => -halfDepth,
        _ => 0.0,
      };
      final high = switch (axis) {
        0 => halfWidth,
        1 => halfDepth,
        _ => height,
      };
      final clipped = _clipSlab(origin1d, direction1d, low, high, span);
      if (clipped == null) return null;
      span = clipped;
    }
    return span.$1;
  }

  /// One axis of the slab test: narrows the `(enter, exit)` span to the part
  /// inside `low..high`, or returns `null` when the ray misses the slab.
  static (double, double)? _clipSlab(
    double origin,
    double direction,
    double low,
    double high,
    (double, double) span,
  ) {
    if (direction.abs() < 1e-12) {
      // Parallel to this slab: either always inside it, or never.
      if (origin < low || origin > high) return null;
      return span;
    }
    var first = (low - origin) / direction;
    var second = (high - origin) / direction;
    if (first > second) {
      final swap = first;
      first = second;
      second = swap;
    }
    final enter = first > span.$1 ? first : span.$1;
    final exit = second < span.$2 ? second : span.$2;
    if (enter > exit) return null;
    return (enter, exit);
  }

  /// A world direction expressed in the body's local frame.
  Offset toLocalDirection(Offset world) {
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    return Offset(world.dx * c + world.dy * s, -world.dx * s + world.dy * c);
  }

  /// A local direction expressed in world space.
  Offset toWorldDirection(Offset local) {
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    return Offset(
      local.dx * c - local.dy * s,
      local.dx * s + local.dy * c,
    );
  }

  /// Whether a circle at [point] with [radius] touches this body.
  bool overlaps(Offset point, double radius) {
    if (isDegenerate) return false;
    final dx = point.dx - center.dx;
    final dy = point.dy - center.dy;
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    final localX = dx * c + dy * s;
    final localY = -dx * s + dy * c;

    final outsideX = localX.abs() - halfWidth;
    final outsideY = localY.abs() - halfDepth;
    if (outsideX <= 0 && outsideY <= 0) return true;

    final closestX = localX.clamp(-halfWidth, halfWidth);
    final closestY = localY.clamp(-halfDepth, halfDepth);
    final gapX = localX - closestX;
    final gapY = localY - closestY;
    return gapX * gapX + gapY * gapY < radius * radius;
  }

  /// Moves a circle at [point] with [radius] out of this body.
  ///
  /// Returns the closest position outside the box, or `null` when there is no
  /// overlap. A circle exactly touching the surface is not overlapping.
  ///
  /// This is the resolution step of `SpriteStackScene.move`: because the
  /// correction runs along the contact normal, the tangential part of a
  /// movement survives, which is what makes a character slide along a wall
  /// instead of stopping dead.
  Offset? resolve(Offset point, double radius) {
    if (isDegenerate) return null;
    final dx = point.dx - center.dx;
    final dy = point.dy - center.dy;
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    final localX = dx * c + dy * s;
    final localY = -dx * s + dy * c;

    final outsideX = localX.abs() - halfWidth;
    final outsideY = localY.abs() - halfDepth;

    final double normalX;
    final double normalY;
    final double depth;
    if (outsideX <= 0 && outsideY <= 0) {
      // Centre inside the box: leave through the nearest face.
      if (outsideX > outsideY) {
        normalX = localX >= 0 ? 1 : -1;
        normalY = 0;
        depth = radius - outsideX;
      } else {
        normalX = 0;
        normalY = localY >= 0 ? 1 : -1;
        depth = radius - outsideY;
      }
    } else {
      final closestX = localX.clamp(-halfWidth, halfWidth);
      final closestY = localY.clamp(-halfDepth, halfDepth);
      final gapX = localX - closestX;
      final gapY = localY - closestY;
      final distanceSquared = gapX * gapX + gapY * gapY;
      if (distanceSquared >= radius * radius) return null;
      final distance = math.sqrt(distanceSquared);
      if (distance < 1e-9) return null;
      normalX = gapX / distance;
      normalY = gapY / distance;
      depth = radius - distance;
    }

    final cw = math.cos(yaw);
    final sw = math.sin(yaw);
    if (depth <= 0) return null;
    return Offset(
      point.dx + (normalX * cw - normalY * sw) * depth,
      point.dy + (normalX * sw + normalY * cw) * depth,
    );
  }

  /// Pushes a capsule — the segment [from]..[to], rounded by [radius] — out of
  /// this body.
  ///
  /// [from] and [to] are world points on the capsule's centre line, normally
  /// `position - axis / 2` and `position + axis / 2`. Returns the world-space
  /// **translation** that separates it from the body, or `null` when it is
  /// already clear by at least [radius] (touching the surface is clear, like
  /// [resolve]).
  ///
  /// The nearest pair between the centre line and the box decides the push:
  /// along the face normal when the line passes a face, along the corner
  /// diagonal when a corner is nearest — so a capsule slides along a wall and
  /// rounds a corner exactly like a circle does, while its two ends reach
  /// `radius` past the segment on their own. When the centre line crosses the
  /// box (a deep overlap the substeps of `SpriteStackScene.move` normally
  /// prevent) it leaves through the face that needs the least travel, [radius]
  /// included.
  Offset? resolveCapsule(Offset from, Offset to, double radius) {
    if (isDegenerate) return null;
    final a = toLocal(from);
    final b = toLocal(to);
    final axis = b - a;
    final axisLengthSq = axis.dx * axis.dx + axis.dy * axis.dy;

    // Closest pair between the segment and the box. The distance from a point
    // walking along a line to a convex set is convex, so the minimum sits at an
    // end of the segment or straight under a corner of the box.
    var bestT = 0.0;
    var bestSq = double.infinity;
    void consider(double t) {
      final at = t.clamp(0.0, 1.0);
      final qx = a.dx + axis.dx * at;
      final qy = a.dy + axis.dy * at;
      final gx = qx - qx.clamp(-halfWidth, halfWidth);
      final gy = qy - qy.clamp(-halfDepth, halfDepth);
      final sq = gx * gx + gy * gy;
      if (sq < bestSq) {
        bestSq = sq;
        bestT = at;
      }
    }

    consider(0);
    consider(1);
    if (axisLengthSq > 1e-18) {
      for (final sx in const <double>[-1, 1]) {
        for (final sy in const <double>[-1, 1]) {
          consider(
            ((sx * halfWidth - a.dx) * axis.dx +
                    (sy * halfDepth - a.dy) * axis.dy) /
                axisLengthSq,
          );
        }
      }
    }

    // Touching the surface is clear, as in [resolve]; with a radius of `0` the
    // centre line itself is the shape, so a point on the surface is clear too
    // and only an overlap gets through to the branch below.
    if (bestSq > 1e-18 && bestSq >= radius * radius) return null;
    if (bestSq > 1e-18) {
      final q = a + axis * bestT;
      final gx = q.dx - q.dx.clamp(-halfWidth, halfWidth);
      final gy = q.dy - q.dy.clamp(-halfDepth, halfDepth);
      final distance = math.sqrt(bestSq);
      final scale = (radius - distance) / distance;
      return _toWorld(gx * scale, gy * scale);
    }

    // The centre line crosses the box (a deep overlap, which the substeps of
    // `SpriteStackScene.move` normally prevent). Separate it the shortest way
    // along a face of the Minkowski difference — the box's two axes and the
    // segment's own normal — with the capsule's radius on top. Pushing along
    // the segment's normal is what frees a capsule that lies right through a
    // box: a vertical capsule crossing a wall has to step sideways, not up.
    var bestTravel = double.infinity;
    var bestX = 0.0;
    var bestY = 0.0;
    void candidate(double dx, double dy) {
      final boxMax = halfWidth * dx.abs() + halfDepth * dy.abs();
      final aProj = a.dx * dx + a.dy * dy;
      final bProj = b.dx * dx + b.dy * dy;
      final low = math.min(aProj, bProj);
      final high = math.max(aProj, bProj);
      // Shift along +d until the segment's near end clears the far side.
      final forward = boxMax - low + radius;
      if (forward >= 0 && forward < bestTravel) {
        bestTravel = forward;
        bestX = dx;
        bestY = dy;
      }
      // ... and along -d until its far end clears the near side.
      final backward = boxMax + high + radius;
      if (backward >= 0 && backward < bestTravel) {
        bestTravel = backward;
        bestX = -dx;
        bestY = -dy;
      }
    }

    candidate(1, 0);
    candidate(0, 1);
    if (axisLengthSq > 1e-18) {
      final length = math.sqrt(axisLengthSq);
      candidate(-axis.dy / length, axis.dx / length);
    }
    if (!bestTravel.isFinite || bestTravel <= 0) return null;
    return _toWorld(bestX * bestTravel, bestY * bestTravel);
  }

  /// [x], [y] from the body's local frame back to world space.
  Offset _toWorld(double x, double y) {
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    return Offset(x * c - y * s, x * s + y * c);
  }

  @override
  String toString() => 'SpriteStackCollisionBody('
      'center: $center, half: ${halfWidth}x$halfDepth, '
      'yaw: ${yaw.toStringAsFixed(2)}, height: $height)';
}

/// Result of a `SpriteStackScene.move`.
class SpriteStackMoveResult {
  const SpriteStackMoveResult({
    required this.position,
    required this.applied,
    this.hits = const <SpriteStackCollisionBody>[],
    this.bounds,
    this.clampedToBounds = false,
  });

  /// Final position. `z` is carried over from the requested position.
  final SpriteStackPoint position;

  /// Movement actually applied on the ground plane.
  ///
  /// Differs from the requested delta when a body blocked (or diverted) the
  /// move; `applied.distance == delta.distance` means nothing touched.
  final Offset applied;

  /// Distinct bodies touched during the move, in first-contact order.
  final List<SpriteStackCollisionBody> hits;

  /// The final position against the world bounds passed to
  /// `SpriteStackScene.move`, or `null` when the move had no bounds.
  ///
  /// Read [SpriteStackWorldBoundsResult.penetration] to react while the body is
  /// still in the soft band; [SpriteStackWorldBoundsResult.clamped] means the
  /// move was already cut at the hard edge.
  final SpriteStackWorldBoundsResult? bounds;

  /// Whether the move ended outside the world bounds, soft band included.
  bool get leftBounds => bounds?.outside ?? false;

  /// Whether the world bounds cut the move short at the hard edge.
  ///
  /// This is about the move, not the final position: a move that ran into the
  /// edge ends *on* it, where [SpriteStackWorldBoundsResult.clamped] is
  /// `false` — the clamp already did its job. Read this one to kill momentum.
  final bool clampedToBounds;

  /// The props behind [hits], without repeats, in first-contact order.
  ///
  /// Bodies built by hand — which have no [SpriteStackCollisionBody.object] —
  /// are skipped.
  List<SpriteStackSceneObject> get hitObjects {
    final seen = Set<SpriteStackSceneObject>.identity();
    final result = <SpriteStackSceneObject>[];
    for (final body in hits) {
      final object = body.object;
      if (object != null && seen.add(object)) result.add(object);
    }
    return result;
  }

  /// The first prop this move touched, or `null` when it was free.
  SpriteStackSceneObject? get firstHit {
    final objects = hitObjects;
    return objects.isEmpty ? null : objects.first;
  }

  /// Whether anything blocked the movement.
  bool get collided => hits.isNotEmpty;

  @override
  String toString() => 'SpriteStackMoveResult(position: $position, '
      'applied: $applied, hits: ${hits.length}'
      '${bounds == null ? '' : ', bounds: $bounds'})';
}
