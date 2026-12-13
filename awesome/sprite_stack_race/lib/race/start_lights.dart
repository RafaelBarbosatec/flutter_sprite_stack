import 'package:bonfire/bonfire.dart';
import 'package:flutter/foundation.dart';

/// Where the start lights are in the sequence.
enum StartLightsPhase {
  /// Counting down: [StartLightsStatus.lit] lights are red.
  counting,

  /// All lights out — the race is on.
  go,

  /// The gantry has been removed from the screen.
  off,
}

/// What the start-light overlay should draw right now.
@immutable
class StartLightsStatus {
  const StartLightsStatus(this.phase, [this.lit = 0]);

  final StartLightsPhase phase;

  /// Red lights currently on, `0..StartLights.lightCount`.
  final int lit;

  @override
  String toString() => 'StartLightsStatus($phase, lit: $lit)';
}

/// The five red lights over the grid.
///
/// Runs inside the Bonfire loop instead of on a `Timer`, so the sequence
/// pauses with the game, is driven by the frame clock in tests, and cannot
/// outlive the screen.
///
/// The countdown only starts when [start] is called — the race screen does it
/// when the game reports ready, so the lights do not burn down while the cars
/// are still loading.
class StartLights extends GameComponent {
  StartLights({required this.status, required this.onGo});

  /// Drawn by the HUD overlay.
  final ValueNotifier<StartLightsStatus> status;

  /// Called once, when the lights go out.
  final VoidCallback onGo;

  /// Five lights, like a Formula 1 gantry.
  static const int lightCount = 5;

  /// Seconds between one light and the next.
  static const double lightInterval = 0.6;

  /// How long all five stay red before they go out.
  static const double holdAfterAll = 1.2;

  /// How long the "GO" stays on screen after the lights go out.
  static const double goHold = 0.9;

  double _clock = 0;
  int _lit = 0;
  bool _running = false;
  bool _gone = false;
  bool _finished = false;

  /// Whether the sequence has run to the end.
  bool get finished => _finished;

  /// Starts the countdown (idempotent, so `onReady` firing twice is harmless).
  void start() {
    if (_running || _finished) return;
    _running = true;
  }

  @override
  void update(double dt) {
    if (!_running || _finished) return;
    _clock += dt;

    if (_gone) {
      if (_clock >= _goAt + goHold) {
        _finished = true;
        status.value = const StartLightsStatus(StartLightsPhase.off);
      }
      return;
    }

    final lit = (_clock / lightInterval).floor().clamp(0, lightCount);
    if (lit != _lit) {
      _lit = lit;
      status.value = StartLightsStatus(StartLightsPhase.counting, lit);
    }

    if (_clock >= _goAt) {
      _gone = true;
      status.value = const StartLightsStatus(StartLightsPhase.go);
      onGo();
    }
  }

  /// Time all five lights have been red and the gantry goes dark.
  double get _goAt => lightCount * lightInterval + holdAfterAll;
}
