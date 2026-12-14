import 'package:flutter/foundation.dart';

import 'livery.dart';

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
    this.liveryHue = 0,
    this.livery,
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

  /// Hue (degrees) of the car's paint in the source art. Used as the centre of
  /// the window a [livery] swaps; white, glass, tyres and black stay put.
  final double liveryHue;

  /// Paint picked in the garage, or `null` for the original livery.
  final Livery? livery;

  /// Copy of this car wearing [livery] (`null` restores the original paint).
  CarSpec withLivery(Livery? livery) => CarSpec(
        id: id,
        name: name,
        team: team,
        asset: asset,
        slices: slices,
        scale: scale,
        acceleration: acceleration,
        cornering: cornering,
        topSpeed: topSpeed,
        liveryHue: liveryHue,
        livery: livery,
      );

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

  /// How much of the steering lock the car loses at top speed: at
  /// `maxSpeed` it can only use `1 - speedLockLoss` of it. Shared with
  /// [BotController], whose corner-speed model has to match this exactly or
  /// the bots brake for a car that does not exist.
  static const double speedLockLoss = 0.55;

  /// The car the project shipped with: red and white, 15 slices.
  ///
  /// Its ratings are all 10, so the derived physics is exactly the set of
  /// constants the car used before the garage existed.
  static const CarSpec f1 = CarSpec(
    id: 'f1',
    name: 'F1',
    team: 'Vermelho · Prata',
    asset: 'sprites/car/slices.png',
    slices: 15,
    scale: 0.8,
    acceleration: 10,
    cornering: 10,
    topSpeed: 10,
    liveryHue: 0, // red
  );

  /// White and red, quick in a straight line and a handful in the twisty bits.
  ///
  /// 18 slices, so the strip cells are 27 px wide; at this scale the car has
  /// the same on-track width as the F1 (30 px).
  static const CarSpec white = CarSpec(
    id: 'white',
    name: 'White',
    team: 'Branco · Vermelho',
    asset: 'sprites/car/white_car.png',
    slices: 18,
    scale: 1.11,
    acceleration: 9,
    cornering: 6,
    topSpeed: 9,
    liveryHue: 0, // red trim on white
  );

  /// Blue and white, slower on the straights and much happier in a corner.
  static const CarSpec blue = CarSpec(
    id: 'blue',
    name: 'Blue',
    team: 'Azul · Branco',
    asset: 'sprites/car/blue_car.png',
    slices: 15,
    scale: 1.25,
    acceleration: 6,
    cornering: 9,
    topSpeed: 8,
    liveryHue: 212, // blue body
  );

  /// Every car the garage offers. New cars go here plus their slice strip.
  static const List<CarSpec> roster = [f1, white, blue];

  static CarSpec byId(String id) =>
      roster.firstWhere((car) => car.id == id, orElse: () => f1);
}
