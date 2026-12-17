import 'package:bonfire/bonfire.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import 'car/bot_controller.dart';
import 'car/f1_car.dart';
import 'world/helicopter.dart';
import 'race_entry.dart';
import 'race_state.dart';
import 'car/car_collision.dart';
import '../garage/car_spec.dart';
import 'difficulty.dart';
import 'world/scenery.dart';
import 'fx/skid_marks.dart';
import 'fx/smoke.dart';
import 'start_lights.dart';
import 'hud/race_hud.dart';
import 'touch_controls.dart';
import 'race_loading.dart';
import 'track/interlagos.dart';
import 'track/starting_grid.dart';
import 'track/track.dart';
import 'track/track_ground.dart';
import 'track/track_layout.dart';
import 'track/track_tileset.dart';

/// The race itself: a Bonfire game with the sprite-stacked car around
/// Interlagos.
class RaceScreen extends StatefulWidget {
  const RaceScreen({
    super.key,
    this.car = CarSpec.f1,
    this.laps = 3,
    this.difficulty = kBotDifficulty,
    this.layout = interlagos,
  });

  /// The car the player picked in the garage.
  final CarSpec car;

  /// How many laps the race is run over, picked on the track screen.
  final int laps;

  /// The circuit to drive. Any [TrackLayout] works; nothing below knows the
  /// name of this one.
  final TrackLayout layout;

  /// How hard the opponents are to beat. Defaults to [kBotDifficulty], the one
  /// constant to change; pass a [BotDifficulty] here to expose levels in the
  /// UI later without touching the race code.
  final BotDifficulty difficulty;

  /// Fade-in route for the race.
  ///
  /// The loading screen is opaque and dark, so dissolving the setup screen
  /// into it feels like the lights going down instead of a hard cut.
  static Route<void> route({
    CarSpec car = CarSpec.f1,
    int laps = 3,
    BotDifficulty difficulty = kBotDifficulty,
    TrackLayout layout = interlagos,
  }) {
    return PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 240),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, __, ___) => RaceScreen(
        car: car,
        laps: laps,
        difficulty: difficulty,
        layout: layout,
      ),
      transitionsBuilder: (_, animation, __, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    );
  }

  @override
  State<RaceScreen> createState() => _RaceScreenState();
}

class _RaceScreenState extends State<RaceScreen> {
  late final Track _track = Track(layout: widget.layout);
  late final RaceState _race = RaceState(
    maxSpeed: widget.car.maxSpeed,
    totalLaps: widget.laps,
  );
  final DriveInput _input = DriveInput();
  late final SkidMarks _skids = SkidMarks(_track);

  /// Exhaust smoke is switched off for now: the pooled version is in place
  /// and tested, but it is parked until the look is worth its frame cost.
  /// Flip to `true` to bring it back — nothing else has to change.
  static const bool _showSmoke = false;

  late final SmokeTrail? _smoke = _showSmoke ? SmokeTrail(_track) : null;

