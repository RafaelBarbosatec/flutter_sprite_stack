import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';

import 'car_controller.dart';
import 'track.dart';

/// Drives a car around [track] with pure pursuit: aim at a point a little
/// ahead on the centreline, steer at it, and brake for the tightest corner
/// coming up.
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
  /// different one or they will drive in single file.
  final double lane;

  /// Extra fraction of top speed, used for rubber-banding. The race nudges it
  /// so a bot that fell behind can catch up and one that ran away does not
  /// vanish into the distance.
  double boost = 0;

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

    // Look further ahead the faster the car is: the aim point has to sit
    // outside the turning circle, otherwise the bot saws at the wheel.
    final lookAhead = (speedAbs * 0.32).clamp(45.0, 150.0);
    final aimS = near.s + lookAhead;
    final aim = _lanePoint(aimS, lane);

    final desired = math.atan2(aim.y - position.y, aim.x - position.x);
    final error = _wrap(desired - heading);
    _steer = (error * 2.4).clamp(-1.0, 1.0);

    _targetSpeed = _cornerSpeed(near.s) * (1 + boost);

    // Pointing the wrong way: lift and let the steering bring it round
    // instead of ploughing into the barrier at full throttle.
    if (error.abs() > 1.2 && speedAbs > 60) {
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

  /// A point on the centreline at arc length [s], pushed out by [offset] along
  /// the track normal (positive is the left side in world space).
  Vector2 _lanePoint(double s, double offset) {
    final point = track.pointAt(s);
    if (offset == 0) return point;
    final tangent = track.tangentAtS(s);
    return point + Vector2(-tangent.y, tangent.x) * offset;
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
