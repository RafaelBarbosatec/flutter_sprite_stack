import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../race_entry.dart';
import '../race_state.dart';
import '../track/track.dart';
import '../track/upcoming_corner.dart';
import 'minimap.dart';

/// The in-race overlay, split across the edges of the screen instead of stacked
/// in one tall column.
///
/// Where everything lives, and why:
///
/// * **top centre** — position, lap and race time: the numbers you glance at
///   without moving your eyes off the road;
/// * **top right** — the running order, small enough to read in one look;
/// * **bottom centre** — speed, gear and the rev counter, in the gap
///   between the steering pad and the pedals, so it never sits under a thumb;
/// * **bottom left** — the keyboard legend, desktop only.
///
/// Nothing is drawn in the middle of the screen: the camera follows the player
/// car there, and the HUD is translucent on top of the track, not opaque.
class RaceHud extends StatelessWidget {
  const RaceHud({
    super.key,
    required this.race,
    required this.track,
    this.showShortcutHint = true,
  });

  final RaceState race;

  /// The circuit being driven: the corner sign reads its curvature.
  final Track track;

  /// Desktop shows the key legend; on touch it would sit under the steering
  /// buttons.
  final bool showShortcutHint;

  @override
  Widget build(BuildContext context) {
    // A 568 px landscape phone (the smallest thing still in use) leaves ~190 px
    // between the steering pad and the pedals. The dash shrinks to fit instead
    // of sliding under a thumb.
    final compact = MediaQuery.sizeOf(context).width < 700;

    return Stack(
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _RacePill(race: race),
            ),
          ),
        ),
        Align(
          alignment: Alignment.topLeft,
          child: SafeArea(
            bottom: false,
            child: Padding(
              // Below the back / touch buttons, which own the top-left corner.
              padding: const EdgeInsets.only(top: 64, left: 8),
              child: _CornerSign(race: race, track: track),
            ),
          ),
        ),
        Align(
          alignment: Alignment.topRight,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.only(top: 6, right: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  MiniMap(race: race, track: track),
                  if (race.entries.length > 1) ...[
                    const SizedBox(height: 6),
                    _Standings(race: race),
                  ],
                ],
              ),
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _Dash(race: race, compact: compact),
            ),
          ),
        ),
        if (showShortcutHint)
          Align(
            alignment: Alignment.bottomLeft,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10, left: 10),
                child: const _ShortcutHint(),
              ),
            ),
          ),
      ],
    );
  }
}

/// Black glass every panel shares. Kept translucent on purpose: the circuit has
/// to stay readable through the HUD.
BoxDecoration _panel({double radius = 10, double alpha = 0.40}) =>
    BoxDecoration(
      color: Colors.black.withValues(alpha: alpha),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
    );

const TextStyle _tabular = TextStyle(
  fontFeatures: [FontFeature.tabularFigures()],
);

/// `1:23.456`, or a placeholder before the clock starts.
String _fmt(double? seconds) {
  if (seconds == null) return '--:--.---';
  final m = seconds ~/ 60;
  final s = seconds - m * 60;
  return '${m.toString().padLeft(2, '0')}:'
      '${s.toStringAsFixed(3).padLeft(6, '0')}';
}

/// The next corner: which way, how tight and how far away.
///
/// It appears above the left thumb, under the back button, only while a corner
/// is within [Track.nextCorner]'s lookahead — the rest of the lap the sign is
/// simply absent. Direction and tightness come from the centreline's own
/// curvature, so the sign can never disagree with the track the bots brake
/// for.
class _CornerSign extends StatelessWidget {
  const _CornerSign({required this.race, required this.track});

  final RaceState race;
  final Track track;

  static const _labels = <CornerTightness, String>{
    CornerTightness.tight: 'FECHADA',
    CornerTightness.medium: 'MÉDIA',
    CornerTightness.open: 'ABERTA',
  };

  static const _tones = <CornerTightness, Color>{
    CornerTightness.tight: Color(0xFFFF6B5E),
    CornerTightness.medium: Color(0xFFFFC24B),
    CornerTightness.open: Color(0xFF8FE3A0),
  };

