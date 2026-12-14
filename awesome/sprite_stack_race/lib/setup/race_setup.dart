import 'package:flutter/foundation.dart';

import '../garage/car_spec.dart';
import '../race/track/track_layout.dart';

/// Everything the player picked before the lights go out.
///
/// The flow collects it one screen at a time — car, then circuit and laps —
/// and hands the finished bundle to the race.
@immutable
class RaceSetup {
  const RaceSetup({
    required this.car,
    required this.layout,
    required this.laps,
  });

  final CarSpec car;
  final TrackLayout layout;
  final int laps;
}
