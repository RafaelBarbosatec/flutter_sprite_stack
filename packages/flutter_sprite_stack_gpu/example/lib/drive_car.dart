import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// The arcade car of the Drive mode: throttle / brake / reverse, steering that
/// needs speed and a bump against the houses and trees.
///
/// It lives apart from the page — and imports nothing but `dart:ui` and the
/// core — so `test/drive_car_test.dart` can exercise the handling headlessly.
class DriveCar {
  DriveCar({List<Rect>? solids}) : solids = solids ?? <Rect>[];

  /// Top speed forward, world units per second.
  static const double maxSpeed = 240;

  /// Top speed in reverse.
  static const double reverseMax = 80;

  /// Acceleration while the throttle is held.
  static const double accel = 260;

  /// Deceleration while the brake / reverse input is held.
  static const double brake = 420;

  /// Coasting deceleration with the throttle released — the engine braking
  /// that brings the car to a stop by itself.
  static const double coast = 300;

  /// Steering rate at full grip, radians per second.
  static const double steerRate = 2.2;

  /// Radius of the body probe against the solid rectangles.
  static const double bodyRadius = 13;

  /// How far ahead and behind the centre the body probes sit, along the
  /// heading.
  static const List<double> probes = <double>[-22, 0, 22];

  /// Ground position, in world units.
  Offset position = Offset.zero;

  /// Facing, radians, in the asset convention (`+Y` is forward at yaw 0).
  double yaw = 0;

  /// Signed speed along the heading: positive forward, negative in reverse.
  double speed = 0;

  /// Obstacles (houses, trees) the body is pushed out of.
  final List<Rect> solids;

  /// The heading unit vector of [yaw].
  Offset get forward {
    final f = SpriteStackFollowCamera.forwardOf(yaw);
    return Offset(f.x, f.y);
  }

  /// Back to the spawn point at the intersection, stopped, facing `+Y`.
  void reset() {
    position = Offset.zero;
    yaw = 0;
    speed = 0;
  }

  /// Advances the car by [dt] seconds.
  ///
  /// [throttle] `+1` accelerates, `-1` brakes and then reverses, `0` lets it
  /// coast to a stop; [steer] is `-1` left, `+1` right. Steering scales with
  /// speed, so a stationary car does not turn in place, and mirrors in
  /// reverse.
  void step(
    double dt, {
    required double throttle,
    required double steer,
  }) {
    if (throttle > 0) {
      speed += accel * dt;
    } else if (throttle < 0) {
      speed -= brake * dt;
    } else {
      final decel = coast * dt;
      speed = speed.abs() <= decel ? 0 : speed - speed.sign * decel;
    }
    speed = speed.clamp(-reverseMax, maxSpeed).toDouble();
    final grip = (speed.abs() / maxSpeed).clamp(0.0, 1.0);
    if (steer != 0 && grip > 0) {
      yaw -= steer * dt * steerRate * grip * (speed < 0 ? -1 : 1);
    }
    position += forward * (speed * dt);
    resolveCollisions();
  }

  /// Pushes the body out of any solid it overlaps and sheds speed on impact.
  void resolveCollisions() {
    final direction = forward;
    for (final rect in solids) {
      for (final along in probes) {
        final probe = position + direction * along;
        final nearest = Offset(
          probe.dx.clamp(rect.left, rect.right).toDouble(),
          probe.dy.clamp(rect.top, rect.bottom).toDouble(),
        );
        final delta = probe - nearest;
        final distance = delta.distance;
        if (distance >= bodyRadius) continue;
        if (distance < 1e-4) {
          // The probe is inside: leave through the closest edge.
          final left = probe.dx - rect.left;
          final right = rect.right - probe.dx;
          final top = probe.dy - rect.top;
          final bottom = rect.bottom - probe.dy;
          final smallest = math.min(
            math.min(left, right),
            math.min(top, bottom),
          );
          if (smallest == left) {
            position += Offset(-(smallest + bodyRadius), 0);
          } else if (smallest == right) {
            position += Offset(smallest + bodyRadius, 0);
          } else if (smallest == top) {
            position += Offset(0, -(smallest + bodyRadius));
          } else {
            position += Offset(0, smallest + bodyRadius);
          }
        } else {
          position += delta / distance * (bodyRadius - distance);
        }
        speed *= 0.4;
        break;
      }
    }
  }
}
