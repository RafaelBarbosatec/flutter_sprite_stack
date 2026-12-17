import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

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
class MiniMap extends StatefulWidget {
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
  State<MiniMap> createState() => _MiniMapState();
}

class _MiniMapState extends State<MiniMap> {
  /// How many vertices the outline keeps. The centreline has ~3,000 samples
  /// (one every 1.5 m); at 148 px wide, one point every ~20 samples draws the
  /// same circuit.
  static const int _outlinePoints = 180;

  /// The circuit outline already in the widget's own pixels. Built once per
  /// size; never stroked per frame.
  late Path _outline;
  late double _scale;
  late Offset _origin;

  /// The outline rasterised once, at device resolution. Each HUD tick then
  /// costs one image blit plus a circle per car — no path tessellation at all.
  ui.Image? _raster;
  bool _baking = false;
  double _dpr = 0;

  @override
  void initState() {
    super.initState();
    _rebuild();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (dpr != _dpr) {
      _dpr = dpr;
      unawaited(_bake());
    }
  }

  @override
  void didUpdateWidget(covariant MiniMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track != widget.track ||
        oldWidget.width != widget.width ||
        oldWidget.height != widget.height) {
      _rebuild();
      if (_dpr > 0) unawaited(_bake());
    }
  }

  @override
  void dispose() {
    _raster?.dispose();
    super.dispose();
  }

  void _rebuild() {
    final track = widget.track;
    if (track.worldWidth <= 0 || track.worldHeight <= 0) {
      _scale = 1;
      _origin = Offset.zero;
      _outline = Path();
      return;
    }

    const pad = 8.0;
    final scale = math.min(
      (widget.width - pad * 2) / track.worldWidth,
      (widget.height - pad * 2) / track.worldHeight,
    );
    final origin = Offset(
      (widget.width - track.worldWidth * scale) / 2,
      (widget.height - track.worldHeight * scale) / 2,
    );

    final points = track.centreline;
    final stride = math.max(1, points.length ~/ _outlinePoints);
    final path = Path();
    for (var i = 0; i < points.length; i += stride) {
      final x = origin.dx + points[i].x * scale;
      final y = origin.dy + points[i].y * scale;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();

    _scale = scale;
    _origin = origin;
    _outline = path;
  }

  /// Paints the outline once into a texture sized for the screen.
  Future<void> _bake() async {
    if (_baking) return;
    _baking = true;

    final dpr = _dpr;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(dpr);
    canvas.drawPath(_outline, _outlinePaint);
    final picture = recorder.endRecording();

    ui.Image image;
    try {
      image = await picture.toImage(
        (widget.width * dpr).ceil(),
        (widget.height * dpr).ceil(),
      );
    } catch (_) {
      // No raster available (a headless test surface, say): the painter keeps
      // drawing the path, which is still just 180 segments.
      picture.dispose();
      _baking = false;
      return;
    }
    picture.dispose();
    _baking = false;

    if (!mounted) {
      image.dispose();
      return;
    }
    final previous = _raster;
    setState(() => _raster = image);
    previous?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.race,
      builder: (context, _) => Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.36),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        clipBehavior: Clip.antiAlias,
        // Its own layer: the ten-a-second repaint of the dots stays inside the
        // map and does not dirty the rest of the HUD.
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _MiniMapPainter(
              outline: _outline,
              raster: _raster,
              scale: _scale,
              origin: _origin,
              entries: widget.race.entries,
            ),
          ),
        ),
      ),
    );
  }
}

final Paint _outlinePaint = Paint()
  ..style = PaintingStyle.stroke
  ..strokeJoin = StrokeJoin.round
  ..strokeCap = StrokeCap.round
  ..strokeWidth = 2.2
  ..color = Colors.white.withValues(alpha: 0.32);

class _MiniMapPainter extends CustomPainter {
  const _MiniMapPainter({
    required this.outline,
    required this.raster,
    required this.scale,
    required this.origin,
    required this.entries,
  });

  /// Fallback used only until the baked image is ready.
  final Path outline;

  final ui.Image? raster;
  final double scale;
  final Offset origin;
  final List<RaceEntry> entries;

  static final Paint _blit = Paint()..filterQuality = FilterQuality.low;
  static final Paint _dot = Paint();
  static final Paint _ring = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.4
    ..color = RaceColors.background;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final image = raster;
    if (image != null) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Offset.zero & size,
        _blit,
      );
    } else {
      canvas.drawPath(outline, _outlinePaint);
    }

    // Opponents first, the player on top so its dot is never hidden under one.
    for (final player in const [false, true]) {
      for (final entry in entries) {
        if (entry.isPlayer != player) continue;
        final p = Offset(
          origin.dx + entry.position.dx * scale,
          origin.dy + entry.position.dy * scale,
        );
        canvas.drawCircle(
          p,
          entry.isPlayer ? 3.2 : 2.6,
          _dot..color = entry.color,
        );
        if (entry.isPlayer) {
          canvas.drawCircle(p, 4.6, _ring);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MiniMapPainter oldDelegate) => true;
}
