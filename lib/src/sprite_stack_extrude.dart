import 'dart:typed_data';
import 'dart:ui' show Color;

import 'sprite_stack_plan.dart';

/// Paints one face of an extruded stack, in art pixels.
///
/// `u` runs across the face and `v` up it, `(0, 0)` at its bottom-left corner.
/// Use it for art that changes along the face — a tiled texture, a wainscot, a
/// noise pattern — where a single [Color] would be flat.
typedef SpriteStackFacePaint = Color Function(int u, int v);

/// How `SpriteStack.extrude` paints the faces a [SpriteStackPlan] exposes.
///
/// One colour is enough: the top, the sides and the back are derived from
/// [front] by mixing it towards white and black, so a single material reads as
/// a volume instead of a flat silhouette. Pass [top], [side] or [back] when the
/// art needs exact colours, and [frontPaint] / [topPaint] when a face is
/// painted per pixel.
///
/// ```dart
/// // One colour: front as given, a lighter top, darker sides.
/// const stone = SpriteStackMaterial(front: Color(0xFF8E8A82));
///
/// // Plaster above, a wooden wainscot in the bottom 12 rows.
/// const wall = SpriteStackMaterial(
///   front: Color(0xFFD8D2C4),
///   frontPaint: paintWall,
/// );
///
/// Color paintWall(int x, int z) =>
///     z < 12 ? Color(0xFF7A5230) : Color(0xFFD8D2C4);
/// ```
class SpriteStackMaterial {
  const SpriteStackMaterial({
    required this.front,
    this.top,
    this.side,
    this.back,
    this.frontPaint,
    this.topPaint,
    this.sidePaint,
    this.backPaint,
  });

  /// Colour of the face looking at the camera: the near row of every slice.
  final Color front;

  /// Colour of the top face, which is the whole top slice.
  ///
  /// Defaults to [front] mixed a fifth of the way towards white.
  final Color? top;

  /// Colour of the side faces: the left and right edges of the plan, and the
  /// walls of an inner corner.
  ///
  /// Defaults to [front] mixed a fifth of the way towards black.
  final Color? side;

  /// Colour of the face looking away from the camera.
  ///
  /// Defaults to [front] mixed a third of the way towards black.
  final Color? back;

  /// Art for the front face: `u` is the plan column and `v` the slice, `0` at
  /// the ground. Overrides [front].
  final SpriteStackFacePaint? frontPaint;

  /// Art for the top face: `u` and `v` are the plan's `x` and `y`. Overrides
  /// [top].
  final SpriteStackFacePaint? topPaint;

  /// Art for the side faces: `u` is the plan's `y` (the axis the side runs
  /// along) and `v` the slice, `0` at the ground. Overrides [side].
  final SpriteStackFacePaint? sidePaint;

  /// Art for the back face: `u` is the plan's `x` and `v` the slice. Overrides
  /// [back].
  final SpriteStackFacePaint? backPaint;

  /// The colour the top face actually paints.
  Color get topColor => top ?? _mix(front, const Color(0xFFFFFFFF), 0.20);

  /// The colour the side faces actually paint.
  Color get sideColor => side ?? _mix(front, const Color(0xFF000000), 0.22);

  /// The colour the back face actually paints.
  Color get backColor => back ?? _mix(front, const Color(0xFF000000), 0.35);
}

/// The strip an extrusion produces, ready for `SpriteStack.fromPixels`.
///
/// [rgba] is laid out like a hand-drawn strip: `(sliceCount * sliceWidth) x
/// sliceHeight`, slice `0` (the ground) on the left, straight-alpha RGBA,
/// row-major.
class SpriteStackExtrusion {
  const SpriteStackExtrusion({
    required this.rgba,
    required this.width,
    required this.height,
    required this.sliceCount,
  });

  /// Straight-alpha RGBA pixels of the whole strip.
  final Uint8List rgba;

  /// Width of the strip: `sliceCount * plan.width`.
  final int width;

  /// Height of the strip: `plan.depth`.
  final int height;

  /// Number of cross-sections, ground slice first.
  final int sliceCount;
}