  static IconData _icon(UpcomingCorner corner) {
    final right = corner.isRight;
    switch (corner.tightness) {
      case CornerTightness.tight:
        return right ? Icons.turn_sharp_right : Icons.turn_sharp_left;
      case CornerTightness.medium:
        return right ? Icons.turn_right : Icons.turn_left;
      case CornerTightness.open:
        return right ? Icons.turn_slight_right : Icons.turn_slight_left;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: race,
      builder: (context, _) {
        final entry = race.playerEntry;
        if (entry == null) return const SizedBox.shrink();

        final s = (track.startS + entry.progress) % track.length;
        final corner = track.nextCorner(s);
        if (corner == null) return const SizedBox.shrink();

        final tone = _tones[corner.tightness]!;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: _panel(radius: 12, alpha: 0.42),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_icon(corner), size: 26, color: tone),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _labels[corner.tightness]!,
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                      color: tone,
                    ),
                  ),
                  Text(
                    '${corner.distanceMetres.round()} m',
                    style: _tabular.copyWith(
                      fontSize: 15,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Position + lap + race time, with the last and best lap underneath.
class _RacePill extends StatelessWidget {
  const _RacePill({required this.race});

  final RaceState race;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: race,
      builder: (context, _) {
        final entry = race.playerEntry;
        final position = entry == null ? null : race.positionOf(entry);
        final lap = race.lap == 0
            ? '–'
            : '${math.min(race.lap, race.totalLaps)}/${race.totalLaps}';

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: _panel(radius: 999, alpha: 0.42),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (position != null) ...[
                    Text(
                      'P$position',
                      style: _tabular.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: _positionColor(position),
                      ),
                    ),
                    const _PillDivider(),
                  ],
                  Text(
                    'LAP $lap',
                    style: _tabular.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const _PillDivider(),
                  Text(
                    _fmt(race.started ? race.elapsed : null),
                    style: _tabular.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'LAST ${_fmt(race.lastLap)}',
                    style: _tabular.copyWith(
                      fontSize: 9,
                      letterSpacing: 0.4,
                      color: Colors.white60,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'BEST ${_fmt(race.bestLap)}',
                    style: _tabular.copyWith(
                      fontSize: 9,
                      letterSpacing: 0.4,
                      color: const Color(0xFFFFD54F).withValues(alpha: 0.9),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  static Color _positionColor(int position) {
    switch (position) {
      case 1:
        return const Color(0xFFFFD54F);
      case 2:
        return const Color(0xFFD7DEE8);
      case 3:
        return const Color(0xFFE0A06A);
      default:
        return Colors.white70;
    }
  }
}

class _PillDivider extends StatelessWidget {
  const _PillDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 12,
      margin: const EdgeInsets.symmetric(horizontal: 9),
      color: Colors.white.withValues(alpha: 0.18),
    );
  }
}

/// The running order. One row per car: position, livery dot, name.
class _Standings extends StatelessWidget {
  const _Standings({required this.race});

  final RaceState race;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: race,
      builder: (context, _) {
        final standings = race.standings;
        return Container(
          width: 148,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: _panel(alpha: 0.36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'RANKING',
                style: TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.4,
                  color: Colors.white.withValues(alpha: 0.45),
                ),
              ),
              const SizedBox(height: 4),
              for (final entry in standings)
                _row(entry, standings.indexOf(entry)),
            ],
          ),
        );
      },
    );
  }

