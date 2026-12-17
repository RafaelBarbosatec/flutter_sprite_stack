import 'package:flutter_test/flutter_test.dart';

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

    expect(telemetry.gear, 6);
    expect(telemetry.shiftCount, 5);
    expect(telemetry.reverse, isFalse);
  });

  test('downshifts back to first as the car brakes', () {
    final telemetry = make();
    ramp(telemetry, 0, 480, 4);
    expect(telemetry.gear, 6);

    ramp(telemetry, 480, 0, -4);

    expect(telemetry.gear, 1);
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

    // Clearly below the lower gear's top: now it may drop.
    telemetry.update(1 / 60, top * 0.93);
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
    telemetry.update(1 / 60, top * 0.98);
    final nearlyThere = telemetry.rpm;

    expect(nearlyThere, greaterThan(half));
    expect(nearlyThere, greaterThan(0.85));

    // Past the upshift point: new gear, and the revs fall back.
    telemetry.update(1 / 60, top * 1.05);
    expect(telemetry.gear, 2);
    expect(telemetry.rpm, lessThan(0.5));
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
}
