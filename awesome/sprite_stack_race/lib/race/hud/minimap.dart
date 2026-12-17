import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app_theme.dart';
import '../race_entry.dart';
import '../race_state.dart';
import '../track/track.dart';

/// A small map of the circuit for the corner of the HUD: the track outline and
/// one dot per car, so it is obvious where on the lap you are and where the
/// opponents are.
///
/// It reads the same [RaceState] the rest of the HUD listens to, which ticks
/// ten times a second, so the dots move without adding a single listener to
/// the game loop.
class MiniMap extends StatelessWidget {
  const MiniMap({
    super.key,
    required this.race,
    required this.track,
    this.width = 148,
    this.height = 96,
  });

  final RaceState race;
  final Track track;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: race,
      builder: (context, _) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.36),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        clipBehavior: Clip.antiAlias,
        child: CustomPaint(
          painter: _MiniMapPainter(track: track, entries: race.entries),
        ),
      ),
    );
  }
}

class _MiniMapPainter extends CustomPainter {
  const _MiniMapPainter({required this.track, required this.entries});

  final Track track;
  final List<RaceEntry> entries;

  static final Paint _trackPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..color = Colors.white.withValues(alpha: 0.32);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || track.worldWidth <= 0 || track.worldHeight <= 0) {
      return;
    }

    const pad = 8.0;
    final scale = math.min(
      (size.width - pad * 2) / track.worldWidth,
      (size.height - pad * 2) / track.worldHeight,
    );
    if (scale <= 0) return;

    final dx = (size.width - track.worldWidth * scale) / 2;
    final dy = (size.height - track.worldHeight * scale) / 2;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale);
    canvas.drawPath(track.centrePath, _trackPaint..strokeWidth = 2.2 / scale);
    canvas.restore();

    // Opponents first, the player on top so its dot is never hidden under one.
    for (final player in const [false, true]) {
      for (final entry in entries) {
        if (entry.isPlayer != player) continue;
        final p = Offset(
          dx + entry.position.dx * scale,
          dy + entry.position.dy * scale,
        );
        canvas.drawCircle(
          p,
          entry.isPlayer ? 3.2 : 2.6,
          Paint()..color = entry.color,
        );
        if (entry.isPlayer) {
          canvas.drawCircle(
            p,
            4.6,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..color = RaceColors.background,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MiniMapPainter oldDelegate) => true;
}