/// Paints [plan] into a strip [height] slices tall.
///
/// Every solid cell of the plan becomes a column of solid voxels. A cell is
/// painted by the first rule that matches:
///
/// * the top slice is the **top face** — [SpriteStackMaterial.topPaint], else
///   [SpriteStackMaterial.topColor] (the colour derived from `front`);
/// * a cell with nothing towards the viewer (the last plan row, or a cell
///   below it empty) is the **front face** — `frontPaint(x, z)`, else `front`;
/// * a cell on a left/right edge, or with an empty neighbour beside it, is a
///   **side face** — `sidePaint(y, z)`, else `sideColor`;
/// * a cell on the far row, or with an empty neighbour behind it, is the
///   **back face** — `backPaint(x, z)`, else `backColor`;
/// * a cell inside the shape takes the colour of the nearest face — a cell one
///   step behind the front row is front-coloured, one next to the side is
///   side-coloured — so the pixels the sampler reads just behind an exposed
///   edge never reveal a different colour.
///
/// Throws [ArgumentError] when [height] is not positive or the plan has no
/// solid cell.
SpriteStackExtrusion extrudePixels(
  SpriteStackPlan plan, {
  required int height,
  required SpriteStackMaterial material,
}) {
  if (height <= 0) {
    throw ArgumentError.value(height, 'height', 'must be greater than 0');
  }
  if (plan.solidCount == 0) {
    throw ArgumentError.value(plan, 'plan', 'has no solid cells');
  }

  final sliceWidth = plan.width;
  final sliceDepth = plan.depth;
  final stripWidth = height * sliceWidth;
  final rgba = Uint8List(stripWidth * sliceDepth * 4);

  final frontArgb = material.front.toARGB32();
  final topArgb = material.topColor.toARGB32();
  final sideArgb = material.sideColor.toARGB32();
  final backArgb = material.backColor.toARGB32();
  final frontPaint = material.frontPaint;
  final topPaint = material.topPaint;
  final sidePaint = material.sidePaint;
  final backPaint = material.backPaint;

  // One slice's colours, plus the queue the inward fill walks. A cell the
  // rules do not classify is inside the shape: it takes the colour of the
  // nearest face, never a face colour of its own. Painting it `front` looked
  // right head-on and striped every rotated view, because the sampler reads
  // the pixels just behind the exposed face too.
  final cells = sliceWidth * sliceDepth;
  final argb = Uint32List(cells);
  final painted = Uint8List(cells);
  final queue = Int32List(cells);

  for (var z = 0; z < height; z++) {
    final top = z == height - 1;
    var tail = 0;
    for (var y = 0; y < sliceDepth; y++) {
      for (var x = 0; x < sliceWidth; x++) {
        final at = y * sliceWidth + x;
        if (!plan.isSolid(x, y)) continue;
        final int color;
        if (top) {
          color = topPaint == null ? topArgb : topPaint(x, y).toARGB32();
        } else if (y == sliceDepth - 1 || !plan.isSolid(x, y + 1)) {
          color = frontPaint == null ? frontArgb : frontPaint(x, z).toARGB32();
        } else if (x == 0 ||
            x == sliceWidth - 1 ||
            !plan.isSolid(x - 1, y) ||
            !plan.isSolid(x + 1, y)) {
          color = sidePaint == null ? sideArgb : sidePaint(y, z).toARGB32();
        } else if (y == 0 || !plan.isSolid(x, y - 1)) {
          color = backPaint == null ? backArgb : backPaint(x, z).toARGB32();
        } else {
          continue; // inside the shape: filled in from the nearest face
        }
        argb[at] = color;
        painted[at] = 1;
        queue[tail++] = at;
      }
    }

    // Flood the interior outwards-in: every unclassified cell takes the colour
    // of the closest face, so a sampled pixel one step behind an edge is the
    // same colour as the edge itself.
    if (!top) {
      for (var head = 0; head < tail; head++) {
        final at = queue[head];
        final x = at % sliceWidth;
        final y = at ~/ sliceWidth;
        final color = argb[at];
        void spread(int nx, int ny, int neighbour) {
          if (painted[neighbour] != 0 || !plan.isSolid(nx, ny)) return;
          argb[neighbour] = color;
          painted[neighbour] = 1;
          queue[tail++] = neighbour;
        }

        if (x > 0) spread(x - 1, y, at - 1);
        if (x < sliceWidth - 1) spread(x + 1, y, at + 1);
        if (y > 0) spread(x, y - 1, at - sliceWidth);
        if (y < sliceDepth - 1) spread(x, y + 1, at + sliceWidth);
      }
    }

    for (var y = 0; y < sliceDepth; y++) {
      final rowBase = (y * stripWidth + z * sliceWidth) * 4;
      for (var x = 0; x < sliceWidth; x++) {
        final at = y * sliceWidth + x;
        if (painted[at] == 0) continue;
        final color = argb[at];
        final out = rowBase + x * 4;
        rgba[out] = (color >> 16) & 0xFF;
        rgba[out + 1] = (color >> 8) & 0xFF;
        rgba[out + 2] = color & 0xFF;
        rgba[out + 3] = (color >> 24) & 0xFF;
        painted[at] = 0;
        argb[at] = 0;
      }
    }
  }

  return SpriteStackExtrusion(
    rgba: rgba,
    width: stripWidth,
    height: sliceDepth,
    sliceCount: height,
  );
}

/// Mixes [from] towards [to] by [t], keeping [from]'s alpha.
Color _mix(Color from, Color to, double t) {
  final a = from.toARGB32();
  final b = to.toARGB32();
  int channel(int shift) {
    final x = (a >> shift) & 0xFF;
    final y = (b >> shift) & 0xFF;
    return (x + (y - x) * t).round().clamp(0, 255);
  }

  return Color(
    (a & 0xFF000000) | (channel(16) << 16) | (channel(8) << 8) | channel(0),
  );
}
