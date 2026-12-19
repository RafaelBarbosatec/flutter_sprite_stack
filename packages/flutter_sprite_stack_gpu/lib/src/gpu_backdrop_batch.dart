import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'solid_quad_batch.dart';

/// Depth of the sky (and flat background) quad. The depth buffer is cleared to
/// `0` and the renderer tests `greaterEqual`, so the backdrop sits behind
/// everything without a separate pass.
const double kGpuSkyDepth = 0.0;

/// Depth of the painted ground cells.
const double kGpuGroundDepth = 0.004;

/// Depth of the ground grid lines, just above the cells.
const double kGpuGroundLineDepth = 0.006;

/// Lowest depth [GpuSceneBatch] gives a prop, so props always paint over the
/// backdrop.
const double kGpuPropDepthLow = 0.02;

/// Counters from one [GpuBackdropBatch.addBackdrop] call.
class GpuBackdropStats {
  const GpuBackdropStats({this.cells = 0, this.lines = 0, this.sky = false});

  /// Ground cells written.
  final int cells;

  /// Ground grid-line segments written.
  final int lines;

  /// Whether a sky gradient (or flat background) was written.
  final bool sky;

  @override
  String toString() => 'sky $sky, ground $cells cells, $lines lines';
}

/// Emits the backdrop of a core [SpriteStackScene] — the sky gradient (or the
/// flat background) and the ground grid (painted cells and lines) — into a
/// [SolidQuadBatch] for the GPU.
///
/// The geometry mirrors the core scene pass by pass: the sky band is anchored
/// to [SpriteStackScene.horizonY] (or `sky.horizonFraction`), the ground cells
/// take their colour from `colorAt`, then `texture` (mosaic), then `checker`,
/// then `fill`, are faded towards `fadeColor` by camera depth and clipped
/// against the near plane the same way, and the grid lines are clipped at the
/// near plane, projected, clipped to the viewport and extruded to
/// `strokeWidth` pixels. Every point goes through the scene's own
/// [SpriteStackScene.projectPoint], so the floor lands where the CPU scene
/// paints it.
///
/// Not supported yet: the perspective ground texture
/// ([SpriteStackGroundTextureMode.perspective]) and its single stretched quad —
/// cells are still drawn with the texture's mosaic colours, and the floor's
/// own fill/checker carries the rest.
class GpuBackdropBatch {
  const GpuBackdropBatch();

  /// Appends the backdrop of [scene] for a [size] viewport to [batch].
  ///
  /// Nothing is written when the scene has neither a sky, a background nor a
  /// ground, so the caller's clear colour shows through as before.
  GpuBackdropStats addBackdrop(
    SpriteStackScene scene,
    Size size,
    SolidQuadBatch batch,
  ) {
    if (size.width <= 0 || size.height <= 0) {
      return const GpuBackdropStats();
    }
    final sky = _addSky(scene, size, batch);
    final ground = _addGround(scene, size, batch);
    return GpuBackdropStats(
      cells: ground.$1,
      lines: ground.$2,
      sky: sky,
    );
  }

  /// Paints the sky gradient (or the flat `background`), mirroring
  /// `SpriteStackScene`'s own backdrop pass. Returns whether anything landed.
  bool _addSky(SpriteStackScene scene, Size size, SolidQuadBatch batch) {
    final width = size.width;
    final height = size.height;
    final sky = scene.sky;
    if (sky != null) {
      final horizon = sky.horizonFraction == null
          ? scene.horizonY(size)
          : sky.horizonFraction! * height;
      final below = sky.bottom ?? sky.horizon;
      if (horizon <= 0) {
        // The whole viewport is below the horizon line.
        batch.addRect(Rect.fromLTWH(0, 0, width, height), below,
            depth: kGpuSkyDepth);
      } else if (horizon >= height) {
        // The horizon is off the bottom: the ramp is cut part way down, so the
        // colour at the bottom edge is whatever `t = height / horizon` reaches.
        final t = (height / horizon).clamp(0.0, 1.0).toDouble();
        batch.addVerticalGradient(
          left: 0,
          right: width,
          top: 0,
          bottom: height,
          topColor: sky.top,
          bottomColor: Color.lerp(sky.top, sky.horizon, t)!,
          depth: kGpuSkyDepth,
        );
      } else {
        batch.addVerticalGradient(
          left: 0,
          right: width,
          top: 0,
          bottom: horizon,
          topColor: sky.top,
          bottomColor: sky.horizon,
          depth: kGpuSkyDepth,
        );
        batch.addRect(Rect.fromLTRB(0, horizon, width, height), below,
            depth: kGpuSkyDepth);
      }
      return true;
    }
    final background = scene.background;
    if (background != null) {
      batch.addRect(Rect.fromLTWH(0, 0, width, height), background,
          depth: kGpuSkyDepth);
      return true;
    }
    return false;
  }

