import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprite_stack_race/race/car/car_collision.dart';

/// A car-shaped body with none of the Bonfire/Flame machinery.
class _Body implements BumpableBody {
  _Body({required this.position, this.speed = 0});

  Vector2 position;
  double speed;

  /// Every test drives along +x; a turning body is not what is under test.
  final double heading = 0;

  @override
  final double radius = 18;

  @override
  Vector2 get center => position;

  @override
  Vector2 get velocity => Vector2(math.cos(heading), math.sin(heading)) * speed;

  @override
  void bump(Vector2 impulse) {
    speed += impulse.dot(Vector2(math.cos(heading), math.sin(heading)));
  }

  @override
  void separateBy(Vector2 offset) => position += offset;
}

void main() {
  test('overlapping cars are pushed apart', () {
    final a = _Body(position: Vector2.zero());
    final b = _Body(position: Vector2(30, 0));

    CarCollisions(bodies: [a, b]).resolve();

    expect((b.center - a.center).length, closeTo(a.radius + b.radius, 1e-6));
  });

  test('cars that never touched are left alone', () {
    final a = _Body(position: Vector2.zero(), speed: 120);
    final b = _Body(position: Vector2(40, 0), speed: 120);

    CarCollisions(bodies: [a, b]).resolve();

    expect(a.position, Vector2.zero());
    expect(a.speed, 120);
    expect(b.speed, 120);
  });

  test('a rear-end bump slows the car behind and pushes the one in front', () {
    final rear = _Body(position: Vector2.zero(), speed: 200);
    final front = _Body(position: Vector2(30, 0));

    CarCollisions(bodies: [rear, front]).resolve();

    expect(front.speed, greaterThan(0));
    expect(rear.speed, lessThan(200));
    expect(rear.speed, greaterThan(0));
  });

  test('side by side at the same speed exchanges no momentum', () {
    final a = _Body(position: Vector2.zero(), speed: 200);
    final b = _Body(position: Vector2(0, 30), speed: 200);

    CarCollisions(bodies: [a, b]).resolve();

    // The relative speed along the contact normal is zero: they are only
    // separated, not slowed.
    expect(a.speed, 200);
    expect(b.speed, 200);
    expect((b.center - a.center).length, closeTo(36, 1e-6));
  });

  test('cars already moving apart are not bumped again', () {
    final a = _Body(position: Vector2.zero());
    final b = _Body(position: Vector2(30, 0), speed: 150);

    CarCollisions(bodies: [a, b]).resolve();

    expect(a.speed, 0);
    expect(b.speed, 150);
  });

  test('three cars resolve without ending on top of each other', () {
    final a = _Body(position: Vector2.zero());
    final b = _Body(position: Vector2(20, 0));
    final c = _Body(position: Vector2(10, 14));

    CarCollisions(bodies: [a, b, c]).resolve();

    final pairs = [
      (a, b),
      (a, c),
      (b, c),
    ];
    for (final (first, second) in pairs) {
      expect(
        (second.center - first.center).length,
        greaterThan(30),
        reason: 'cars should not overlap after one pass',
      );
    }
  });
}
