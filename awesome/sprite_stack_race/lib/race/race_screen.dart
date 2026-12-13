import 'package:bonfire/bonfire.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'bot_controller.dart';
import 'f1_car.dart';
import 'helicopter.dart';
import 'race_state.dart';
import 'car_spec.dart';
import 'scenery.dart';
import 'skid_marks.dart';
import 'telemetry.dart';
import 'touch_controls.dart';
import 'track.dart';
import 'track_ground.dart';
import 'track_tileset.dart';

/// The race itself: a Bonfire game with the sprite-stacked car around
/// Interlagos.
class RaceScreen extends StatefulWidget {
  const RaceScreen({super.key, this.car = CarSpec.f1});

  /// The car the player picked in the garage.
  final CarSpec car;

  @override
  State<RaceScreen> createState() => _RaceScreenState();
}

class _RaceScreenState extends State<RaceScreen> {
  final Track _track = Track();
  late final RaceState _race = RaceState(maxSpeed: widget.car.maxSpeed);
  final DriveInput _input = DriveInput();
  late final SkidMarks _skids = SkidMarks(_track);
  Widget? _game;
  bool _ready = false;
  Object? _error;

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

  /// Grid slot [index] for a bot: a few car lengths behind the line and off to
  /// one side, so the two of them do not spawn on top of each other.
  Vector2 _gridSlot(int index) {
    final s = -70.0 * (index + 1);
    final point = _track.pointAt(s);
    final tangent = _track.tangentAtS(s);
    final side = index.isEven ? -1.0 : 1.0;
    return point + Vector2(-tangent.y, tangent.x) * (18 * side);
  }

  Widget _buildGame() {
    final car = F1Car(
      spec: widget.car,
      center: _track.startPosition,
      heading: _track.startHeading,
      track: _track,
      race: _race,
      touch: _input,
      skids: _skids,
      onError: _onLoadError,
    );

    // Two opponents, taken from the garage roster minus the player's car. One
    // is quicker and holds the inside line, the other is a rolling chicane.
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
        heading: _track.startHeading,
        track: _track,
        race: _race,
        controller: BotController(
          track: _track,
          maxSpeed: spec.maxSpeed,
          skill: i == 0 ? 0.85 : 0.68,
          lane: i == 0 ? -14 : 14,
        ),
        isPlayer: false,
        buckets: 24,
        onError: _onLoadError,
      )..entry.color =
          i == 0 ? const Color(0xFF8FD8FF) : const Color(0xFFFFC46B);
      bots.add(bot);
    }

    return BonfireWidget(
      map: TrackTileset(_track).buildWorldMap(),
      player: car,
      components: [
        TrackGround(_track),
        _skids,
        Scenery(track: _track, onError: _onLoadError),
        Helicopter(track: _track, onError: _onLoadError),
        ...bots,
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
      onReady: (_) => _oLoaded(),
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
                Text('LAP ${race.lap == 0 ? '-' : race.lap}', style: style),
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
