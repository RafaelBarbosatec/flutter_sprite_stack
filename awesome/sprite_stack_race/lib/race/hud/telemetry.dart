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
    this.gearCount = 8,
    this.idleRpm = 0.12,
  })  : assert(gearCount > 0),
        assert(idleRpm >= 0 && idleRpm < 1);

  /// Top speed of the car, in world px/s.
  final double maxSpeed;

  /// Number of forward gears.
  ///
  /// Eight, like a modern F1 box. Fewer gears with the same top speed means
  /// wider steps: the revs fall further on each change and the car spends
  /// longer in each one, which reads as a lazy road-car box rather than a
  /// racing one.
  final int gearCount;

  /// Revs shown while the car is stationary, as a fraction of the redline.
  final double idleRpm;

  /// Where first gear tops out, as a fraction of [maxSpeed].
  ///
  /// A real F1 first gear is good for a little over 100 km/h, not for a fifth
  /// of the car's top speed: that is what made every lower gear last a couple
  /// of frames and the box look like it was shifting at random.
  static const double firstGearRatio = 0.23;

  /// The box changes up at this fraction of the redline.
  static const double upshiftRpm = 0.97;

  /// And back down below this one. Deliberately well under the point an
  /// upshift lands on (~0.81), so the display has a wide dead zone and cannot
  /// bounce across a boundary.
  static const double downshiftRpm = 0.45;

  /// Current forward gear, `1..gearCount`.
  int gear = 1;

  /// Whether the car is reversing (the HUD shows `R` instead of a gear).
  bool reverse = false;

  /// Seconds since the last gear change, for the HUD flash.
  double sinceShift = 0;

  /// How many gear changes happened this session.
  int shiftCount = 0;

  double _lastSpeed = 0;

  /// Ratio between the top speed of one gear and the one below it.
  ///
  /// Gearboxes are spaced evenly in ratio terms, not in km/h: every gear is
  /// the same fraction above the previous one (about 1.23 for eight gears),
  /// so the engine falls from the redline to ~81% on every change. The old
  /// `(gear/count)^1.25` curve made first gear span 46 km/h and the last one
  /// 100 km/h, which is why the first shifts came in a burst.
  double get _ratioStep => gearCount <= 1
      ? 1
      : math.pow(1 / firstGearRatio, 1 / (gearCount - 1)).toDouble();

  /// Top speed of [gear], in px/s. The last gear reaches [maxSpeed].
  double topOf(int gear) {
    // Clamped to the last gear so an out-of-range probe cannot report a top
    // speed above the car's own limit.
    final g = gear.clamp(1, gearCount);
    return maxSpeed * firstGearRatio * math.pow(_ratioStep, g - 1).toDouble();
  }

  /// Engine revs in [gear] at [speed], as a fraction of the redline.
  double _rpmAt(int gear, double speed) {
    final top = topOf(gear);
    if (top <= 0) return idleRpm;
    final band = (speed.abs() / top).clamp(0.0, 1.0);
    return idleRpm + (1 - idleRpm) * band;
  }

  /// Engine revs as a fraction of the redline, `0..1`.
  ///
  /// In a real box the engine is tied to road speed through the selected
  /// ratio: within a gear the needle climbs from idle to the redline, and an
  /// upshift drops it by the ratio between the gears (~19%), not all the way
  /// back to idle. The old band model reset the needle to tickover on every
  /// change, which is what a clutch slip would do, not a race gearbox.
  double get rpm => _rpmAt(gear, _lastSpeed);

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
    while (gear < gearCount && _rpmAt(gear, speed) >= upshiftRpm) {
      gear++;
      changed = true;
    }
    // Downshift once the engine has fallen off the bottom of its range. The
    // gear below is then well above the downshift point, so hovering on a
    // boundary cannot flicker the display.
    while (gear > 1 && _rpmAt(gear, speed) < downshiftRpm) {
      gear--;
      changed = true;
    }
    if (changed) {
      sinceShift = 0;
      shiftCount++;
    }
  }
}
