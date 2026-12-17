import 'dart:math' as math;

/// Engine telemetry for the HUD: how far up the rev range the engine is and
/// which gear the automatic box is in.
///
/// Pure Dart on purpose — the gearbox hysteresis and the rev counter are
/// testable without a widget. The car only reports its signed speed; when
/// manual shifting lands it will write [gear] through the same surface instead
/// of letting [update] decide.
class DriveTelemetry {
  DriveTelemetry({
    required this.maxSpeed,
    this.gearCount = 6,
    this.idleRpm = 0.12,
  })  : assert(gearCount > 0),
        assert(idleRpm >= 0 && idleRpm < 1);

  /// Top speed of the car, in world px/s.
  final double maxSpeed;

  /// Number of forward gears.
  final int gearCount;

  /// Revs shown while the car is stationary, as a fraction of the redline.
  final double idleRpm;

  /// Current forward gear, `1..gearCount`.
  int gear = 1;

  /// Whether the car is reversing (the HUD shows `R` instead of a gear).
  bool reverse = false;

  /// Seconds since the last gear change, for the HUD flash.
  double sinceShift = 0;

  /// How many gear changes happened this session.
  int shiftCount = 0;

  double _lastSpeed = 0;

  /// Top speed of [gear], in px/s.
  ///
  /// Progressive spacing: first gear is short, top gear holds the whole top
  /// end. The exponent is a feel constant, not a real gearbox ratio.
  double topOf(int gear) =>
      maxSpeed * math.pow(gear / gearCount, 1.25).toDouble();

  /// Engine revs as a fraction of the redline, `0..1`.
  ///
  /// Every gear owns the band between the top of the gear below and its own
  /// top speed, so the needle climbs to the redline before each shift and
  /// drops back at the change — the cue a driver reads to decide when to
  /// change up.
  double get rpm {
    final top = topOf(gear);
    final bottom = gear <= 1 ? 0.0 : topOf(gear - 1);
    final span = top - bottom;
    if (span <= 0) return idleRpm;

    final speed = _lastSpeed.abs();
    final band = ((speed - bottom) / span).clamp(0.0, 1.0);
    return idleRpm + (1 - idleRpm) * band;
  }

  /// Feeds one frame of signed speed (px/s). [dt] is in seconds.
  void update(double dt, double speed) {
    if (dt <= 0) return;

    _lastSpeed = speed;
    sinceShift += dt;

    _shiftGear(speed.abs());

    final isReverse = speed < -1;
    if (isReverse != reverse) {
      reverse = isReverse;
    }
  }

  void reset() {
    gear = 1;
    reverse = false;
    sinceShift = 0;
    shiftCount = 0;
    _lastSpeed = 0;
  }

  void _shiftGear(double speed) {
    var changed = false;
    while (gear < gearCount && speed > topOf(gear) * 1.02) {
      gear++;
      changed = true;
    }
    // Hysteresis: drop a gear only once the speed is clearly below the lower
    // gear's top, so hovering on a boundary does not flicker the display.
    while (gear > 1 && speed < topOf(gear - 1) * 0.94) {
      gear--;
      changed = true;
    }
    if (changed) {
      sinceShift = 0;
      shiftCount++;
    }
  }
}
