import 'dart:math' as math;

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

  // Physics, in world pixels and seconds (4 px = 1 m). Every rating feeds a
  // derived value; a 10 is the F1, the reference car the tracks were tuned on.
  //
  // Longitudinal numbers sit between a real F1 car and an arcade racer. The
  // old constants were pure arcade: 260 px/s² (6.6 g) meant 0-100 km/h in
  // 0.4 s and a gear change every ~0.3 s. `accelRate` is now ~1.8 g at the F1
  // rating plus the taper in [accelAt]: 0-100 km/h in ~1.7 s, 0-200 km/h in
  // ~3.9 s, and each gear lasts half a second or more — see the gearbox in
  // DriveTelemetry.
  double get accelRate => 30 + 4.05 * acceleration;

  /// Full-throttle acceleration at [speed], in px/s².
  ///
  /// A real engine is traction limited off the line and power limited up top,
  /// so the pull fades as the car approaches [maxSpeed]: full strength at
  /// rest, a quarter of it at the rev limit. Constant acceleration would make
  /// the top of the range feel as punchy as the launch and would hold every
  /// gear for the same handful of frames.
  double accelAt(double speed) {
    final load = (speed.abs() / maxSpeed).clamp(0.0, 1.0);
    return accelRate * (1 - 0.75 * load);
  }

  /// Full braking deceleration, in px/s² — about 5 g at the default rating,
  /// which is what a flat-out F1 stop pulls. The old 650 px/s² was 16 g: the
  /// car stopped on the spot and the bots never had to plan a braking zone.
  double get brakeRate => 140 + 6 * cornering;

  /// Whether the car should be snapped to a standstill this frame.
  ///
  /// Only when nobody is asking for drive. At this acceleration a single
  /// 60 Hz frame adds less than 1 px/s, so a dead zone enforced regardless of
  /// the pedal zeroed the speed on every step and the whole grid sat still.
  bool shouldStop(double speed, double throttle) =>
      speed.abs() < 1 && throttle == 0;

  double get maxSpeed => 300 + 18 * topSpeed;
  double get maxGrassSpeed => maxSpeed * 0.31;
  double get maxReverse => maxSpeed * 0.25;

  /// Steering lock, in radians per second.
  double get turnRate => 1.8 + 0.1 * cornering;

  /// Lateral grip of the tyres, in px/s²: the most the car can pull sideways.
  ///
  /// 240 px/s² is ~6.1 g at the F1 rating — a winged car in a fast corner,
  /// tuned on the generous side so the car still feels planted. This limit is
  /// what makes a corner cost speed: before it existed the only cap was
  /// steering lock, and since yaw rate stayed high as speed rose, lateral
  /// acceleration grew with it — a full-lock bend at 300 km/h pulled 15 g, so
  /// any corner could be taken flat.
  double get gripRate => 60 + 18 * cornering;

  /// Yaw rate at full lock at [speed], in rad/s.
  ///
  /// The lower of two limits:
  ///  * the steering — `turnRate · lock(v) · lowSpeed(v)`: the geometry up to
  ///    the lock loss, times the arcade "the wheel does little when crawling"
  ///    factor below 140 px/s;
  ///  * the tyres — lateral acceleration is `v · yaw`, so `yaw ≤ gripRate / v`.
  ///
  /// Shared with [BotController], which plans its corner speeds from the same
  /// function that actually turns the car.
  double yawRateAt(double speed) {
    final v = speed.abs();
    if (v <= 0) return 0;
    final lock =
        (1 - speedLockLoss * (v / maxSpeed)).clamp(0.15, 1.0).toDouble();
    final lowSpeed = (v / 140).clamp(0.0, 1.0).toDouble();
    final steering = turnRate * lock * lowSpeed;
    return math.min(steering, gripRate / v);
  }

  /// How much of the steering lock the car loses at top speed: at
  /// `maxSpeed` it can only use `1 - speedLockLoss` of it. Shared with
  /// [BotController], whose corner-speed model has to match this exactly or
  /// the bots brake for a car that does not exist.
  static const double speedLockLoss = 0.55;

  /// The car the project shipped with: red, white and a dash of yellow, 15
  /// slices.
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

  /// Mid-engine V8: the best all-rounder of the road cars — as much power as
  /// any of them and the most agile of them.
  ///
  /// The five road cars share 19-slice strips, so their cells are 30 px wide;
  /// at scale 1 each one sits on the same 30 px tread as the F1 (38 x 0.8).
  static const CarSpec ferrari = CarSpec(
    id: 'ferrari_458',
    name: 'Ferrari 458',
    team: 'Vermelho',
    asset: 'sprites/car/ferrari_458_slices.png',
    slices: 19,
    scale: 1,
    acceleration: 9,
    cornering: 9,
    topSpeed: 9,
    liveryHue: 0, // red
  );

  /// All-wheel drive V10: as quick off the line as the Ferrari and just as
  /// planted, giving up a little top speed for the traction.
  static const CarSpec audi = CarSpec(
    id: 'audi_r8_gt',
    name: 'Audi R8 GT',
    team: 'Verde',
    asset: 'sprites/car/audi_r8_gt_slices.png',
    slices: 19,
    scale: 1,
    acceleration: 9,
    cornering: 9,
    topSpeed: 8,
    liveryHue: 130, // green
  );

  /// Front-engine V8 with the longest legs: it matches the Ferrari's top
  /// speed, with a little less grip through the twisty bits.
  static const CarSpec corvette = CarSpec(
    id: 'corvette_z06',
    name: 'Corvette Z06',
    team: 'Laranja',
    asset: 'sprites/car/corvette_z06_slices.png',
    slices: 19,
    scale: 1,
    acceleration: 9,
    cornering: 8,
    topSpeed: 9,
    liveryHue: 27, // orange
  );

  /// Old-school muscle: plenty of motor and the least grip in the garage, so
  /// it wins the drag to the next braking zone and loses the corner at the end
  /// of it.
  static const CarSpec mustang = CarSpec(
    id: 'mustang_boss_302',
    name: 'Mustang Boss 302',
    team: 'Amarelo',
    asset: 'sprites/car/mustang_boss_302_slices.png',
    slices: 19,
    scale: 1,
    acceleration: 8,
    cornering: 7,
    topSpeed: 7,
    liveryHue: 52, // yellow
  );

  /// Compact turbo six: the least power and the lowest top speed of the road
  /// cars, tidy through the corners and nothing more.
  static const CarSpec bmw = CarSpec(
    id: 'bmw_1m',
    name: 'BMW 1M',
    team: 'Azul',
    asset: 'sprites/car/bmw_1m_slices.png',
    slices: 19,
    scale: 1,
    acceleration: 7,
    cornering: 8,
    topSpeed: 6,
    liveryHue: 212, // blue
  );

  /// Every car the garage offers, from the quickest car to the most forgiving.
  /// New cars go here plus their slice strip.
  static const List<CarSpec> roster = [
    f1,
    ferrari,
    audi,
    corvette,
    mustang,
    bmw,
  ];

  static CarSpec byId(String id) =>
      roster.firstWhere((car) => car.id == id, orElse: () => f1);
}
