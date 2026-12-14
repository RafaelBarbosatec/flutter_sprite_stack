import 'package:bonfire/bonfire.dart';

/// Anything that can bump into another car.
///
/// The resolver only needs a position, a velocity, a radius and the two ways to
/// react to a hit, so it can be unit-tested with plain objects.
abstract class BumpableBody {
  /// Centre of the body in world coordinates.
  Vector2 get center;

  /// Velocity in world units per second.
  Vector2 get velocity;

  /// Collision radius.
  double get radius;

  /// Applies a velocity change (impulse with mass 1) to the body.
  void bump(Vector2 impulse);

  /// Moves the body by [offset], clamped to wherever it is allowed to be.
  void separateBy(Vector2 offset);
}

/// Keeps cars from overlapping and makes contact feel like contact.
///
/// Bonfire's hitboxes block movement: when two circles touch, both cars stop
/// dead and lose 40% of their speed every frame. That reads as a wall, not a
/// racing incident. This component replaces it with the arcade version of a
/// collision:
///
/// 1. **Separate** — each car moves half of the overlap away from the other,
///    so they never stay glued together.
/// 2. **Exchange momentum** — with equal masses, the impulse along the contact
///    normal is `-(1 + e) · relativeSpeed / 2`. Being rear-ended pushes the car
///    in front forward and slows the one behind; a side-by-side rub exchanges
///    almost nothing because the relative speed along the normal is ~0.
/// 3. **Scrub** — a small speed loss on both, so trading paint is not free.
///
/// Cars only have a scalar speed along their heading, so the impulse is
/// projected onto that heading when applied; the lateral part becomes the
/// positional separation instead.
class CarCollisions extends GameComponent {
  CarCollisions({
    required this.bodies,
    this.restitution = 0.35,
    this.scrub = 0.02,
  });

  final List<BumpableBody> bodies;

  /// `0` is a dead stop on contact, `1` a perfectly elastic bounce.
  final double restitution;

  /// Fraction of speed lost per contact frame.
  final double scrub;

  @override
  void update(double dt) => resolve();

  /// Resolves every pair once. Public so tests can drive it directly.
  void resolve() {
    for (var i = 0; i < bodies.length; i++) {
      for (var j = i + 1; j < bodies.length; j++) {
        _resolvePair(bodies[i], bodies[j]);
      }
    }
  }

  void _resolvePair(BumpableBody a, BumpableBody b) {
    final delta = b.center - a.center;
    final distance = delta.length;
    final minimum = a.radius + b.radius;
    if (distance >= minimum) return;

    final normal = distance < 1e-6 ? Vector2(1, 0) : delta / distance;
    final overlap = minimum - distance;

    a.separateBy(-normal * (overlap / 2));
    b.separateBy(normal * (overlap / 2));

    final relative = (b.velocity - a.velocity).dot(normal);
    if (relative >= 0) return; // Already moving apart.

    final impulse = -(1 + restitution) * relative / 2;
    a.bump(-normal * impulse);
    b.bump(normal * impulse);

    a.bump(-a.velocity * scrub);
    b.bump(-b.velocity * scrub);
  }
}
