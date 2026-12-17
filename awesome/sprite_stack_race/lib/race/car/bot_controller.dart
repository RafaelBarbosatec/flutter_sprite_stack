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

  /// Lateral distance kept from the car being passed, centre to centre. Two
  /// bodies are 36 px wide, so this leaves a car's width of daylight.
  static const double _passClearance = 42;

  /// How far off the centreline the bot will go to pass: the asphalt ends at
  /// 68 px and the car is 18 px from its centre to its side.
  static const double _maxLateral = 46;

  /// How close a car in front has to be laterally to be "in the way": at 36 px
  /// the bodies would touch, so anything under that counts.
  static const double _inPathHalf = 38;

  /// Where the bot starts reacting to a car in front, and how much further
  /// ahead it looks per px/s of speed: at top speed it needs ~200 px just to
  /// move two car widths sideways.
  static const double _lookAhead = 110;
  static const double _lookAheadPerSpeed = 0.55;
  static const double _maxLookAhead = 380;

  /// How fast the lateral shift moves, in px/s.
  static const double _shiftRate = 90;

  /// How much heading the wheel is asked for per pixel of lateral error while
  /// a shift is in progress, capped in radians.
  ///
  /// Stanley's cross-track term scales as `1/v`: at top speed it aims a few
  /// degrees and would need several hundred pixels to move one car width —
  /// more road than there is. A pass is a lane change, so the wheel gets the
  /// heading the move itself needs.
  static const double _laneChangeGain = 0.016;
  static const double _maxLaneChange = 0.35;

  /// Centre-to-centre distance at which the bot is nose to gearbox.
  static const double _bumper = 44;

  /// How far behind the bot a car it just went around still counts: without
  /// it the shift would be dropped mid-pass and the bot would cut back into
  /// the car it is overtaking.
  static const double _hold = 130;

  /// Speed the bot creeps at while steering around a car it already stopped
  /// behind: a car that is not moving cannot turn its wheels.
  static const double _creepSpeed = 50;

  /// Samples taken every 3 m along the road when building the speed profile.
  /// At 4 px/m that is one every 12 px: fine enough that a corner is never
  /// missed, cheap enough at 60 fps.
  static const double _profileStep = 3 * Track.pxPerMetre;

  double _throttle = 0;
  double _steer = 0;
  double _targetSpeed = 0;

  /// Lateral shift the bot is carrying right now to go around a car, in world
  /// pixels from its [lane]. Positive is the right side of the track.
  double _avoid = 0;

  /// Where that shift is heading; `0` when the road ahead is clear.
  double _avoidTarget = 0;

  /// Whether a pass is planned this frame, so creeping around is allowed.
  bool _passing = false;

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
    List<Vector2> traffic = const [],
  }) {
    final near = track.nearest(position);
    final speedAbs = speed.abs();

    // --- Stanley steering -------------------------------------------------
    final tangent = track.tangentAtS(near.s);
    final right = Vector2(-tangent.y, tangent.x);
    final lateral = (position - Vector2(near.x, near.y)).dot(right);

    // A car in the way: pick a side, move over and go around it.
    final blockingGap =
        _planPass(position, lateral, tangent, right, speedAbs, traffic);
    final step = _shiftRate * dt;
    _avoid += (_avoidTarget - _avoid).clamp(-step, step).toDouble();
    final line = (lane + _avoid).clamp(-_maxLateral, _maxLateral).toDouble();
    final offset = lateral - line;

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

    // A pass is a lane change, not a drift: the cross-track term alone aims a
    // few degrees at speed, which is more road than there is to move over.
    final lateralError = line - lateral;
    final laneChange = _passing || _avoid.abs() > 0.5
        ? (lateralError * _laneChangeGain)
            .clamp(-_maxLaneChange, _maxLaneChange)
            .toDouble()
        : 0.0;

    final target =
        ((headingError + crossTrack + laneChange) / _maxSteer + feedForward)
            .clamp(-1.0, 1.0)
            .toDouble();
    final maxStep = _steerRate * dt;
    _steer += (target - _steer).clamp(-maxStep, maxStep).toDouble();

    // --- speed ------------------------------------------------------------
    var aim = _cornerSpeed(near.s, speedAbs);

    // A car in the way: arrive only as fast as the road left allows, and once
    // stopped behind one, keep a walking pace so the wheels can still turn and
    // the car comes around instead of sitting there pushing.
    if (blockingGap != null) {
      final room = blockingGap - _bumper;
      final cap = room <= 0 ? 0.0 : math.sqrt(2 * _usableBrake * room);
      aim = math.min(aim, _passing ? math.max(cap, _creepSpeed) : cap);
    }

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

  /// Looks at the cars ahead and decides whether to go around one.
  ///
  /// Returns the centre-to-centre gap to the closest car blocking the line, or
  /// `null` when the path is clear. Sets [_avoidTarget] to the lateral shift
  /// that passes it and [_passing] to whether there is asphalt to do so.
  double? _planPass(
    Vector2 position,
    double lateral,
    Vector2 tangent,
    Vector2 right,
    double speedAbs,
    List<Vector2> traffic,
  ) {
    final lookAhead = (_lookAhead + speedAbs * _lookAheadPerSpeed)
        .clamp(_lookAhead, _maxLookAhead)
        .toDouble();

    var gap = double.infinity;
    var side = 0.0;
    var nearby = false;
    for (final other in traffic) {
      final dx = other.x - position.x;
      final dy = other.y - position.y;
      final ahead = dx * tangent.x + dy * tangent.y;
      // Behind us, or far enough that moving over now would be pointless.
      if (ahead < -_hold || ahead > lookAhead) continue;
      final otherSide = dx * right.x + dy * right.y;
      final lateralGap = otherSide.abs();
      // A car still close to our line keeps the shift alive even once the
      // gap opens: dropping it here would cut the bot back into the car it
      // is in the middle of passing.
      if (lateralGap < _passClearance + 4) nearby = true;
      // Only a car that would touch us is worth slowing down for; two cars
      // can comfortably run side by side.
      if (lateralGap > _inPathHalf) continue;
      if (ahead < 0) continue;
      if (ahead < gap) {
        gap = ahead;
        side = otherSide;
      }
    }

    if (!gap.isFinite) {
      // Nothing ahead to brake for. A car still beside us keeps the shift
      // where it is; otherwise go back to the lane.
      if (!nearby) {
        _avoidTarget = 0;
        _passing = false;
      }
      return null;
    }

    _avoidTarget = 0;
    _passing = false;

    // Two ways around. Take the one nearest to where the car already is, as
    // long as it keeps the wheels on the asphalt.
    final otherLateral = lateral + side;
    final options = <double>[
      otherLateral - _passClearance,
      otherLateral + _passClearance,
    ]..sort((a, b) => (a - lateral).abs().compareTo((b - lateral).abs()));

    for (final target in options) {
      if (target.abs() > _maxLateral) continue;
      final probe = position + right * (target - lateral);
      if (track.cellAt(probe) != TrackCell.asphalt) continue;
      _avoidTarget = target - lane;
      _passing = true;
      break;
    }
    return gap;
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