  Widget _row(RaceEntry entry, int index) {
    final player = entry.isPlayer;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        children: [
          SizedBox(
            width: 12,
            child: Text(
              '${index + 1}',
              style: _tabular.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Colors.white54,
              ),
            ),
          ),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: entry.color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.15,
                color: player ? const Color(0xFFFFD54F) : Colors.white70,
                fontWeight: player ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Speed, gear and the rev counter, in one short strip.
class _Dash extends StatelessWidget {
  const _Dash({required this.race, this.compact = false});

  final RaceState race;

  /// Smaller speed, rev counter and paddings on a narrow screen.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: race,
      builder: (context, _) {
        final telemetry = race.telemetry;
        final flash = (telemetry.sinceShift / 0.5).clamp(0.0, 1.0);
        final gearColor = Color.lerp(
          const Color(0xFFFFC24B),
          Colors.white,
          flash,
        )!;

        // Room for three tabular digits, always. The panel is sized by its
        // content, so without this the whole dash jumped 2 -> 3 digits at
        // 100 km/h (and shivered around it on every tick).
        final speedFontSize = compact ? 20.0 : 24.0;
        final speedWidth =
            MediaQuery.textScalerOf(context).scale(speedFontSize) * 1.9;

        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 12,
            vertical: compact ? 4 : 5,
          ),
          decoration: _panel(alpha: 0.40),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(
                    width: speedWidth,
                    child: Text(
                      '${race.speedKmh.round()}',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      softWrap: false,
                      style: _tabular.copyWith(
                        fontSize: speedFontSize,
                        height: 1,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Text(
                    'KM/H',
                    style: TextStyle(
                      fontSize: 8,
                      height: 1.2,
                      letterSpacing: 1.2,
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ),
              Container(
                width: 1,
                height: compact ? 26 : 32,
                margin: EdgeInsets.symmetric(horizontal: compact ? 7 : 10),
                color: Colors.white.withValues(alpha: 0.14),
              ),
              SizedBox(
                width: compact ? 52 : 72,
                height: 12,
                child: RepaintBoundary(
                  child: CustomPaint(painter: _RevPainter(rpm: telemetry.rpm)),
                ),
              ),
              SizedBox(width: compact ? 8 : 10),
              SizedBox(
                width: compact ? 18 : 20,
                child: Text(
                  telemetry.reverse ? 'R' : '${telemetry.gear}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: gearColor,
                    fontSize: compact ? 18 : 22,
                    height: 1,
                    fontWeight: FontWeight.w900,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The rev counter: a strip of little blocks, like the LED bar of an old
/// dash, green at idle and red at the redline.
///
/// It is not a history: the blocks that are lit are the engine speed the
/// driver reads to decide when to change gear. [rpm] is a fraction of the
/// redline, `0..1`; the HUD is rebuilt at 10 Hz, so `shouldRepaint` can simply
/// return true.
class _RevPainter extends CustomPainter {
  _RevPainter({required this.rpm});

  final double rpm;

  /// Blocks in the strip. Twelve reads as a segmented display at 72 px wide
  /// and is still countable in the compact 52 px one.
  static const int _blocks = 12;

  /// Gap between blocks, in logical pixels.
  static const double _gap = 2;

  static const Color _low = Color(0xFF3ED66B);
  static const Color _mid = Color(0xFFE8D93C);
  static const Color _high = Color(0xFFFF3B30);

  /// The strip's colours never change, so they are resolved once instead of
  /// allocating a Paint per block on every HUD tick.
  static final List<Color> _lit = [
    for (var i = 0; i < _blocks; i++) _colorAt(i / (_blocks - 1)),
  ];
  static final List<Color> _dim = [
    for (final color in _lit) color.withValues(alpha: 0.16),
  ];
  static final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final blockWidth = (w - _gap * (_blocks - 1)) / _blocks;
    if (blockWidth <= 0) return;

    // Rounded, so fractions of the strip land on a block boundary instead of
    // flickering between two.
    final lit = (rpm.clamp(0.0, 1.0) * _blocks).round();

    for (var i = 0; i < _blocks; i++) {
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(i * (blockWidth + _gap), 0, blockWidth, h),
        const Radius.circular(1.5),
      );
      canvas.drawRRect(rect, _paint..color = i < lit ? _lit[i] : _dim[i]);
    }
  }

  /// Green through amber to red along the strip.
  static Color _colorAt(double t) {
    if (t < 0.55) return Color.lerp(_low, _mid, t / 0.55)!;
    return Color.lerp(_mid, _high, (t - 0.55) / 0.45)!;
  }

  @override
  bool shouldRepaint(covariant _RevPainter oldDelegate) => true;
}

/// Keyboard legend, desktop only.
class _ShortcutHint extends StatelessWidget {
  const _ShortcutHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: _panel(alpha: 0.30),
      child: Text(
        'W/↑ gas · S/↓ brake · A D / ← → steer · Space handbrake',
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.62),
          fontSize: 11,
        ),
      ),
    );
  }
}
