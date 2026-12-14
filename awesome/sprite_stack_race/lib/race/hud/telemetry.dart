import 'dart:collection';
import 'dart:math' as math;

/// Longitudinal telemetry for the HUD: an acceleration trace and the gear the
/// automatic box is in.
///
/// Pure Dart on purpose — the ring buffer, the shift marks and the hysteresis
/// are testable without a widget. The car only reports its signed speed; when
/// manual shifting lands it will write [gear] through the same surface instead
/// of letting [update] decide.
class DriveTelemetry {
  DriveTelemetry({
    required this.maxSpeed,
    this.gearCount = 6,
    double windowSeconds = 4,
    this.sampleRate = 20,
    this.accelScale = 320,
    this.brakeScale = 700,
  })  : assert(gearCount > 0),
        assert(sampleRate > 0),
        _capacity = math.max(8, (windowSeconds * sampleRate).round());

  /// Top speed of the car, in world px/s.
  final double maxSpeed;

  /// Number of forward gears.
  final int gearCount;

  /// Samples per second pushed into the graph.
  final int sampleRate;

  /// Full scale above and below the zero line, in px/s².
  ///
  /// The engine accelerates at ~260 px/s² while braking and impacts reach
  /// ~700, so the graph gives the negative side more room.
  final double accelScale;
  final double brakeScale;

  /// How many samples the graph keeps.
  final int _capacity;

  final ListQueue<double> _samples = ListQueue<double>();
  final ListQueue<bool> _shiftAt = ListQueue<bool>();

  /// Acceleration trace, oldest first, in px/s².
  List<double> get samples => _samples.toList(growable: false);

  /// `true` marks the sample where a gear change happened.
  List<bool> get shiftMarks => _shiftAt.toList(growable: false);

  /// Smoothed longitudinal acceleration, in px/s².
  double acceleration = 0;

  /// Current forward gear, `1..gearCount`.
  int gear = 1;

  /// Whether the car is reversing (the HUD shows `R` instead of a gear).
  bool reverse = false;

  /// Seconds since the last gear change, for the HUD flash.
  double sinceShift = 0;

  /// How many gear changes happened this session.
  int shiftCount = 0;

  double _lastSpeed = 0;
  double _sampleClock = 0;
  bool _shiftPending = false;

  /// Top speed of [gear], in px/s.
  ///
  /// Progressive spacing: first gear is short, top gear holds the whole top
  /// end. The exponent is a feel constant, not a real gearbox ratio.
  double topOf(int gear) =>
      maxSpeed * math.pow(gear / gearCount, 1.25).toDouble();

  /// Feeds one frame of signed speed (px/s). [dt] is in seconds.
  void update(double dt, double speed) {
    if (dt <= 0) return;

    final raw = (speed - _lastSpeed) / dt;
    _lastSpeed = speed;
    // Exponential smoothing: per-frame deltas are too spiky to read.
    acceleration +=
        (raw.clamp(-1200.0, 1200.0) - acceleration) * (1 - math.exp(-12 * dt));
    sinceShift += dt;

    _shiftGear(speed.abs());

    final isReverse = speed < -1;
    if (isReverse != reverse) {
      reverse = isReverse;
      _shiftPending = true;
    }

    _sampleClock += dt;
    final period = 1 / sampleRate;
    while (_sampleClock >= period) {
      _sampleClock -= period;
      _push(acceleration, _shiftPending);
      _shiftPending = false;
    }
  }

  void reset() {
    _samples.clear();
    _shiftAt.clear();
    acceleration = 0;
    gear = 1;
    reverse = false;
    sinceShift = 0;
    shiftCount = 0;
    _lastSpeed = 0;
    _sampleClock = 0;
    _shiftPending = false;
  }

  /// Where [value] sits on the graph: `0` at the bottom, `1` at the top.
  ///
  /// The zero line is not centred — there is more room below it because
  /// braking and impacts are much stronger than the engine's acceleration.
  double fraction(double value) {
    final v = value.clamp(-brakeScale, accelScale);
    final zero = brakeScale / (brakeScale + accelScale);
    return v >= 0
        ? zero + (1 - zero) * (v / accelScale)
        : zero * (1 + v / brakeScale);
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
      _shiftPending = true;
    }
  }

  void _push(double value, bool shifted) {
    _samples.addLast(value);
    _shiftAt.addLast(shifted);
    while (_samples.length > _capacity) {
      _samples.removeFirst();
      _shiftAt.removeFirst();
    }
  }
}
