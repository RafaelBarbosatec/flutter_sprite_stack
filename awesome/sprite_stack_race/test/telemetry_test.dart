import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/garage/car_spec.dart';
import 'package:sprite_stack_race/race/hud/telemetry.dart';

void main() {
  DriveTelemetry make() => DriveTelemetry(maxSpeed: 480);

  /// Feeds a speed ramp at 60 Hz. A positive [step] accelerates.
  void ramp(DriveTelemetry telemetry, double from, double to, double step) {
    for (var v = from; step > 0 ? v <= to : v >= to; v += step) {
      telemetry.update(1 / 60, v);
    }
  }

  test('upshifts through every gear on the way to top speed', () {
    final telemetry = make();

    ramp(telemetry, 0, 480, 4);

    expect(telemetry.gear, telemetry.gearCount);
    expect(telemetry.shiftCount, telemetry.gearCount - 1);
    expect(telemetry.reverse, isFalse);
  });

  test('downshifts back to first as the car brakes', () {
    final telemetry = make();
    ramp(telemetry, 0, 480, 4);
    expect(telemetry.gear, telemetry.gearCount);

    ramp(telemetry, 480, 0, -4);

    expect(telemetry.gear, 1);
  });

  test('first gear is good for ~100 km/h, not a fifth of the top speed', () {
    final telemetry = make();

    // 480 px/s is 432 km/h: first gear must top out near 100 km/h.
    expect(telemetry.topOf(1) / 4 * 3.6, inInclusiveRange(90, 110));
    expect(telemetry.topOf(telemetry.gearCount), closeTo(480, 1e-6));

    // Every gear is the same fraction above the one below — a real box.
    for (var g = 2; g <= telemetry.gearCount; g++) {
      expect(
        telemetry.topOf(g) / telemetry.topOf(g - 1),
        closeTo(1.2336, 1e-3),
      );
    }
  });

  test('a gear boundary does not flicker', () {
    final telemetry = make();
    final top = telemetry.topOf(1);

    telemetry.update(1 / 60, top * 1.03);
    expect(telemetry.gear, 2);
    final shifts = telemetry.shiftCount;

    // Between the up and down thresholds: the display must not bounce.
    telemetry.update(1 / 60, top * 1.01);
    telemetry.update(1 / 60, top * 0.98);
    expect(telemetry.gear, 2);
    expect(telemetry.shiftCount, shifts);

    // Well below the bottom of second: now it may drop.
    telemetry.update(1 / 60, telemetry.topOf(2) * 0.3);
    expect(telemetry.gear, 1);
  });

  test('idles at a standstill', () {
    final telemetry = make();

    telemetry.update(1 / 60, 0);

    expect(telemetry.rpm, closeTo(telemetry.idleRpm, 1e-9));
  });

  test('the needle climbs to the redline and drops on the shift', () {
    final telemetry = make();
    final top = telemetry.topOf(1);

    telemetry.update(1 / 60, top * 0.5);
    final half = telemetry.rpm;
    // Just under the upshift point: still in first, the needle nearly there.
    telemetry.update(1 / 60, top * 0.9);
    final nearlyThere = telemetry.rpm;

    expect(nearlyThere, greaterThan(half));
    expect(nearlyThere, greaterThan(0.85));
    expect(telemetry.gear, 1);

    // Past the upshift point: new gear, and the revs fall by one ratio step
    // (to ~81% of the redline), not all the way back to tickover.
    telemetry.update(1 / 60, top * 1.05);
    expect(telemetry.gear, 2);
    expect(telemetry.rpm, inInclusiveRange(0.75, 0.9));
  });

  test('top gear at top speed sits on the redline', () {
    final telemetry = make();

    telemetry.update(1 / 60, telemetry.maxSpeed);

    expect(telemetry.gear, telemetry.gearCount);
    expect(telemetry.rpm, closeTo(1, 1e-9));
  });

  test('reverse is reported separately from the forward gears', () {
    final telemetry = make();

    telemetry.update(1 / 60, -40);
    expect(telemetry.reverse, isTrue);
    expect(telemetry.gear, 1);

    telemetry.update(1 / 60, 0);
    expect(telemetry.reverse, isFalse);
  });

  test('with the car acceleration curve, no gear lasts a couple of frames', () {
    final spec = CarSpec.f1;
    final telemetry = DriveTelemetry(maxSpeed: spec.maxSpeed);

    const dt = 1 / 120;
    var speed = 0.0;
    var time = 0.0;
    var sinceShift = 0.0;
    var lastShift = telemetry.shiftCount;
    var to100 = 0.0;
    final gaps = <double>[];

    // Full throttle from the grid up to the redline in top gear.
    while (speed < spec.maxSpeed * 0.99 && time < 60) {
      speed += spec.accelAt(speed) * dt;
      time += dt;
      sinceShift += dt;
      telemetry.update(dt, speed);
      if (telemetry.shiftCount != lastShift) {
        lastShift = telemetry.shiftCount;
        gaps.add(sinceShift);
        sinceShift = 0;
      }
      // 1 px/s is 0.9 km/h at 4 px per metre.
      if (to100 == 0 && speed * 0.9 >= 100) to100 = time;
    }

    // 0-100 km/h in the low 2 s, like the real car (it used to be ~0.4 s).
    expect(to100, inInclusiveRange(2.2, 3.2));
    expect(gaps.length, telemetry.gearCount - 1);

    // Every gear after the launch lasts at least half a second; the old box
    // changed gear every ~0.2-0.3 s.
    for (final gap in gaps.skip(1)) {
      expect(gap, greaterThan(0.55));
    }

    // Reaching the redline in top gear takes long enough to feel like a car
    // building speed, not a catapult.
    expect(time, greaterThan(12));
  });
}
