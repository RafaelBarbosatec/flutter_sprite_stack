import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import 'bot_controller.dart';
import 'f1_car.dart';
import 'helicopter.dart';
import 'race_entry.dart';
import 'race_state.dart';
import 'car_collision.dart';
import 'car_spec.dart';
import 'difficulty.dart';
import 'scenery.dart';
import 'skid_marks.dart';
import 'start_lights.dart';
import 'telemetry.dart';
import 'touch_controls.dart';
import 'track.dart';
import 'track_ground.dart';
import 'track_tileset.dart';

/// The race itself: a Bonfire game with the sprite-stacked car around
/// Interlagos.
class RaceScreen extends StatefulWidget {
  const RaceScreen({
    super.key,
    this.car = CarSpec.f1,
    this.laps = 3,
    this.difficulty = kBotDifficulty,
  });

  /// The car the player picked in the garage.
  final CarSpec car;

  /// How many laps the race is run over, picked on the home screen.
  final int laps;

  /// How hard the opponents are to beat. Defaults to [kBotDifficulty], the one
  /// constant to change; pass a [BotDifficulty] here to expose levels in the
  /// UI later without touching the race code.
  final BotDifficulty difficulty;

  @override
  State<RaceScreen> createState() => _RaceScreenState();
}

class _RaceScreenState extends State<RaceScreen> {
  final Track _track = Track();
  late final RaceState _race = RaceState(
    maxSpeed: widget.car.maxSpeed,
    totalLaps: widget.laps,
  );
  final DriveInput _input = DriveInput();
  late final SkidMarks _skids = SkidMarks(_track);

  /// Five red lights over the grid, then the race starts.
  final ValueNotifier<StartLightsStatus> _lightsStatus =
      ValueNotifier<StartLightsStatus>(
    const StartLightsStatus(StartLightsPhase.counting),
  );
  late final StartLights _startLights;
  Widget? _game;
  BonfireGameInterface? _bonfire;
  bool _ready = false;
  bool _resultShown = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _race.addListener(_onRaceChanged);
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
    final game = _game ??= _buildGame();

    return Scaffold(
      backgroundColor: const Color(0xFF3F8A41),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: game),
          if (_error != null)
            Center(child: Text('Failed to load assets: $_error')),
          if (_error == null && !_ready)
            Container(
              color: const Color(0xFF3F8A41),
              child: const Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }

  // A three-car grid behind the line. 4 px = 1 m, so 30 px rows are ~7.5 m
  // apart — close enough to see the car in front, like a real start.
  static const double _gridFirst = -42;
  static const double _gridGap = 30;
  static const double _gridSide = 22;

  double _gridS(int slot) => _track.startS + _gridFirst - slot * _gridGap;

  /// Grid slot [slot]: `0` is pole, closest to the line. Slots alternate sides
  /// of the centreline so no car spawns on top of another.
  Vector2 _gridSlot(int slot) {
    final s = _gridS(slot);
    final point = _track.pointAt(s);
    final tangent = _track.tangentAtS(s);
    final side = slot.isEven ? -1.0 : 1.0;
    return point + Vector2(-tangent.y, tangent.x) * (_gridSide * side);
  }

  double _gridHeading(int slot) {
    final tangent = _track.tangentAtS(_gridS(slot));
    return math.atan2(tangent.y, tangent.x);
  }

  Widget _buildGame() {
    // The player starts at the back of the grid: the two bots are right there
    // in front, and the first lap is the overtake.
    final car = F1Car(
      spec: widget.car,
      center: _gridSlot(2),
      heading: _gridHeading(2),
      track: _track,
      race: _race,
      touch: _input,
      skids: _skids,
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
        center: _gridSlot(i),
        heading: _gridHeading(i),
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
        // Assets are in: run the countdown, then drop the flag.
        _startLights.start();
      },
      backgroundColor: const Color(0xFF3F8A41),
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
                          game.overlays.setActive('controls', active: !show);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
        'hud': (context, game) => Positioned(
              top: 0,
              right: 0,
              child: SafeArea(child: _Hud(race: _race)),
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
                    MaterialPageRoute<void>(
                      builder: (_) => RaceScreen(
                        car: widget.car,
                        laps: widget.laps,
                        difficulty: widget.difficulty,
                      ),
                    ),
                  );
                },
                onBack: () => Navigator.of(context).maybePop(),
              ),
            ),
        'touch': (context, game) => Positioned.fill(
              child: TouchControls(input: _input),
            ),
        'controls': (context, game) => const Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: IgnorePointer(child: _Controls()),
            ),
      },
      initialActiveOverlays: [
        'topbar',
        'hud',
        'lights',
        _isTouch ? 'touch' : 'controls',
      ],
    );
  }
}

class _Hud extends StatelessWidget {
  const _Hud({required this.race});

  final RaceState race;

