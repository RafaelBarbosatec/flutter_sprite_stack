import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';

import 'car_controller.dart';
import '../../garage/car_spec.dart';
import '../track/track.dart';

/// Drives a car around [track] with a Stanley controller: it looks at the
/// nearest point of the centreline, corrects both the heading error and the
/// lateral error, and brakes for the tightest corner coming up.
///
/// Stanley is the follow-up to pure pursuit. Pure pursuit only chases a point
/// ahead, so it cuts corners and wobbles when the car is already close to the
/// line. Stanley adds the cross-track term — "how far off the line am I" — so
/// the car pulls back to the centre instead of merely pointing at it.
///
/// It feeds the same [CarController] interface as the keyboard, so a bot car
/// uses the real physics, the real barriers and the real off-track penalty —
/// no shortcuts along a spline.
///
/// Two things make it usable on a real circuit:
///  * the **curvature feedforward** term, without which Stanley straightens up
///    in the middle of a constant corner and drives off the outside;
///  * a **braking-limited speed profile** built from the car's own steering
///    geometry, so it slows down for a corner the car cannot actually take.
class BotController implements CarController {
  BotController({
    required this.track,
    required this.spec,
    this.skill = 0.8,
    this.lane = 0,
    this.pace = 1,
    this.rubberBand = 1,
  })  : assert(skill >= 0 && skill <= 1, 'skill lives in 0..1'),
        assert(pace > 0 && pace <= 1, 'pace is a fraction of the car limit'),
        assert(rubberBand >= 0, 'a negative rubber band would slow the pack');

  final Track track;

  /// The car this bot drives. Its ratings are what the corner-speed model is
  /// derived from, so a bot never asks for a corner the car cannot take.
  final CarSpec spec;

  /// `0` is a cautious backmarker, `1` a clean and fast driver.
  final double skill;

  /// Lateral offset from the centreline, in world pixels. Give each bot a
  /// different one or they will drive in single file. Positive is the right
  /// side of the track.
  final double lane;

  /// Fraction of the car's real pace this bot is allowed to use. `1` drives at
  /// the limit; `0.9` laps ~10% slower. This is the knob difficulty levels use
  /// to separate a backmarker from an alien — [skill] changes how tidy the
  /// driving is, [pace] changes how fast it is.
  final double pace;

  /// Multiplier on the rubber band the race applies to [boost]. `0` means no
  /// catch-up at all, `1` the standard window.
  final double rubberBand;

  /// Extra fraction of top speed, used for rubber-banding. The race nudges it
  /// so a bot that fell behind can catch up and one that ran away does not
  /// vanish into the distance.
  double boost = 0;

  // Stanley gains. `crossTrackGain` is how hard a lateral error pulls the wheel
  // back; `softening` keeps that pull finite at a standstill; `maxSteer` is the
  // angle that maps to full lock in the car's normalised steering.
  static const double _crossTrackGain = 2.6;
  static const double _softening = 60;
  static const double _maxSteer = 0.9;

  /// How fast the wheel can move, in full-lock units per second. A human does
  /// not snap the wheel from lock to lock in one frame, and neither should the
  /// bot: it is what keeps the line smooth at speed.
  static const double _steerRate = 8;

  /// How much of the car's steering lock the bot is willing to use. A skilled
  /// driver leans on the tyres harder, which is also why a better bot aims at
  /// a higher corner speed.
  double get _lockUse => (0.72 + 0.22 * skill).clamp(0.0, 1.0).toDouble();

  /// How much of the car's braking power the bot dares to use.
  double get _usableBrake => spec.brakeRate * (0.75 + 0.2 * skill);

  /// Samples taken every 3 m along the road when building the speed profile.
  /// At 4 px/m that is one every 12 px: fine enough that a corner is never
  /// missed, cheap enough at 60 fps.
  static const double _profileStep = 3 * Track.pxPerMetre;