  /// Paints the ground cells and grid lines. Returns `(cells, lines)`.
  (int, int) _addGround(
    SpriteStackScene scene,
    Size size,
    SolidQuadBatch batch,
  ) {
    final ground = scene.ground;
    if (ground == null || ground.extent <= 0) return (0, 0);

    final basis = scene.camera.basis;
    final eye = basis.eye;
    final extent = ground.extent;

    var cells = 0;
    final cellSize = ground.cellSize;

    // The painted window: anchored at the origin, or snapped to the cell grid
    // around the eye with `followCamera` (the same snap the core scene uses, so
    // the checker stays locked to world coordinates).
    var originX = -extent;
    var originY = -extent;
    var parityX = 0;
    var parityY = 0;
    if (ground.followCamera && cellSize > 0) {
      originX = ((eye.x - extent) / cellSize).floorToDouble() * cellSize;
      originY = ((eye.y - extent) / cellSize).floorToDouble() * cellSize;
      parityX = (originX / cellSize).round();
      parityY = (originY / cellSize).round();
    }

    if (ground.paintsFloor && cellSize > 0) {
      final count = (extent * 2 / cellSize).ceil();
      if (count > 0) {
        final farX = originX + extent * 2;
        final farY = originY + extent * 2;
        final clipRect = Rect.fromLTRB(-1, -1, size.width + 1, size.height + 1);
        final checker = ground.checker;
        final checkerLen = checker.length;
        final colorAt = ground.colorAt;
        final texture = ground.texture;
        final fill = ground.fill;
        final fadeColor = ground.fadeColor;
        final fadeDistance = ground.fadeDistance;

        for (var iy = 0; iy < count; iy++) {
          final y0 = originY + iy * cellSize;
          final y1 = math.min(y0 + cellSize, farY);
          final centerY = (y0 + y1) * 0.5;
          for (var ix = 0; ix < count; ix++) {
            final x0 = originX + ix * cellSize;
            final x1 = math.min(x0 + cellSize, farX);
            final centerX = (x0 + x1) * 0.5;

            var color = colorAt?.call(centerX, centerY);
            color ??= texture?.colorAt(centerX, centerY);
            color ??= checkerLen > 0
                ? checker[(ix + parityX + iy + parityY) % checkerLen]
                : fill;
            if (color == null) continue;

            if (fadeColor != null && fadeDistance > 0) {
              final depth = (basis.depthOf(SpriteStackPoint(x0, y0, 0)) +
                      basis.depthOf(SpriteStackPoint(x1, y0, 0)) +
                      basis.depthOf(SpriteStackPoint(x0, y1, 0)) +
                      basis.depthOf(SpriteStackPoint(x1, y1, 0))) *
                  0.25;
              final t = (depth / fadeDistance).clamp(0.0, 1.0).toDouble();
              if (t > 0) color = Color.lerp(color, fadeColor, t)!;
            }

            final corners = <SpriteStackPoint>[
              SpriteStackPoint(x0, y0, 0),
              SpriteStackPoint(x1, y0, 0),
              SpriteStackPoint(x1, y1, 0),
              SpriteStackPoint(x0, y1, 0),
            ];
            final polygon =
                _projectGroundPolygon(scene, corners, size, clipRect);
            if (polygon.length < 3) continue;
            batch.addPolygon(polygon, color, depth: kGpuGroundDepth);
            cells++;
          }
        }
      }
    }

    var lines = 0;
    final step = ground.step;
    final strokeWidth = ground.strokeWidth;
    if (step > 0 && strokeWidth > 0) {
      var lineOriginX = 0.0;
      var lineOriginY = 0.0;
      if (ground.followCamera) {
        lineOriginX = (eye.x / step).floorToDouble() * step;
        lineOriginY = (eye.y / step).floorToDouble() * step;
      }
      final pad = strokeWidth + 2;
      final clipRect =
          Rect.fromLTRB(-pad, -pad, size.width + pad, size.height + pad);
      final steps = (extent / step).floor();
      for (var i = -steps; i <= steps; i++) {
        final offset = i * step;
        final x = lineOriginX + offset;
        if (_addGroundLine(
          batch,
          scene,
          size,
          clipRect,
          SpriteStackPoint(x, lineOriginY - extent, 0),
          SpriteStackPoint(x, lineOriginY + extent, 0),
          x.abs() < 1e-9 ? ground.axisColor : ground.color,
          strokeWidth,
        )) {
          lines++;
        }
        final y = lineOriginY + offset;
        if (_addGroundLine(
          batch,
          scene,
          size,
          clipRect,
          SpriteStackPoint(lineOriginX - extent, y, 0),
          SpriteStackPoint(lineOriginX + extent, y, 0),
          y.abs() < 1e-9 ? ground.axisColor : ground.color,
          strokeWidth,
        )) {
          lines++;
        }
      }
    }

    return (cells, lines);
  }

