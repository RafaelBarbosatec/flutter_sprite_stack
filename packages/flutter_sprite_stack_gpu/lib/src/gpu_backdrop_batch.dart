import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'ground_quad_batch.dart';
import 'solid_quad_batch.dart';

/// Depth of the sky (and flat background) quad. The depth buffer is cleared to
/// `0` and the renderer tests `greaterEqual`, so the backdrop sits behind
/// everything without a separate pass.
const double kGpuSkyDepth = 0.0;

/// Depth of the painted ground cells.
const double kGpuGroundDepth = 0.004;

/// Depth of the perspective ground texture mesh, just above the cells (and the
/// flat fill it sits on).
const double kGpuGroundTextureDepth = 0.005;

/// Depth of the explicit ground patches ([GpuGroundPatch]): streets, sidewalks
/// and lawns paint over both the cells and the textured floor.
const double kGpuGroundPatchDepth = 0.0055;

/// Depth of the ground grid lines, just above the cells.
const double kGpuGroundLineDepth = 0.006;

/// Lowest depth [GpuSceneBatch] gives a prop, so props always paint over the
/// backdrop.
const double kGpuPropDepthLow = 0.02;

/// Depth the backdrop clips ground geometry at: a hair in front of the camera's
/// near plane.
///
/// Clipping a world polygon exactly at `near` puts a vertex at depth `near`
/// up to float rounding, and the re-projected depth can land a hair *below* it —
/// [SpriteStackScene.projectPoint] returns null for that vertex and the whole
/// polygon is dropped, so the patch blinked out for a frame and the sky showed
/// through. Measured with the Drive camera on the ±2000 grass patch: one
/// clipped vertex at depth `0.9999999999996589`.
double _clipNear(double near) => near + 1e-3;

/// Counters from one [GpuBackdropBatch.addBackdrop] call.
class GpuBackdropStats {
  const GpuBackdropStats({
    this.cells = 0,
    this.textured = 0,
    this.patches = 0,
    this.lines = 0,
    this.sky = false,
  });

  /// Ground cells written.
  final int cells;

  /// Quads of the perspective ground texture written (zero unless the scene's
  /// ground is in [SpriteStackGroundTextureMode.perspective]).
  final int textured;

  /// Ground patches written (see [GpuGroundPatch]).
  final int patches;

  /// Ground grid-line segments written.
  final int lines;

  /// Whether a sky gradient (or flat background) was written.
  final bool sky;

  @override
  String toString() =>
      'sky $sky, ground $cells cells, $textured textured quads, '
      '$patches patches, $lines lines';
}

/// A filled, axis-aligned rectangle on the ground plane (`z = 0`), in world
/// units: a street, a sidewalk, a lawn.
///
/// Painting the floor with a handful of patches is far cheaper than a cell grid
/// once the camera looks at a large area — a neighbourhood of streets is a few
/// dozen quads at any distance, while cells would have to be tiny and there
/// would be tens of thousands of them.
///
/// Patches are painted after the ground cells and before the grid lines, in
/// list order, so a later patch covers an earlier one (base grass, then
/// sidewalks, then the streets). Like a cell, a patch is faded towards
/// `ground.fadeColor` by the camera depth of its centre — a big patch fades as
/// a whole.
class GpuGroundPatch {
  const GpuGroundPatch({required this.rect, required this.color});

  /// World rectangle on `z = 0`: `left..right` on x, `top..bottom` on y.
  final Rect rect;

  /// Flat colour of the patch.
  final Color color;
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
/// The perspective ground texture
/// ([SpriteStackGroundTextureMode.perspective], with a decoded image) is drawn
/// the way the core scene draws it: instead of cells, a screen-space mesh of
/// [GpuBackdropBatch.cell]-pixel quads whose corners were ray-cast onto the
/// plane, each carrying the texture coordinate of the world point under it.
/// The quads land in a [GroundQuadBatch] (textured) rather than in the solid
/// batch; the flat `fill` of the floor still lands in the solid batch below
/// them, and `GpuGroundPatch`es and the grid lines stay above.
class GpuBackdropBatch {
  const GpuBackdropBatch();

  /// Side of one cell of the perspective floor mesh, in target pixels.
  ///
  /// The core scene uses the same size: the mesh exists because a textured
  /// quad interpolates its coordinates *affinely* on screen, and the error
  /// inside a cell grows with its size on screen. Equal cells keep the error
  /// sub-pixel at any distance. Keeping the constant identical is what makes
  /// the GPU floor match the CPU reference.
  static const double cell = 48;

