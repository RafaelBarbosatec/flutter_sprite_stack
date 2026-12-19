import 'dart:math' as math;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/garage/car_spec.dart';
import 'package:sprite_stack_race/garage/livery.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the garage offers six distinct cars, the F1 first', () {
    expect(
      CarSpec.roster.map((car) => car.id).toList(),
      [
        'f1',
        'ferrari_458',
        'audi_r8_gt',
        'corvette_z06',
        'mustang_boss_302',
        'bmw_1m',
      ],
    );
    expect(CarSpec.roster.map((car) => car.id).toSet().length, 6);
    expect(CarSpec.roster.first.id, 'f1');
  });

  test('every road car is a 19-slice strip; the F1 keeps its 15', () {
    expect(CarSpec.f1.slices, 15);
    expect(CarSpec.f1.asset, 'sprites/car/slices.png');
    for (final car in CarSpec.roster.skip(1)) {
      expect(car.slices, 19, reason: '${car.id} is not 19 slices');
      expect(car.asset, 'sprites/car/${car.id}_slices.png');
    }
  });

  test('the ratings make every car a real choice', () {
    final road = CarSpec.roster.skip(1);

    // The F1 is still the reference: a 10 everywhere, and no road car matches
    // it in anything.
    for (final car in road) {
      expect(car.acceleration, lessThan(CarSpec.f1.acceleration));
      expect(car.cornering, lessThan(CarSpec.f1.cornering));
      expect(car.topSpeed, lessThan(CarSpec.f1.topSpeed));
    }

    // No road car beats the Ferrari in any of the three stats: it is the
    // benchmark the others trade against.
    for (final car in road) {
      expect(car.acceleration, lessThanOrEqualTo(CarSpec.ferrari.acceleration));
      expect(car.cornering, lessThanOrEqualTo(CarSpec.ferrari.cornering));
      expect(car.topSpeed, lessThanOrEqualTo(CarSpec.ferrari.topSpeed));
    }

    // The trade-offs are where the choice is: the BMW has the least power and
    // the lowest top speed, the Mustang the least grip.
    expect(
      CarSpec.bmw.acceleration,
      road.map((car) => car.acceleration).reduce(math.min),
    );
    expect(
      CarSpec.bmw.topSpeed,
      road.map((car) => car.topSpeed).reduce(math.min),
    );
    expect(
      CarSpec.mustang.cornering,
      road.map((car) => car.cornering).reduce(math.min),
    );

    // No two cars carry the same spec triple.
    final triples = CarSpec.roster
        .map((car) => '${car.acceleration}/${car.cornering}/${car.topSpeed}')
        .toSet();
    expect(triples.length, CarSpec.roster.length);
  });

  test('the scales put every car at the same on-track width', () {
    // Rendered footprint width = cell width x scale. The F1's strip is 38 px
    // per cell (15 slices of a 570 px strip); the road cars' are 30 px (19).
    expect(38 * CarSpec.f1.scale, closeTo(30.4, 0.5));
    for (final car in CarSpec.roster.skip(1)) {
      expect(30 * car.scale, closeTo(30.4, 0.5), reason: '${car.id} width');
    }
  });

  test('every car wears the paint its strip is drawn in', () async {
    // `liveryHue` is the centre of the hue window `applyLivery` swaps, so it
    // has to agree with the art: the dominant saturated hue of the strip.
    for (final car in CarSpec.roster) {
      final hue = await _dominantHue(car);
      final delta = _hueDelta(hue, car.liveryHue).abs();
      expect(
        delta,
        lessThanOrEqualTo(15),
        reason: '${car.id} art is hue ${hue.toStringAsFixed(0)} but the spec '
            'says ${car.liveryHue}',
      );
      // And the garage does not offer a chip in the colour it already wears.
      expect(
        liveryOptionsFor(car.liveryHue).map((livery) => livery.hue),
        isNot(contains(car.liveryHue)),
      );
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
    expect(CarSpec.ferrari.gripRate, greaterThan(CarSpec.corvette.gripRate));
    expect(CarSpec.bmw.gripRate, greaterThan(CarSpec.mustang.gripRate));
    expect(CarSpec.f1.gripRate, greaterThan(CarSpec.ferrari.gripRate));
  });

  test('byId falls back to the F1 for an unknown id', () {
    expect(CarSpec.byId('nope').id, 'f1');
    expect(CarSpec.byId('ferrari_458').id, 'ferrari_458');
    expect(CarSpec.byId('bmw_1m').id, 'bmw_1m');
  });
}

/// Dominant paint hue of a strip, in degrees: the busiest 10-degree bin of the
/// saturated pixels, at the middle of the bin.
Future<double> _dominantHue(CarSpec car) async {
  final stack = await SpriteStack.load(car.asset, sliceCount: car.slices);
  final pixels = stack.rgbaPixels;
  if (pixels == null) {
    stack.dispose();
    fail('${car.id} was not loaded with readable pixels');
  }
  final bins = List<int>.filled(36, 0);
  for (var i = 0; i + 3 < pixels.length; i += 4) {
    if (pixels[i + 3] == 0) continue;
    final r = pixels[i] / 255;
    final g = pixels[i + 1] / 255;
    final b = pixels[i + 2] / 255;
    final maxC = math.max(r, math.max(g, b));
    final minC = math.min(r, math.min(g, b));
    final delta = maxC - minC;
    if (delta == 0 || maxC == 0 || delta / maxC < 0.35) continue;
    double hue;
    if (maxC == r) {
      hue = ((g - b) / delta) % 6;
    } else if (maxC == g) {
      hue = (b - r) / delta + 2;
    } else {
      hue = (r - g) / delta + 4;
    }
    hue *= 60;
    bins[(hue / 10).floor() % 36]++;
  }
  stack.dispose();
  var best = 0;
  for (var i = 1; i < bins.length; i++) {
    if (bins[i] > bins[best]) best = i;
  }
  return best * 10.0 + 5;
}

double _hueDelta(double a, double b) => (a - b + 180) % 360 - 180;
