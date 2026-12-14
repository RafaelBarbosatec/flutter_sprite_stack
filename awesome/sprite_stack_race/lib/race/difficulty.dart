/// How hard the two opponents are to beat.
///
/// A difficulty is the *whole* setup of the bots: how well each of them drives,
/// how much speed they are allowed to use and how hard the rubber band pulls
/// them back towards the player. Nothing here touches the player's car.
///
/// [normal] is exactly the tuning the game shipped with — 0.85 for the quick
/// bot, 0.68 for the slow one, full pace and the full rubber band. The other
/// presets are derived from it, so picking one cannot accidentally change how
/// the default race feels.
///
/// To make the race easier or harder **right now**, change [kBotDifficulty]:
///
/// ```dart
/// const BotDifficulty kBotDifficulty = BotDifficulty.relaxed;
/// ```
///
/// To let the player choose later (a level picker on the home screen), pass it
/// through:
///
/// ```dart
/// RaceScreen(car: car, laps: laps, difficulty: BotDifficulty.hard)
/// ```
///
/// Adding a level is one entry in this enum: `skill` is the only number that
/// really matters, `pace` scales the whole lap and `rubberBand` scales how much
/// a bot that fell behind is allowed to catch up.
enum BotDifficulty {
  /// Backmarkers. They brake early, leave the door open and do not chase you
  /// down the straights.
  relaxed(
    label: 'Fácil',
    quickSkill: 0.60,
    slowSkill: 0.45,
    pace: 0.90,
    rubberBand: 0.5,
  ),

  /// The default: a real fight for the win, tuned by feel.
  normal(
    label: 'Normal',
    quickSkill: 0.85,
    slowSkill: 0.68,
    pace: 1,
    rubberBand: 1,
  ),

  /// No mistakes and no mercy. They carry full speed and lean on the tyres.
  hard(
    label: 'Difícil',
    quickSkill: 0.95,
    slowSkill: 0.82,
    pace: 1,
    rubberBand: 1,
  );

  const BotDifficulty({
    required this.label,
    required this.quickSkill,
    required this.slowSkill,
    required this.pace,
    required this.rubberBand,
  });

  /// Shown in the UI when the difficulty becomes a picker.
  final String label;

  /// `BotController.skill` of the faster opponent (the one on pole).
  final double quickSkill;

  /// `BotController.skill` of the slower opponent.
  final double slowSkill;

  /// Multiplier on the opponents' whole corner-speed profile. `1` is the car's
  /// real limit; below `1` they also brake earlier. Never above `1`: a bot
  /// cannot out-brake its own tyres.
  final double pace;

  /// Multiplier on the rubber band. `0` turns catch-up off entirely, `1` is the
  /// standard ±12/15% window.
  final double rubberBand;

  /// Difficulty used when none is given.
  static const BotDifficulty fallback = normal;
}

/// The difficulty the game ships with.
///
/// This is the one knob to turn: change it, hot reload, and every race uses the
/// new preset. Keep it on [BotDifficulty.normal] to preserve the current feel.
const BotDifficulty kBotDifficulty = BotDifficulty.normal;
