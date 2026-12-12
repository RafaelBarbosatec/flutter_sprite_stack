import 'package:flutter/foundation.dart';

import 'telemetry.dart';

/// Shared state between the game world and the Flutter HUD.
class RaceState extends ChangeNotifier {
  RaceState({double maxSpeed = 480})
      : telemetry = DriveTelemetry(maxSpeed: maxSpeed);

  /// Acceleration trace and gearbox, painted by the HUD.
  final DriveTelemetry telemetry;

  double speedKmh = 0;
  int lap = 0;
  double currentLap = 0;
  double? lastLap;
  double? bestLap;
  bool started = false;

  double _sinceNotify = 0;

  /// [signedSpeedPx] is the car's velocity along its heading, in world px/s:
  /// negative in reverse. It feeds the acceleration trace and the gearbox.
  void tick(double dt, double speedKmh, {double signedSpeedPx = 0}) {
    this.speedKmh = speedKmh;
    telemetry.update(dt, signedSpeedPx);
    if (started) currentLap += dt;
    _sinceNotify += dt;
    if (_sinceNotify >= 0.1) {
      _sinceNotify = 0;
      notifyListeners();
    }
  }

  void startRace() {
    started = true;
    lap = 1;
    currentLap = 0;
    notifyListeners();
  }

  void completeLap() {
    lastLap = currentLap;
    if (bestLap == null || currentLap < bestLap!) bestLap = currentLap;
    currentLap = 0;
    lap++;
    notifyListeners();
  }
}
