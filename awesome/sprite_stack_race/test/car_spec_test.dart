import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/garage/car_spec.dart';

void main() {
  test('the garage offers three distinct cars', () {
    expect(
      CarSpec.roster.map((car) => car.id).toList(),
      ['f1', 'white', 'blue'],
    );
    expect(CarSpec.roster.map((car) => car.id).toSet().length, 3);
  });

  test('the new cars keep the slice count their strips were exported with', () {
    expect(CarSpec.white.slices, 18);
    expect(CarSpec.white.asset, 'sprites/car/white_car.png');
    expect(CarSpec.blue.slices, 15);
    expect(CarSpec.blue.asset, 'sprites/car/blue_car.png');
  });

  test('the stats differ, so the garage is a real choice', () {
    expect(CarSpec.white.acceleration, greaterThan(CarSpec.blue.acceleration));
    expect(CarSpec.blue.cornering, greaterThan(CarSpec.white.cornering));
  });

  test('the scales put every car at the same on-track width', () {
    // Rendered footprint width = cell width x scale. The strips are 38 px
    // (F1, 15 slices), 27 px (White, 18) and 24 px (Blue, 15) per cell.
    expect(38 * CarSpec.f1.scale, closeTo(30.4, 0.5));
    expect(27 * CarSpec.white.scale, closeTo(30, 0.5));
    expect(24 * CarSpec.blue.scale, closeTo(30, 0.5));
  });

  test('every car has its front wheels cut out, one socket per side', () {
    for (final car in CarSpec.roster) {
      final wheels = car.wheels;
      expect(wheels, isNotNull, reason: '${car.id} has no wheel split');
      // The two tyres sit at the front, the same distance either side of the
      // centre line: the socket offsets are the mirrored pair the cutter used.
      expect(wheels!.leftOffset.dx, closeTo(-wheels.rightOffset.dx, 1e-9));
      expect(wheels.leftOffset.dy, wheels.rightOffset.dy);
      expect(wheels.leftOffset.dy, greaterThan(0),
          reason: 'the nose points down the strip, so the front is +dy');
      expect(wheels.slices, greaterThan(0));
      expect(wheels.chassis, isNot(car.asset));
      // The carving keeps the livery, so the split copies on a repaint.
      expect(car.withLivery(null).wheels, same(wheels));
    }
  });

  test('the standstill snap never fights the throttle', () {
    final spec = CarSpec.f1;

    // On a 144 Hz display a frame of full throttle from rest is only ~0.5
    // px/s, inside the 1 px/s dead zone: gated on speed alone, the snap zeroed
    // every step and no car could leave the grid.
    const dt = 1 / 144;
    final oneFrame = spec.accelAt(0) * dt;
    expect(oneFrame, lessThan(1));
    expect(spec.shouldStop(oneFrame, 1), isFalse);
    expect(spec.shouldStop(oneFrame, -1), isFalse);
    expect(spec.shouldStop(oneFrame, 0), isTrue);
    expect(spec.shouldStop(5, 0), isFalse);
  });

  test('the tyres, not the wheel, cap a fast corner', () {
    final spec = CarSpec.f1;
    // Lateral acceleration is v * yaw and can never exceed the grip.
    for (final speed in [80.0, 140.0, 240.0, 360.0, 480.0]) {
      expect(
        speed * spec.yawRateAt(speed),
        lessThanOrEqualTo(spec.gripRate + 1e-9),
      );
    }
    // At top speed full lock pulls the grip limit (~6.1 g), not the ~15 g the
    // steering-only model allowed.
    expect(480 * spec.yawRateAt(480), closeTo(spec.gripRate, 1e-6));

    // More cornering still means more grip.
    expect(CarSpec.blue.gripRate, greaterThan(CarSpec.white.gripRate));
    expect(CarSpec.f1.gripRate, greaterThan(CarSpec.blue.gripRate));
  });

  test('byId falls back to the F1 for an unknown id', () {
    expect(CarSpec.byId('nope').id, 'f1');
    expect(CarSpec.byId('white').id, 'white');
    expect(CarSpec.byId('blue').id, 'blue');
  });
}