  /// Clips a ground polygon to the near plane, projects it and clips it to the
  /// viewport. Returns the screen-space polygon (empty when it is not visible).
  ///
  /// Mirrors the core scene: clip in world space against the near plane, then
  /// project, then clip in screen space so the vertices stay bounded.
  List<Offset> _projectGroundPolygon(
    SpriteStackScene scene,
    List<SpriteStackPoint> corners,
    Size size,
    Rect clipRect,
  ) {
    final basis = scene.camera.basis;
    final near = scene.camera.near;
    final clipped = <SpriteStackPoint>[];
    for (var i = 0; i < corners.length; i++) {
      final current = corners[i];
      final next = corners[(i + 1) % corners.length];
      final currentDepth = basis.depthOf(current);
      final nextDepth = basis.depthOf(next);
      final currentInside = currentDepth >= near;
      final nextInside = nextDepth >= near;
      if (currentInside) clipped.add(current);
      if (currentInside != nextInside) {
        final t = (near - currentDepth) / (nextDepth - currentDepth);
        clipped.add(current + (next - current) * t);
      }
    }
    if (clipped.length < 3) return const <Offset>[];
    final projected = <Offset>[];
    for (final point in clipped) {
      final screen = scene.projectPoint(point, size);
      if (screen == null) return const <Offset>[];
      projected.add(screen);
    }
    return clipGroundPolygonToRect(projected, clipRect);
  }

  /// Emits one ground grid line as a screen-space quad of [strokeWidth]
  /// pixels. Returns whether any part of the segment was visible.
  bool _addGroundLine(
    SolidQuadBatch batch,
    SpriteStackScene scene,
    Size size,
    Rect clipRect,
    SpriteStackPoint from,
    SpriteStackPoint to,
    Color color,
    double strokeWidth,
  ) {
    final basis = scene.camera.basis;
    final near = scene.camera.near;
    var start = from;
    var end = to;
    final startDepth = basis.depthOf(start);
    final endDepth = basis.depthOf(end);
    if (startDepth < near && endDepth < near) return false;
    if (startDepth < near) {
      final t = (near - startDepth) / (endDepth - startDepth);
      start = start + (end - start) * t;
    } else if (endDepth < near) {
      final t = (near - endDepth) / (startDepth - endDepth);
      end = end + (start - end) * t;
    }
    final startScreen = scene.projectPoint(start, size);
    final endScreen = scene.projectPoint(end, size);
    if (startScreen == null || endScreen == null) return false;
    final segment = clipGroundSegmentToRect(startScreen, endScreen, clipRect);
    if (segment == null) return false;

    final a = segment.$1;
    final b = segment.$2;
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final length = math.sqrt(dx * dx + dy * dy);
    if (!(length > 1e-9)) return false;
    final half = strokeWidth / 2;
    // Perpendicular offset of half the stroke, in screen pixels.
    final nx = -dy / length * half;
    final ny = dx / length * half;
    batch.addQuad(
      Offset(a.dx + nx, a.dy + ny),
      Offset(b.dx + nx, b.dy + ny),
      Offset(b.dx - nx, b.dy - ny),
      Offset(a.dx - nx, a.dy - ny),
      color,
      depth: kGpuGroundLineDepth,
    );
    return true;
  }
}
