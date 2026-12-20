import 'dart:ui';

import 'package:flutter_sprite_stack_gpu_example/drive_car.dart';
import 'package:flutter_test/flutter_test.dart';

/// Steps the car for [seconds] at a fixed 60 Hz, holding [throttle] / [steer].
void drive(
  DriveCar car, {
  required double throttle,
  required double steer,
  required double seconds,
}) {
  const dt = 1 / 60;
  final steps = (seconds / dt).round();
  for (var i = 0; i < steps; i++) {
    car.step(dt, throttle: throttle, steer: steer);
  }
}

double gapTo(Offset probe, Rect rect) {
  final nearest = Offset(
    probe.dx.clamp(rect.left, rect.right).toDouble(),
    probe.dy.clamp(rect.top, rect.bottom).toDouble(),
  );
  return (probe - nearest).distance;
}

void main() {
  test('releasing the throttle brings the car to a stop', () {
    final car = DriveCar();
    drive(car, throttle: 1, steer: 0, seconds: 3);
    expect(car.speed, DriveCar.maxSpeed);

    // Coasting slows by `coast` per second: 240 / 300 = 0.8 s to a standstill.
    drive(car, throttle: 0, steer: 0, seconds: 0.5);
    expect(car.speed, closeTo(DriveCar.maxSpeed - DriveCar.coast * 0.5, 2));
    drive(car, throttle: 0, steer: 0, seconds: 0.5);
    expect(car.speed, 0);

    final stopped = car.position;
    drive(car, throttle: 0, steer: 0, seconds: 1);
    expect(car.position, stopped, reason: 'a stopped car must not creep');
  });

  test('holding down from rest reverses, capped at reverseMax', () {
    final car = DriveCar();
    drive(car, throttle: -1, steer: 0, seconds: 1);
    expect(car.speed, -DriveCar.reverseMax);
    // Yaw 0 faces +Y, so reverse heads -Y.
    expect(car.position.dy, lessThan(-10));
  });

  test('holding down from top speed brakes first, then reverses', () {
    final car = DriveCar();
    drive(car, throttle: 1, steer: 0, seconds: 3);
    expect(car.speed, DriveCar.maxSpeed);

    drive(car, throttle: -1, steer: 0, seconds: 0.4);
    expect(
      car.speed,
      closeTo(DriveCar.maxSpeed - DriveCar.brake * 0.4, 2),
      reason: 'braking still forward after 0.4 s',
    );
    expect(car.speed, greaterThan(0));

    drive(car, throttle: -1, steer: 0, seconds: 1);
    expect(car.speed, -DriveCar.reverseMax);
  });

  test('throttle brakes back out of reverse', () {
    final car = DriveCar();
    drive(car, throttle: -1, steer: 0, seconds: 0.5);
    expect(car.speed, -DriveCar.reverseMax);
    drive(car, throttle: 1, steer: 0, seconds: 0.1);
    expect(car.speed, closeTo(-DriveCar.reverseMax + DriveCar.accel * 0.1, 2));
  });

  test('a released car also coasts to a stop out of reverse', () {
    final car = DriveCar();
    drive(car, throttle: -1, steer: 0, seconds: 1);
    expect(car.speed, -DriveCar.reverseMax);
    drive(car, throttle: 0, steer: 0, seconds: 0.5);
    expect(car.speed, 0);
  });

  test('steering needs speed and mirrors in reverse', () {
    final car = DriveCar();
    car.step(1 / 60, throttle: 0, steer: 1);
    expect(car.yaw, 0, reason: 'a stopped car does not turn in place');

    drive(car, throttle: 1, steer: 0, seconds: 1);
    final forwardYaw = car.yaw;
    drive(car, throttle: 1, steer: 1, seconds: 0.2);
    expect(car.yaw, lessThan(forwardYaw), reason: 'right turns yaw down');

    final reversing = DriveCar();
    drive(reversing, throttle: -1, steer: 0, seconds: 1);
    final reverseYaw = reversing.yaw;
    drive(reversing, throttle: -1, steer: 1, seconds: 0.2);
    expect(
      reversing.yaw,
      greaterThan(reverseYaw),
      reason: 'the same steer turns the other way in reverse',
    );
  });

  test('the body is pushed out of a solid and sheds speed', () {
    final wall = Rect.fromCenter(
      center: const Offset(0, 80),
      width: 40,
      height: 40,
    );
    final car = DriveCar(solids: <Rect>[wall]);
    drive(car, throttle: 1, steer: 0, seconds: 2);

    final probe = car.position + car.forward * DriveCar.probes.last;
    expect(
      gapTo(probe, wall),
      greaterThanOrEqualTo(DriveCar.bodyRadius - 0.01),
      reason: 'the nose must stay outside the solid',
    );
    expect(car.position.dy, lessThan(60));
    expect(car.speed.abs(), lessThan(DriveCar.maxSpeed));
  });

  test('open road leaves the car alone', () {
    final car = DriveCar(solids: <Rect>[
      Rect.fromCenter(center: const Offset(300, 300), width: 40, height: 40),
    ]);
    drive(car, throttle: 1, steer: 0, seconds: 1);
    expect(car.speed, DriveCar.maxSpeed);
    expect(car.position.dy, greaterThan(50));
  });
}
