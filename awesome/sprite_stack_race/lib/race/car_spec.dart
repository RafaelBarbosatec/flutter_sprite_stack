import 'package:flutter/foundation.dart';

/// One playable car.
///
/// The three ratings are the numbers the garage shows and the only thing that
/// changes between cars: everything else (acceleration, braking, top speed,
/// steering lock) is derived from them, so a new car is one literal in
/// [CarSpec.roster] plus its slice strip.
@immutable
class CarSpec {
  const CarSpec({
    required this.id,
    required this.name,
    required this.team,
    required this.asset,
    required this.slices,
    required this.scale,
    required this.acceleration,
    required this.cornering,
    required this.topSpeed,
  });

  /// Stable id, used by tests and by the saved selection later on.
  final String id;

  /// Shown in the garage and on the home screen.
  final String name;

  /// Livery name under the car name.
  final String team;

  /// Slice strip, relative to the assets root.
  final String asset;

  /// Number of slices in [asset] (the strip is split evenly).
  final int slices;

  /// Sprite scale that puts every car at roughly the same on-track width.
  final double scale;

  /// 0..10 ratings.
  final double acceleration;
  final double cornering;
  final double topSpeed;

  // Physics, in world pixels and seconds (4 px = 1 m). The ratings map onto the
  // old hand-tuned constants: a 10 in a stat is exactly what the single car
  // used before the garage existed, so the handling still feels the same.
  double get accelRate => 120 + 14 * acceleration;
  double get brakeRate => 450 + 20 * cornering;
  double get maxSpeed => 300 + 18 * topSpeed;
  double get maxGrassSpeed => maxSpeed * 0.31;
  double get maxReverse => maxSpeed * 0.25;

  /// Steering lock, in radians per second.
  double get turnRate => 1.8 + 0.1 * cornering;

  /// Red and white, quick in a straight line and a handful in the twisty bits.
  static const CarSpec scarlet = CarSpec(
    id: 'scarlet',
    name: 'Scarlet',
    team: 'Vermelho · Prata',
    asset: 'sprites/cars/scarlet/slices.png',
    slices: 18,
    scale: 1.11,
    acceleration: 9,
    cornering: 6,
    topSpeed: 9,
  );

  /// Blue and white, slower on the straights and much happier in a corner.
  static const CarSpec azure = CarSpec(
    id: 'azure',
    name: 'Azure',
    team: 'Azul · Branco',
    asset: 'sprites/cars/azure/slices.png',
    slices: 15,
    scale: 1.25,
    acceleration: 6,
    cornering: 9,
    topSpeed: 8,
  );

  static const List<CarSpec> roster = [scarlet, azure];

  static CarSpec byId(String id) =>
      roster.firstWhere((car) => car.id == id, orElse: () => scarlet);
}