  double _throttle = 0;
  double _steer = 0;
  double _targetSpeed = 0;

  @override
  double get throttle => _throttle;

  @override
  double get steer => _steer;

  @override
  bool get handbrake => false;

  /// Speed the bot is currently aiming for, in px/s. Exposed for tests and for
  /// a debug overlay.
  double get targetSpeed => _targetSpeed;

  @override
  void update({
    required Vector2 position,
    required double heading,
    required double speed,
    required double dt,
  }) {
    final near = track.nearest(position);
    final speedAbs = speed.abs();

    // --- Stanley steering -------------------------------------------------
    final tangent = track.tangentAtS(near.s);
    final right = Vector2(-tangent.y, tangent.x);
    final offset = (position - Vector2(near.x, near.y)).dot(right) - lane;

    // Heading error is measured against a tangent slightly ahead of the
    // nearest point, not at it: on a polyline sampled every 1.5 m the tangent
    // at one sample jitters, and the faster the car the further ahead it needs
    // to look for the error to mean anything.
    final previewS = near.s + (speedAbs * 0.16).clamp(30.0, 110.0);
    final preview = track.tangentAtS(previewS);
    final headingError = _wrap(math.atan2(preview.y, preview.x) - heading);

    // Off the asphalt the car is slow and sliding; lean on the cross-track
    // term so it rejoins the track instead of running wide along the grass.
    final offTrack = track.cellAt(position) != TrackCell.asphalt;
    final gain = offTrack ? _crossTrackGain * 1.6 : _crossTrackGain;

    // The classic Stanley term: atan(k·e / v), softened so it does not explode
    // when the car is stopped. Positive offset (car right of its line) must
    // steer left, hence the minus sign.
    final crossTrack = -math.atan2(gain * offset, speedAbs + _softening);

    // Feedforward: the lock needed just to hold the corner the car is in.
    // Stanley alone has no term for curvature — in a steady corner both the
    // heading error and the cross-track error go to zero, the wheel returns to
    // centre and the car drives straight off the outside. This is the term
    // that makes it turn at all.
    final feedForward = _curvatureSteer(near.s, speedAbs);

    final target = ((headingError + crossTrack) / _maxSteer + feedForward)
        .clamp(-1.0, 1.0)
        .toDouble();
    final maxStep = _steerRate * dt;
    _steer += (target - _steer).clamp(-maxStep, maxStep).toDouble();

    // --- speed ------------------------------------------------------------
    var aim = _cornerSpeed(near.s, speedAbs);

    // Pointing the wrong way or far off the line: lift, let the steering bring
    // it round, and do not carry race speed into the recovery.
    if (headingError.abs() > 1.2) {
      aim = math.min(aim, 80);
    } else if (headingError.abs() > 0.5) {
      aim = math.min(aim, 200);
    }
    if (offset.abs() > 50) aim = math.min(aim, 240);
    if (offTrack) aim = math.min(aim, spec.maxGrassSpeed * 0.9);

    _targetSpeed = aim;

    // Proportional pedals. The car saturates at ±1, but a small difference
    // should be a small pedal, not a switch banging on and off every frame.
    final diff = _targetSpeed - speedAbs;
    if (diff > 4) {
      _throttle = (diff / 60).clamp(0.35, 1.0).toDouble();
    } else if (diff < -12) {
      _throttle = -math.min(-diff / 60, 1.0);
    } else {
      _throttle = 0;
    }
  }

