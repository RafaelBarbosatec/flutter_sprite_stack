import 'package:bonfire/bonfire.dart';

/// What a car asks its driver once per frame.
///
/// The car owns the physics; the controller only says how hard to push and how
/// far to turn. The player's controller is the keyboard and the on-screen
/// pedals (handled inside `F1Car`); a bot implements the same three numbers
/// from the track geometry, so both cars share one handling model.
abstract class CarController {
  /// Called before the physics step with the car's current pose.
  ///
  /// [speed] is signed: negative while reversing.
  ///
  /// [traffic] holds the world position of every other car on the track, so a
  /// bot can go around one instead of driving into it. The player's driving
  /// (keyboard, touch) ignores it.
  void update({
    required Vector2 position,
    required double heading,
    required double speed,
    required double dt,
    List<Vector2> traffic = const [],
  });

  /// `1` is full throttle, `-1` is full brake (or reverse when stopped).
  double get throttle;

  /// `-1` is full left, `1` is full right.
  double get steer;

  /// Whether the handbrake is pulled this frame.
  bool get handbrake;
}