  /// Five red lights over the grid, then the race starts.
  final ValueNotifier<StartLightsStatus> _lightsStatus =
      ValueNotifier<StartLightsStatus>(
    const StartLightsStatus(StartLightsPhase.counting),
  );
  late final StartLights _startLights;
  Widget? _game;
  BonfireGameInterface? _bonfire;
  bool _ready = false;
  bool _lapDone = false;
  bool _countdownStarted = false;
  bool _showLoading = true;
  bool _resultShown = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _race.addListener(_onRaceChanged);
    // Paint the loading screen first, then build the Bonfire world on the next
    // frame. Building it synchronously here would keep the first frame busy and
    // the player would only see the loading screen once it was already done.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _game = _buildGame());
    });
  }

  /// The race notifies ten times a second while it runs; this only acts once.
  void _onRaceChanged() {
    if (!_race.finished || _resultShown) return;
    _resultShown = true;
    _bonfire?.overlays.add('result');
  }

  bool get _isTouch =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  void _onLoadError(Object error) {
    if (mounted) setState(() => _error = error);
  }

  void _oLoaded() {
    if (mounted) setState(() => _ready = true);
    _startCountdown();
  }

  /// Called once by the loading screen, when the pen closes its first lap.
  void _onLapComplete() {
    if (!mounted) return;
    setState(() => _lapDone = true);
    _startCountdown();
  }

  /// The lights only run once the grid is visible: starting them on `onReady`
  /// would put the countdown behind the loading screen and the player would
  /// miss the start.
  void _startCountdown() {
    if (_countdownStarted || !_canReveal) return;
    _countdownStarted = true;
    _startLights.start();
  }

  /// The loading screen can go away only when both are true: the world is
  /// ready and the loading animation has completed one full lap of the
  /// circuit. Whichever is slower sets the pace — no cutting the pen short
  /// when the assets are cached, and no freezing if the load takes longer.
  bool get _canReveal => _ready && _lapDone;

  /// Runs when the loading screen has finished fading out over the game.
  void _onLoadingFaded() {
    if (!mounted || !_canReveal) return;
    setState(() => _showLoading = false);
  }

  @override
  void dispose() {
    _race.removeListener(_onRaceChanged);
    _lightsStatus.dispose();
    _race.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final game = _game;

    return Scaffold(
      // Dark until the game is actually on screen: the backdrop of the map is
      // grass-green, and flashing it under the fading loading screen reads as
      // a glitch.
      backgroundColor: RaceColors.background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (game != null) Positioned.fill(child: game),
          if (_error != null)
            Center(child: Text('Failed to load assets: $_error')),
          if (_error == null && _showLoading)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: _canReveal,
                child: AnimatedOpacity(
                  opacity: _canReveal ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 450),
                  curve: Curves.easeOut,
                  onEnd: _onLoadingFaded,
                  child: AnimatedScale(
                    scale: _canReveal ? 1.04 : 1.0,
                    duration: const Duration(milliseconds: 450),
                    curve: Curves.easeOut,
                    child: RaceLoading(
                      layout: widget.layout,
                      laps: widget.laps,
                      onLapComplete: _onLapComplete,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // A three-car grid behind the line, in the track's own direction of travel.
  static const StartingGrid _grid = StartingGrid();

  Widget _buildGame() {
    // The player starts at the back of the grid: the two bots are right there
    // in front, and the first lap is the overtake.
    final car = F1Car(
      spec: widget.car,
      center: _grid.slot(_track, 2),
      heading: _grid.heading(_track, 2),
      track: _track,
      race: _race,
      touch: _input,
      skids: _skids,
      smoke: _smoke,
      holdOnGrid: true,
      onError: _onLoadError,
    );

    // Two opponents, taken from the garage roster minus the player's car. One
    // is quicker and holds the inside line, the other is a rolling chicane.
    final difficulty = widget.difficulty;
    final opponents = CarSpec.roster
        .where((spec) => spec.id != widget.car.id)
        .take(2)
        .toList();
    final bots = <F1Car>[];
    for (var i = 0; i < opponents.length; i++) {
      final spec = opponents[i];
      final bot = F1Car(
        spec: spec,
        center: _grid.slot(_track, i),
        heading: _grid.heading(_track, i),
        track: _track,
        race: _race,
        controller: BotController(
          track: _track,
          spec: spec,
          skill: i == 0 ? difficulty.quickSkill : difficulty.slowSkill,
          lane: i == 0 ? -14 : 14,
          pace: difficulty.pace,
          rubberBand: difficulty.rubberBand,
        ),
        isPlayer: false,
        holdOnGrid: true,
        skids: _skids,
        smoke: _smoke,
        buckets: 24,
        onError: _onLoadError,
      )..entry.color =
          i == 0 ? const Color(0xFF8FD8FF) : const Color(0xFFFFC46B);
      bots.add(bot);
    }

    _startLights = StartLights(
      status: _lightsStatus,
      onGo: _race.startRace,
    );
    // Bonfire's blocking hitboxes are gone: this resolves car-to-car contact
    // by separating the cars and trading momentum instead of freezing both.
    final collisions = CarCollisions(bodies: [car, ...bots]);

    return BonfireWidget(
      map: TrackTileset(_track).buildWorldMap(),
      player: car,
      components: [
        TrackGround(_track),
        _skids,
        if (_smoke != null) _smoke!,
        Scenery(track: _track, onError: _onLoadError),
        Helicopter(track: _track, onError: _onLoadError),
        _startLights,
        ...bots,
        collisions,
      ],
      playerControllers: [
        Keyboard(
          config: KeyboardConfig(
            directionalKeys: [
              KeyboardDirectionalKeys.arrows(),
              KeyboardDirectionalKeys.wasd(),
            ],
          ),
        ),
      ],
      cameraConfig: CameraConfig(
        // Phones have a much narrower field of view than a desktop window, so
        // the same zoom feels claustrophobic: pull back there.
        zoom: _isTouch ? 1.35 : 2,
        // `speed` is how hard the follow lerps towards the car each second.
        // The default dead zone (16 px) plus a soft follow used to leave the
        // car ~76 world px ahead of the camera at top speed, which on a phone
        // put it near the bottom edge. This keeps it within a few dozen pixels
        // of the centre, so there is always road visible ahead.
        speed: _isTouch ? 24 : 14,
        moveOnlyMapArea: true,
      ),
      onReady: (game) {
        _bonfire = game;
        _oLoaded();
        // Assets are in. The countdown itself waits for the loading screen to
        // finish its lap — see [_startCountdown].
      },
      backgroundColor: widget.layout.palette.backdrop,
      overlayBuilderMap: {
        'topbar': (context, game) => Positioned(
              top: 0,
              left: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton.filledTonal(
                        tooltip: 'Back',
                        icon: const Icon(Icons.arrow_back),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: game.overlays.isActive('touch')
                            ? 'Hide touch controls'
                            : 'Show touch controls',
                        isSelected: game.overlays.isActive('touch'),
                        icon: const Icon(Icons.touch_app_outlined),
                        selectedIcon: const Icon(Icons.touch_app),
                        onPressed: () {
                          final show = !game.overlays.isActive('touch');
                          _input.reset();
                          game.overlays.setActive('touch', active: show);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
        'hud': (context, game) => Positioned.fill(
              child: IgnorePointer(
                child: RaceHud(
                  race: _race,
                  track: _track,
                  showShortcutHint: !_isTouch,
                ),
              ),
            ),
        'lights': (context, game) => Positioned.fill(
              child: IgnorePointer(
                child: Align(
                  alignment: const Alignment(0, -0.45),
                  child: ValueListenableBuilder<StartLightsStatus>(
                    valueListenable: _lightsStatus,
                    builder: (context, status, _) =>
                        _StartLights(status: status),
                  ),
                ),
              ),
            ),
        'result': (context, game) => Positioned.fill(
              child: _ResultOverlay(
                race: _race,
                onAgain: () {
                  Navigator.of(context).pushReplacement(
                    RaceScreen.route(
                      car: widget.car,
                      laps: widget.laps,
                      difficulty: widget.difficulty,
                      layout: widget.layout,
                    ),
                  );
                },
                onBack: () => Navigator.of(context).maybePop(),
              ),
            ),
        'touch': (context, game) => Positioned.fill(
              child: TouchControls(input: _input),
            ),
      },
      initialActiveOverlays: [
        'topbar',
        'hud',
        'lights',
        if (_isTouch) 'touch',
      ],
    );
  }
}

/// The five-light gantry, drawn over the grid while the countdown runs.
class _StartLights extends StatelessWidget {
  const _StartLights({required this.status});

  final StartLightsStatus status;

  @override
  Widget build(BuildContext context) {
    if (status.phase == StartLightsPhase.off) return const SizedBox.shrink();

    final go = status.phase == StartLightsPhase.go;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < StartLights.lightCount; i++)
                Container(
                  width: 20,
                  height: 20,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: go
                        ? const Color(0xFF3DDC63)
                        : i < status.lit
                            ? const Color(0xFFE53935)
                            : const Color(0xFF2B2B2B),
                  ),
                ),
            ],
          ),
        ),
        if (go) ...[
          const SizedBox(height: 10),
          Text(
            'GO!',
            style: TextStyle(
              color: const Color(0xFF3F8A41),
              fontSize: 32,
              fontWeight: FontWeight.w900,
              letterSpacing: 2,
              shadows: [
                Shadow(
                  color: Colors.black.withValues(alpha: 0.6),
                  blurRadius: 8,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Final classification: position, laps, best lap and total time.
class _ResultOverlay extends StatelessWidget {
  const _ResultOverlay({
    required this.race,
    required this.onAgain,
    required this.onBack,
  });

  final RaceState race;
  final VoidCallback onAgain;
  final VoidCallback onBack;

  static const TextStyle _small = TextStyle(
    fontSize: 12,
    color: Colors.white70,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static String _time(double? seconds) {
    if (seconds == null) return '—';
    final minutes = seconds ~/ 60;
    final rest = seconds - minutes * 60;
    return '$minutes:${rest.toStringAsFixed(3).padLeft(6, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final results = race.standings;
    final winnerTime = results.isEmpty ? null : results.first.finishTime;

    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.82),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: RaceColors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: RaceColors.line),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.sports_score,
                        size: 20,
                        color: RaceColors.accent,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'RESULTADO',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2,
                          ),
                        ),
                      ),
                      Text(
                        '${race.totalLaps} VOLTAS',
                        style: const TextStyle(
                          fontSize: 11,
                          letterSpacing: 1.2,
                          color: Colors.white38,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Row(
                    children: [
                      SizedBox(width: 22, child: Text('POS', style: _small)),
                      SizedBox(width: 16),
                      Expanded(child: Text('PILOTO', style: _small)),
                      SizedBox(
                        width: 54,
                        child: Text(
                          'VOLTAS',
                          textAlign: TextAlign.right,
                          style: _small,
                        ),
                      ),
                      SizedBox(width: 12),
                      SizedBox(
                        width: 74,
                        child: Text(
                          'MELHOR',
                          textAlign: TextAlign.right,
                          style: _small,
                        ),
                      ),
                      SizedBox(width: 12),
                      SizedBox(
                        width: 74,
                        child: Text(
                          'TOTAL',
                          textAlign: TextAlign.right,
                          style: _small,
                        ),
                      ),
                    ],
                  ),
                  Divider(color: Colors.white.withValues(alpha: 0.12)),
                  for (var i = 0; i < results.length; i++)
                    _row(i, results[i], winnerTime),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: onAgain,
                          icon: const Icon(Icons.replay, size: 18),
                          label: const Text('CORRER DE NOVO'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 46),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: onBack,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 46),
                          ),
                          child: const Text('VOLTAR'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(int index, RaceEntry entry, double? winnerTime) {
    final finish = entry.finishTime;
    final gap = finish != null && winnerTime != null && index > 0
        ? '+${(finish - winnerTime).toStringAsFixed(3)}'
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            child: Text(
              '${index + 1}',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: index == 0 ? RaceColors.accent : Colors.white54,
              ),
            ),
          ),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: entry.color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              entry.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: entry.isPlayer ? FontWeight.w800 : FontWeight.w500,
                color: entry.isPlayer ? const Color(0xFFFFD54F) : Colors.white,
              ),
            ),
          ),
          SizedBox(
            width: 54,
            child: Text(
              '${entry.laps}/${race.totalLaps}',
              textAlign: TextAlign.right,
              style: _small,
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 74,
            child: Text(
              _time(entry.bestLap),
              textAlign: TextAlign.right,
              style: _small,
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 74,
            child: Text(
              gap ?? _time(finish),
              textAlign: TextAlign.right,
              style: _small,
            ),
          ),
        ],
      ),
    );
  }
}
