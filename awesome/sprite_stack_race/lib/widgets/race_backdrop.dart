import 'package:flutter/material.dart';

import '../app_theme.dart';

/// Warm corner glow plus faint diagonal speed lines.
///
/// Shared by every menu screen so the flow reads as one place: the home
/// poster, the garage and the track picker all sit on the same dark surface.
class RaceBackdrop extends StatelessWidget {
  const RaceBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.55, -0.75),
          radius: 1.3,
          colors: [Color(0xFF1C1116), RaceColors.background],
        ),
      ),
      child: CustomPaint(painter: _SpeedLinesPainter()),
    );
  }
}

/// Small vertical bar plus wide-tracked uppercase label.
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 4,
          height: 16,
          decoration: const BoxDecoration(
            color: RaceColors.accent,
            borderRadius: BorderRadius.all(Radius.circular(2)),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          text,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 2.2,
            color: Colors.white54,
          ),
        ),
      ],
    );
  }
}

class _SpeedLinesPainter extends CustomPainter {
  const _SpeedLinesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final glowCentre = Offset(size.width * 0.82, size.height * 0.1);
    final glowRadius = size.width * 0.55;
    canvas.drawCircle(
      glowCentre,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            RaceColors.accent.withValues(alpha: 0.16),
            RaceColors.accent.withValues(alpha: 0.0),
          ],
        ).createShader(
          Rect.fromCircle(center: glowCentre, radius: glowRadius),
        ),
    );

    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.025)
      ..strokeWidth = 1;
    const gap = 52.0;
    for (var x = -size.height; x < size.width; x += gap) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height * 0.55, 0),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpeedLinesPainter oldDelegate) => false;
}