  static String _fmt(double? seconds) {
    if (seconds == null) return '--:--.---';
    final m = seconds ~/ 60;
    final s = seconds - m * 60;
    return '${m.toString().padLeft(2, '0')}:${s.toStringAsFixed(3).padLeft(6, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: Colors.white,
      fontFeatures: [FontFeature.tabularFigures()],
      fontSize: 14,
    );
    return Padding(
      padding: const EdgeInsets.all(12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: ListenableBuilder(
            listenable: race,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${race.speedKmh.round()} km/h',
                  style: style.copyWith(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  race.lap == 0
                      ? 'LAP -'
                      : 'LAP ${math.min(race.lap, race.totalLaps)}'
                          '/${race.totalLaps}',
                  style: style,
                ),
                Text('TIME ${_fmt(race.started ? race.currentLap : null)}',
                    style: style),
                Text('LAST ${_fmt(race.lastLap)}', style: style),
                Text('BEST ${_fmt(race.bestLap)}', style: style),
                if (race.entries.length > 1) ...[
                  const SizedBox(height: 8),
                  for (final entry in race.standings)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${race.positionOf(entry)}',
                            style: style.copyWith(
                              fontSize: 12,
                              color: Colors.white54,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: entry.color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            entry.name,
                            style: style.copyWith(
                              fontSize: 12,
                              color: entry.isPlayer
                                  ? const Color(0xFFFFD54F)
                                  : Colors.white70,
                              fontWeight: entry.isPlayer
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                const SizedBox(height: 8),
                Container(
                  width: 176,
                  height: 1,
                  color: Colors.white.withValues(alpha: 0.18),
                ),
                const SizedBox(height: 6),
                _TelemetryPanel(telemetry: race.telemetry),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TelemetryPanel extends StatelessWidget {
  const _TelemetryPanel({required this.telemetry});

  final DriveTelemetry telemetry;

  static const _label = TextStyle(
    color: Colors.white60,
    fontSize: 9,
    letterSpacing: 1.2,
    fontWeight: FontWeight.w600,
  );

  @override
  Widget build(BuildContext context) {
    // Amber right after a shift, fading back to white over half a second.
    final flash = (telemetry.sinceShift / 0.5).clamp(0.0, 1.0);
    final gearColor = Color.lerp(
      const Color(0xFFFFC24B),
      Colors.white,
      flash,
    )!;

    return SizedBox(
      width: 176,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Text('ACCEL', style: _label),
              Spacer(),
              Text('GEAR', style: _label),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Expanded(
                child: RepaintBoundary(
                  child: SizedBox(
                    height: 42,
                    child: CustomPaint(
                      painter: _AccelPainter(telemetry: telemetry),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 28,
                child: Text(
                  telemetry.reverse ? 'R' : '${telemetry.gear}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: gearColor,
                    fontSize: 26,
                    height: 1,
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The acceleration trace and the gear-change marks.
///
/// Values above the zero line accelerate (green), below it brake (red); a thin
/// amber tick marks every sample where the gearbox changed gear. The panel is
/// rebuilt by the HUD at 10 Hz, so `shouldRepaint` can simply return true.
class _AccelPainter extends CustomPainter {
  _AccelPainter({required this.telemetry});

  final DriveTelemetry telemetry;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final zeroY = h * (1 - telemetry.fraction(0));
    canvas.drawLine(
      Offset(0, zeroY),
      Offset(w, zeroY),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.18)
        ..strokeWidth = 1,
    );

    final values = telemetry.samples;
    if (values.length >= 2) {
      final path = Path();
      for (var i = 0; i < values.length; i++) {
        final x = i / (values.length - 1) * w;
        final y = (1 - telemetry.fraction(values[i])) * h;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }

      Paint stroke(Color color) => Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeJoin = StrokeJoin.round
        ..color = color;

      final above = stroke(const Color(0xFF6BE38A));
      final below = stroke(const Color(0xFFFF6B5E));
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(0, 0, w, zeroY));
      canvas.drawPath(path, above);
      canvas.restore();
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(0, zeroY, w, h));
      canvas.drawPath(path, below);
      canvas.restore();
    }

    final marks = telemetry.shiftMarks;
    final tick = Paint()
      ..color = const Color(0xFFFFC24B).withValues(alpha: 0.5)
      ..strokeWidth = 1;
    for (var i = 0; i < marks.length && i < values.length; i++) {
      if (!marks[i]) continue;
      final x = values.length <= 1 ? 0.0 : i / (values.length - 1) * w;
      canvas.drawLine(Offset(x, 0), Offset(x, h), tick);
    }
  }

  @override
  bool shouldRepaint(covariant _AccelPainter oldDelegate) => true;
}

class _Controls extends StatelessWidget {
  const _Controls();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(
            'W/↑ accelerate · S/↓ brake & reverse · A D / ← → steer · '
            'Space handbrake',
            style: TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ),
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
              color: const Color(0xFF7CFF9B),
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
