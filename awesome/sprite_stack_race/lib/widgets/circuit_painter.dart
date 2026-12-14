import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_theme.dart';

/// The circuit outline, drawn from the layout's own route.
///
/// Scaling the real centreline gives every layout a correct card for free, and
/// the card can never drift from the track the game actually drives.
class CircuitPainter extends CustomPainter {
  const CircuitPainter(this.route, this.startIndex, {this.thickness = 5});

  final List<(double, double)> route;
  final int startIndex;

  /// Width of the muted under-stroke.
  final double thickness;

  @override
  void paint(Canvas canvas, Size size) {
    if (route.length < 2 || size.isEmpty) return;

    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = -double.infinity;
    var maxY = -double.infinity;
    for (final (x, y) in route) {
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }

    final spanX = math.max(maxX - minX, 1.0);
    final spanY = math.max(maxY - minY, 1.0);
    final scale = math.min(size.width / spanX, size.height / spanY) * 0.86;
    final offsetX = (size.width - spanX * scale) / 2 - minX * scale;
    final offsetY = (size.height - spanY * scale) / 2 - minY * scale;

    Offset at((double, double) point) =>
        Offset(offsetX + point.$1 * scale, offsetY + point.$2 * scale);

    final path = Path()..moveTo(at(route.first).dx, at(route.first).dy);
    for (final point in route.skip(1)) {
      final o = at(point);
      path.lineTo(o.dx, o.dy);
    }
    path.close();

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = RaceColors.line,
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = RaceColors.accent.withValues(alpha: 0.75),
    );

    // Start/finish marker.
    canvas.drawCircle(
      at(route[startIndex.clamp(0, route.length - 1)]),
      2.6,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant CircuitPainter oldDelegate) =>
      oldDelegate.route != route ||
      oldDelegate.startIndex != startIndex ||
      oldDelegate.thickness != thickness;
}
