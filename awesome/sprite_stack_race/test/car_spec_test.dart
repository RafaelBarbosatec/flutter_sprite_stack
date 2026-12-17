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

  test('the standstill snap never fights the throttle', () {
    const dt = 1 / 60;
    final spec = CarSpec.f1;

    // One frame of full throttle from rest does not clear the 1 px/s dead
    // zone, which is exactly why the snap has to check the pedal: gated on
    // speed alone it zeroed every step and no car could leave the grid.
    final oneFrame = spec.accelAt(0) * dt;
    expect(oneFrame, lessThan(1));
    expect(spec.shouldStop(oneFrame, 1), isFalse);
    expect(spec.shouldStop(oneFrame, -1), isFalse);
    expect(spec.shouldStop(oneFrame, 0), isTrue);
    expect(spec.shouldStop(5, 0), isFalse);
  });

  test('byId falls back to the F1 for an unknown id', () {
    expect(CarSpec.byId('nope').id, 'f1');
    expect(CarSpec.byId('white').id, 'white');
    expect(CarSpec.byId('blue').id, 'blue');
  });
}