  /// Appends the backdrop of [scene] for a [size] viewport to [batch].
  ///
  /// Nothing is written when the scene has neither a sky, a background nor a
  /// ground, so the caller's clear colour shows through as before.
  ///
  /// When the ground uses the perspective texture mode, the textured floor
  /// mesh goes to [floor] (leave it `null` to skip the texture and keep only
  /// the flat fill, the patches and the grid) — see [GpuBackdropStats.textured].
  GpuBackdropStats addBackdrop(
    SpriteStackScene scene,
    Size size,
    SolidQuadBatch batch, {
    List<GpuGroundPatch>? patches,
    GroundQuadBatch? floor,
  }) {
    if (size.width <= 0 || size.height <= 0) {
      return const GpuBackdropStats();
    }
    final sky = _addSky(scene, size, batch);
    final ground =
        _addGround(scene, size, batch, patches: patches, floor: floor);
    return GpuBackdropStats(
      cells: ground.$1,
      patches: ground.$2,
      lines: ground.$3,
      textured: ground.$4,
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

  /// Paints the ground cells (or the perspective texture mesh), the explicit
  /// [patches] and the grid lines. Returns `(cells, patches, lines, textured)`.
  (int, int, int, int) _addGround(
    SpriteStackScene scene,
    Size size,
    SolidQuadBatch batch, {
    List<GpuGroundPatch>? patches,
    GroundQuadBatch? floor,
  }) {
    final ground = scene.ground;
    if (ground == null || ground.extent <= 0) return (0, 0, 0, 0);

    final basis = scene.camera.basis;
    final eye = basis.eye;
    final extent = ground.extent;

    var cells = 0;
    var textured = 0;
    final cellSize = ground.cellSize;
    // The perspective mode replaces the cells, exactly like the core scene:
    // it needs the decoded image (a texture built from raw bytes only has the
    // mosaic), and the texture upload is the renderer's business — this pass
    // just builds the mesh and its texture coordinates.
    final perspective =
        ground.textureMode == SpriteStackGroundTextureMode.perspective &&
            ground.texture?.image != null &&
            ground.texture!.tileSize > 0;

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

    if (ground.paintsFloor && perspective) {
      // The clipped ground window, filled flat under the texture.
      final fill = ground.fill;
      if (fill != null) {
        final left = ground.followCamera ? eye.x - extent : -extent;
        final top = ground.followCamera ? eye.y - extent : -extent;
        final polygon = _projectGroundPolygon(
          scene,
          <SpriteStackPoint>[
            SpriteStackPoint(left, top, 0),
            SpriteStackPoint(left + extent * 2, top, 0),
            SpriteStackPoint(left + extent * 2, top + extent * 2, 0),
            SpriteStackPoint(left, top + extent * 2, 0),
          ],
          size,
          Rect.fromLTRB(-1, -1, size.width + 1, size.height + 1),
        );
        if (polygon.length >= 3) {
          batch.addPolygon(polygon, fill, depth: kGpuGroundDepth);
        }
      }
      if (floor != null) {
        textured = _addGroundTexture(scene, size, ground, floor);
      }
    } else if (ground.paintsFloor && cellSize > 0) {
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

    // Explicit patches (streets, sidewalks, lawns): world rectangles emitted
    // as projected polygons, after the cells they cover and before the grid
    // lines. Reuses the cell clipping, so a patch that crosses the near plane
    // or the viewport is cut the same way.
    var patchCount = 0;
    if (patches != null && patches.isNotEmpty) {
      final clipRect = Rect.fromLTRB(-1, -1, size.width + 1, size.height + 1);
      final fadeColor = ground.fadeColor;
      final fadeDistance = ground.fadeDistance;
      for (final patch in patches) {
        final rect = patch.rect;
        if (rect.width <= 0 || rect.height <= 0) continue;
        var color = patch.color;
        if (fadeColor != null && fadeDistance > 0) {
          final depth = basis.depthOf(
            SpriteStackPoint(rect.center.dx, rect.center.dy, 0),
          );
          final t = (depth / fadeDistance).clamp(0.0, 1.0).toDouble();
          if (t > 0) color = Color.lerp(color, fadeColor, t)!;
        }
        final corners = <SpriteStackPoint>[
          SpriteStackPoint(rect.left, rect.top, 0),
          SpriteStackPoint(rect.right, rect.top, 0),
          SpriteStackPoint(rect.right, rect.bottom, 0),
          SpriteStackPoint(rect.left, rect.bottom, 0),
        ];
        final polygon = _projectGroundPolygon(scene, corners, size, clipRect);
        if (polygon.length < 3) continue;
        batch.addPolygon(polygon, color, depth: kGpuGroundPatchDepth);
        patchCount++;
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

    return (cells, patchCount, lines, textured);
  }

  /// Emits the perspective ground mesh — one quad per screen-space cell whose
  /// four corners all hit the plane in front of the camera — into [floor].
  ///
  /// Mirrors `SpriteStackScene._paintGroundPerspective`: the same
  /// [GpuBackdropBatch.cell] grid, the same ray cast per grid vertex (cast once
  /// and shared by the four cells that meet there), and the same texture
  /// coordinate: `(world - texture.offset) / texture.tileSize`, in tile units.
  /// The UV is the world position, not the texel index, so the sampler's
  /// address mode decides what happens past one tile — repeat, or decal.
  ///
  /// Returns the number of quads written.
  int _addGroundTexture(
    SpriteStackScene scene,
    Size size,
    SpriteStackGround ground,
    GroundQuadBatch floor,
  ) {
    final texture = ground.texture;
    if (texture == null || texture.image == null || texture.tileSize <= 0) {
      return 0;
    }
    final basis = scene.camera.basis;
    final focal = scene.zoom * scene.camera.distance;
    if (!(focal > 0)) return 0;
    final eye = basis.eye;
    final forward = basis.forward;
    final axisRight = basis.right;
    final axisUp = basis.up;
    final halfWidth = size.width / 2;
    final halfHeight = size.height / 2;
    final cols = (size.width / cell).ceil();
    final rows = (size.height / cell).ceil();
    if (cols <= 0 || rows <= 0) return 0;

    final gridCols = cols + 1;
    final gridRows = rows + 1;
    final gridCount = gridCols * gridRows;
    final texels = Float32List(gridCount * 2);
    final valid = Uint8List(gridCount);
    final invTile = 1 / texture.tileSize;
    final offX = texture.offset.dx;
    final offY = texture.offset.dy;

    for (var r = 0; r <= rows; r++) {
      final sy = math.min(r * cell, size.height);
      final alongUp = (halfHeight - sy) / focal;
      final baseX = forward.x + axisUp.x * alongUp;
      final baseY = forward.y + axisUp.y * alongUp;
      final baseZ = forward.z + axisUp.z * alongUp;
      final rowBase = r * gridCols;
      for (var c = 0; c <= cols; c++) {
        final sx = math.min(c * cell, size.width);
        final alongRight = (sx - halfWidth) / focal;
        final dz = baseZ + axisRight.z * alongRight;
        final index = rowBase + c;
        if (dz.abs() < 1e-9) continue;
        final distance = -eye.z / dz;
        if (!(distance > 0)) continue;
        final wx = eye.x + (baseX + axisRight.x * alongRight) * distance;
        final wy = eye.y + (baseY + axisRight.y * alongRight) * distance;
        valid[index] = 1;
        texels[index * 2] = (wx - offX) * invTile;
        texels[index * 2 + 1] = (wy - offY) * invTile;
      }
    }

    var quads = 0;
    for (var r = 0; r < rows; r++) {
      final y0 = r * cell;
      final y1 = math.min(y0 + cell, size.height);
      final row0 = r * gridCols;
      final row1 = row0 + gridCols;
      for (var c = 0; c < cols; c++) {
        final i00 = row0 + c;
        final i10 = i00 + 1;
        final i01 = row1 + c;
        final i11 = i01 + 1;
        if (valid[i00] == 0 ||
            valid[i10] == 0 ||
            valid[i11] == 0 ||
            valid[i01] == 0) {
          continue;
        }
        final x0 = c * cell;
        final x1 = math.min(x0 + cell, size.width);
        floor.addQuad(
          Offset(x0, y0),
          Offset(x1, y0),
          Offset(x1, y1),
          Offset(x0, y1),
          Offset(texels[i00 * 2], texels[i00 * 2 + 1]),
          Offset(texels[i10 * 2], texels[i10 * 2 + 1]),
          Offset(texels[i11 * 2], texels[i11 * 2 + 1]),
          Offset(texels[i01 * 2], texels[i01 * 2 + 1]),
          depth: kGpuGroundTextureDepth,
        );
        quads++;
      }
    }
    return quads;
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
    final near = _clipNear(scene.camera.near);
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
    final near = _clipNear(scene.camera.near);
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
