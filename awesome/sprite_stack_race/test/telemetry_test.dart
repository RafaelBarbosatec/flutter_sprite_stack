import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/hud/telemetry.dart';

void main() {
  DriveTelemetry make() => DriveTelemetry(maxSpeed: 480, sampleRate: 20);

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

  test('accelerating reads positive and braking reads negative', () {
    final telemetry = make();

    for (var i = 0; i < 20; i++) {
      telemetry.update(1 / 60, i * 2.0);
    }
    expect(telemetry.acceleration, greaterThan(50));

    for (var i = 0; i < 20; i++) {
      telemetry.update(1 / 60, 40 - i * 4.0);
    }
    expect(telemetry.acceleration, lessThan(-50));
  });

  test('the graph keeps a fixed window of samples', () {
    final telemetry =
        DriveTelemetry(maxSpeed: 480, sampleRate: 20, windowSeconds: 2);

    for (var i = 0; i < 60 * 10; i++) {
      telemetry.update(1 / 60, 120);
      expect(telemetry.samples.length, lessThanOrEqualTo(40));
    }

    expect(telemetry.samples.length, 40);
    expect(telemetry.shiftMarks.length, telemetry.samples.length);
  });

  test('every gear change leaves a mark on the graph', () {
    final telemetry = make();

    ramp(telemetry, 0, 200, 2);
    // Flush the sample that was pending when the ramp stopped.
    for (var i = 0; i < 4; i++) {
      telemetry.update(1 / 20, 200);
    }

    final marks = telemetry.shiftMarks.where((marked) => marked).length;
    expect(marks, greaterThan(0));
    expect(marks, lessThanOrEqualTo(telemetry.shiftCount));
  });

  test('the zero line sits high on the graph', () {
    final telemetry = make();
    final zero =
        telemetry.brakeScale / (telemetry.brakeScale + telemetry.accelScale);

    expect(telemetry.fraction(0), closeTo(zero, 1e-9));
    expect(telemetry.fraction(telemetry.accelScale), closeTo(1, 1e-9));
    expect(telemetry.fraction(-telemetry.brakeScale), closeTo(0, 1e-9));
    // Out-of-range values clamp instead of drawing outside the panel.
    expect(telemetry.fraction(99999), closeTo(1, 1e-9));
    expect(telemetry.fraction(-99999), closeTo(0, 1e-9));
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
