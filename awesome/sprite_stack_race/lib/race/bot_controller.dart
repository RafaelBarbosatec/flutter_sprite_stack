import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';

import 'car_controller.dart';
import 'track.dart';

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
class BotController implements CarController {
  BotController({
    required this.track,
    required this.maxSpeed,
    this.skill = 0.8,
    this.lane = 0,
  }) : assert(skill >= 0 && skill <= 1, 'skill lives in 0..1');

  final Track track;

  /// The car's top speed in world px/s, from its [CarSpec].
  final double maxSpeed;

  /// `0` is a cautious backmarker, `1` a clean and fast driver.
  final double skill;

  /// Lateral offset from the centreline, in world pixels. Give each bot a
  /// different one or they will drive in single file. Positive is the right
  /// side of the track.
  final double lane;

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
    // Heading error is measured against a tangent slightly ahead of the
    // nearest point, not at it: on a polyline sampled every 1.5 m the tangent
    // at one sample jitters, and a car at 480 px/s does not need to know
    // about it.
    final previewS = near.s + (speedAbs * 0.12).clamp(20.0, 60.0);
    final preview = track.tangentAtS(previewS);
    final headingError = _wrap(math.atan2(preview.y, preview.x) - heading);

    // Signed distance from the line we want to hold. `right` is the track
    // normal on the driver's right, so `lane` (also right-positive) shifts the
    // reference line the same way the pursuit version did.
    final tangent = track.tangentAtS(near.s);
    final right = Vector2(-tangent.y, tangent.x);
    final offset = (position - Vector2(near.x, near.y)).dot(right) - lane;

    // The classic Stanley term: atan(k·e / v), softened so it does not explode
    // when the car is stopped. Positive offset (car right of its line) must
    // steer left, hence the minus sign.
    final crossTrack =
        -math.atan2(_crossTrackGain * offset, speedAbs + _softening);

    final target = ((headingError + crossTrack) / _maxSteer).clamp(-1.0, 1.0);
    final maxStep = _steerRate * dt;
    _steer += (target - _steer).clamp(-maxStep, maxStep).toDouble();

    // --- speed ------------------------------------------------------------
    _targetSpeed = _cornerSpeed(near.s) * (1 + boost);

    // Pointing the wrong way: lift and let the steering bring it round
    // instead of ploughing into the barrier at full throttle.
    if (headingError.abs() > 1.2 && speedAbs > 60) {
      _targetSpeed = math.min(_targetSpeed, 80);
    }

    if (speedAbs < _targetSpeed - 6) {
      _throttle = 1;
    } else if (speedAbs > _targetSpeed + 18) {
      _throttle = -1;
    } else {
      _throttle = 0;
    }
  }

  /// Top speed the next few metres allow.
  ///
  /// Constant lateral acceleration is a good enough tyre model for a bot:
  /// `v = sqrt(a · r)`. [grip] rises with [skill], so the quick bot brakes
  /// later and carries more speed through the same corner.
  double _cornerSpeed(double s) {
    var tightest = double.infinity;
    for (var ahead = 40.0; ahead <= 260; ahead += 40) {
      final radius = track.radiusAt(_indexAt(s + ahead)) * Track.pxPerMetre;
      if (radius < tightest) tightest = radius;
    }

    final grip = 1400 + 900 * skill;
    final corner = math.sqrt(grip * math.max(tightest, 40));
    final cap = maxSpeed * (0.72 + 0.28 * skill);
    return math.min(cap, corner);
  }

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