  /// Steering (normalised, `+1` = full right) that holds the curvature at [s].
  ///
  /// The car turns at `steer · turnRate · lock(v) · grip(v)` rad/s, and holding
  /// a radius `r` at speed `v` needs `v/r` rad/s. Solving for the input gives
  /// `steer = (v / r) / (turnRate · lock · grip)`. [track.turnAt] supplies the
  /// sign: `+1` is the car's right, which is positive steering.
  double _curvatureSteer(double s, double speedAbs) {
    final index = _indexAt(s);
    final radiusPx = track.radiusAt(index) * Track.pxPerMetre;
    if (!radiusPx.isFinite || radiusPx <= 0) return 0;

    final lock = (1 - CarSpec.speedLockLoss * (speedAbs / spec.maxSpeed))
        .clamp(0.15, 1.0)
        .toDouble();
    final grip = (speedAbs / 140).clamp(0.25, 1.0).toDouble();
    final steer = (speedAbs / radiusPx) / (spec.turnRate * lock * grip);
    return track.turnAt(index) * steer.clamp(-1.0, 1.0);
  }

  /// The fastest this car can still be going at [s] without going wide later.
  ///
  /// This is a braking-limited speed profile, not a "how fast can I enter this
  /// one corner" lookup: for every sample up to the braking horizon it takes
  /// the corner speed there and asks how fast we may be **now** and still shed
  /// speed in time (`v² = v_corner² + 2·a·d`). The minimum wins, so the bot
  /// starts braking before the corner instead of at it.
  double _cornerSpeed(double s, double speedAbs) {
    // Rubber-banding only raises the straight-line cap. It must never raise
    // the corner limit: a bot nudged to catch up would arrive too hot, run
    // wide, and the "catch up" would cost it more time than it won.
    final cap = spec.maxSpeed * (0.72 + 0.28 * skill) * (1 + boost) * pace;
    final brake = _usableBrake;

    // Enough road to stop from the current speed, plus margin for the corner
    // itself. Never less than 75 m, so a straight at top speed still sees the
    // corner at its end.
    final horizon = (speedAbs * speedAbs / (2 * brake) + 240)
        .clamp(300.0, 900.0)
        .toDouble();

    var allowed = cap;
    for (var d = 0.0; d <= horizon; d += _profileStep) {
      final corner = _speedForRadius(_radiusAtS(s + d));
      final now = math.sqrt(corner * corner + 2 * brake * d);
      if (now < allowed) allowed = now;
    }
    return allowed;
  }

  /// Fastest speed at which the car can hold a corner of [radiusPx].
  ///
  /// The car steers at `turnRate · lock · steer` radians per second and loses
  /// lock as it speeds up (`lock = 1 - loss·v/maxSpeed`). A corner of radius
  /// `r` needs `v/r ≤ turnRate · lock · steer`; solving that for `v` gives
  ///   `v = k·r / (1 + k·r·loss/maxSpeed)`, with `k = turnRate · steer`.
  ///
  /// This is the whole point: the old model used a made-up grip constant and
  /// asked for corner speeds ~2x what the car's steering geometry allows, so
  /// the bots arrived too hot and ran wide.
  double _speedForRadius(double radiusPx) {
    // A straight has no corner limit: let the straight-line cap decide. Returning
    // `maxSpeed` here would also cap the rubber-band boost on the straights,
    // which is the only place it is supposed to help.
    if (!radiusPx.isFinite) return double.infinity;

    // Below 10 m the curvature estimate is noise; clamp instead of asking for
    // an impossibly slow corner.
    final r = radiusPx.clamp(4 * Track.pxPerMetre, 1e6).toDouble();
    final k = spec.turnRate * _lockUse;
    final limit = k * r / (1 + k * r * CarSpec.speedLockLoss / spec.maxSpeed);
    return limit * pace;
  }

  /// Radius of curvature at arc length [s], in world pixels.
  double _radiusAtS(double s) => track.radiusAt(_indexAt(s)) * Track.pxPerMetre;

  int _indexAt(double s) {
    final count = track.centreline.length;
    final d = s % track.length;
    return ((d / track.length) * count).floor() % count;
  }

  static double _wrap(double radians) {
    var angle = radians;
    while (angle > math.pi) {
      angle -= 2 * math.pi;
    }
    while (angle < -math.pi) {
      angle += 2 * math.pi;
    }
    return angle;
  }
}
