import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import 'livery.dart';

/// The front wheels of a car, split out of its strip so they can be steered.
///
/// A stack is a list of cells: one per height above the ground. Cutting the
/// tyre out of the lowest cells into its own small stack turns it into a
/// `SpriteStackChild`, which has its own `yaw` — so the wheel can turn while
/// the body keeps its heading. The rear tyres never turn and stay painted in
/// the chassis.
@immutable
class WheelSplit {
  const WheelSplit({
    required this.chassis,
    required this.left,
    required this.right,
    required this.slices,
    required this.leftOffset,
    required this.rightOffset,
  });

  /// The strip with the front tyres erased.
  final String chassis;

  /// The two front tyres, each its own stack.
  final String left;
  final String right;

  /// Slices in each wheel stack (the height the tyre occupies).
  final int slices;

  /// Where the centre of each tyre sits on the chassis, in its art pixels,
  /// measured from the centre of the chassis' ground slice. `dy` is positive
  /// towards the nose — the same convention as the stack itself.
  final Offset leftOffset;
  final Offset rightOffset;
}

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
    this.wheels,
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

  /// Front wheels cut out of [asset] (`sprites/car/make_wheels.py` does the
  /// cutting). `null` keeps the whole car in one strip, wheels included: they
  /// then only turn with the body.
  final WheelSplit? wheels;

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
        wheels: wheels,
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
    wheels: WheelSplit(
      chassis: 'sprites/car/f1_chassis.png',
      left: 'sprites/car/f1_wheel_left.png',
      right: 'sprites/car/f1_wheel_right.png',
      slices: 12,
      leftOffset: Offset(-12, 18.5),
      rightOffset: Offset(12, 18.5),
    ),
  );

  /// White with green trim, quick in a straight line and a handful in the
  /// twisty bits.
  ///
  /// 18 slices, so the strip cells are 27 px wide; at this scale the car has
  /// the same on-track width as the F1 (30 px).
  static const CarSpec cometa = CarSpec(
    id: 'cometa',
    name: 'Cometa',
    team: 'Branco · Verde',
    asset: 'sprites/car/cometa_car.png',
    slices: 18,
    scale: 1.11,
    acceleration: 9,
    cornering: 6,
    topSpeed: 9,
    liveryHue: 130, // green trim on white
    wheels: WheelSplit(
      chassis: 'sprites/car/cometa_chassis.png',
      left: 'sprites/car/cometa_wheel_left.png',
      right: 'sprites/car/cometa_wheel_right.png',
      slices: 2,
      leftOffset: Offset(-10.5, 12.5),
      rightOffset: Offset(10.5, 12.5),
    ),
  );

  /// Blue and white, slower on the straights and much happier in a corner.
  static const CarSpec cobra = CarSpec(
    id: 'cobra',
    name: 'Cobra',
    team: 'Azul · Branco',
    asset: 'sprites/car/cobra_car.png',
    slices: 15,
    scale: 1.25,
    acceleration: 6,
    cornering: 9,
    topSpeed: 8,
    liveryHue: 212, // blue body
    wheels: WheelSplit(
      chassis: 'sprites/car/cobra_chassis.png',
      left: 'sprites/car/cobra_wheel_left.png',
      right: 'sprites/car/cobra_wheel_right.png',
      slices: 2,
      leftOffset: Offset(-8.5, 11.5),
      rightOffset: Offset(8.5, 11.5),
    ),
  );

  /// Every car the garage offers. New cars go here plus their slice strip.
  static const List<CarSpec> roster = [f1, cometa, cobra];

  static CarSpec byId(String id) =>
      roster.firstWhere((car) => car.id == id, orElse: () => f1);
}
