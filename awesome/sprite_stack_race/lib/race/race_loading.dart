import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_theme.dart';
import 'track/track_layout.dart';

/// Dark loading screen shown while the Bonfire world boots.
///
/// The hero is the circuit itself: the painted centreline is traced from the
/// start line, the same route the game is about to drive, so the wait already
/// belongs to the track. The race screen fades this out over the first frames
/// instead of swapping widgets — see `RaceScreen`.
class RaceLoading extends StatefulWidget {
  const RaceLoading({
    super.key,
    required this.layout,
    required this.laps,
    this.onLapComplete,
  });

  final TrackLayout layout;
  final int laps;

  /// Called once, when the pen closes the first full lap of the circuit.
  ///
  /// The race holds the loading screen until this fires, so the animation is
  /// always seen from the start line to the finish line — even when the
  /// assets were already cached and the world is ready in a few milliseconds.
  final VoidCallback? onLapComplete;

  /// How long the pen takes to go around the circuit once.
  static const Duration lapDuration = Duration(milliseconds: 2600);

  @override
  State<RaceLoading> createState() => _RaceLoadingState();
}

class _RaceLoadingState extends State<RaceLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: RaceLoading.lapDuration,
  );

  bool _lapReported = false;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener(_onStatus);
    _controller.forward();
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;

    if (!_lapReported) {
      _lapReported = true;
      widget.onLapComplete?.call();
    }

    // Still loading: the pen goes around again instead of freezing.
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(-0.35, -0.7),
          radius: 1.25,
          colors: [Color(0xFF1D1116), RaceColors.background],
        ),
      ),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 420;
            final traceWidth = compact ? 200.0 : 250.0;

            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'PREPARANDO O GRID',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 2.4,
                        color: Colors.white54,
                      ),
                    ),
                    SizedBox(height: compact ? 6 : 16),
                    SizedBox(
                      width: traceWidth,
                      height: compact ? 112 : 148,
                      child: AnimatedBuilder(
                        animation: _controller,
                        builder: (context, _) => CustomPaint(
                          painter: _TrackTracePainter(
                            route: layout.route,
                            startIndex: layout.startIndex,
                            progress: _controller.value,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 8 : 16),
                    Text(
                      layout.name.toUpperCase(),
                      style: TextStyle(
                        fontSize: compact ? 22 : 28,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2.2,
                        height: 1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      layout.officialName,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white54,
                      ),
                    ),
                    SizedBox(height: compact ? 14 : 24),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text(
                          'CARREGANDO',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 2.6,
                            color: Colors.white70,
                          ),
                        ),
                        _Dots(animation: _controller),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _SweepBar(animation: _controller),
                    const SizedBox(height: 12),
                    Text(
                      '${widget.laps} VOLTAS  ·  ${layout.country.toUpperCase()}',
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.6,
                        color: Colors.white38,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Traces the circuit from the start/finish line, one lap per loop.
class _TrackTracePainter extends CustomPainter {
  const _TrackTracePainter({
    required this.route,
    required this.startIndex,
    required this.progress,
  });

  final List<(double, double)> route;
  final int startIndex;
  final double progress;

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

    // Start the path at the line so the pen leaves it, the way the lap starts.
    final start = startIndex.clamp(0, route.length - 1);
    final ordered = [
      for (var i = 0; i < route.length; i++) route[(start + i) % route.length],
    ];

    final path = Path()..moveTo(at(ordered.first).dx, at(ordered.first).dy);
    for (final point in ordered.skip(1)) {
      final o = at(point);
      path.lineTo(o.dx, o.dy);
    }
    path.close();

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.09),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = RaceColors.accent.withValues(alpha: 0.18),
    );

    final eased = Curves.easeInOutSine.transform(progress);
    final metrics = path.computeMetrics();

    for (final metric in metrics) {
      final length = metric.length * eased;
      if (length <= 0) continue;

      final trace = metric.extractPath(0, length);

      canvas.drawPath(
        trace,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = RaceColors.accent.withValues(alpha: 0.16),
      );
      canvas.drawPath(
        trace,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = RaceColors.accent,
      );

      final tip = metric.getTangentForOffset(length)?.position;
      if (tip != null) {
        canvas.drawCircle(
          tip,
          9,
          Paint()..color = RaceColors.accent.withValues(alpha: 0.22),
        );
        canvas.drawCircle(tip, 3, Paint()..color = Colors.white);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrackTracePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.route != route ||
      oldDelegate.startIndex != startIndex;
}

/// Three dots that breathe in sequence next to "CARREGANDO".
class _Dots extends StatelessWidget {
  const _Dots({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final phase = animation.value * 3;
        return Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 1),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.only(left: 3),
                  child: Opacity(
                    opacity: 0.15 +
                        0.85 *
                            (math.sin((phase - i / 3) * 2 * math.pi) + 1) /
                            2,
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: const BoxDecoration(
                        color: RaceColors.accent,
                        shape: BoxShape.circle,
                      ),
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

/// Thin indeterminate bar with a light sweep — the "still working" cue.
class _SweepBar extends StatelessWidget {
  const _SweepBar({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 190,
      height: 2,
      child: ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(2)),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const sweep = 56.0;
            return Stack(
              children: [
                const Positioned.fill(
                    child: ColoredBox(color: RaceColors.line)),
                AnimatedBuilder(
                  animation: animation,
                  builder: (context, _) {
                    return Positioned(
                      left: (constraints.maxWidth + sweep) * animation.value -
                          sweep,
                      top: 0,
                      bottom: 0,
                      width: sweep,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Color(0x00E10600),
                              RaceColors.accent,
                              Color(0x00E10600),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
