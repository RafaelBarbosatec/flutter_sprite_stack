import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

/// The footprint an extruded stack is cut from: a top-down mask, one byte per
/// cell.
///
/// A sprite stack is a strip of horizontal cross-sections, so a generated prop
/// starts as a **plan** — which cells of the ground are solid. `SpriteStack.extrude`
/// sweeps that mask up through `height` slices, painting the faces it exposes.
/// A box, a cylinder, a wall and an L of walls are all the same thing: a
/// different plan.
///
/// Coordinates are plan cells, one cell per art pixel, and they are **trimmed
/// to the shape**: the factories below take the mask's own bounds, so the
/// points you pass decide the shape, not where cell `(0, 0)` lands.
///
/// * `x` runs left to right, columns `0..width - 1`;
/// * `y` runs **far to near**, rows `0..depth - 1`: row `0` is the back of the
///   shape and the last row is the one that becomes the face looking at the
///   camera when the stack is turned to `yaw: 0`;
/// * [isSolid] says whether a cell is part of the shape.
///
/// ```dart
/// // A counter 64 wide and 16 deep.
/// final counter = SpriteStackPlan.rect(width: 64, depth: 16);
///
/// // An L of wall, 8 cells thick, walls 120 and 160 long.
/// final corner = SpriteStackPlan.path(
///   const [Offset(0, 0), Offset(0, 120), Offset(160, 120)],
///   width: 8,
/// );
/// ```
class SpriteStackPlan {
  /// Wraps an existing occupancy [mask].
  ///
  /// [mask] holds one byte per cell, row-major: [depth] rows of [width] bytes,
  /// any non-zero byte solid. The buffer is kept, not copied — treat it as
  /// read-only.
  SpriteStackPlan.fromMask(
    this.mask, {
    required this.width,
    required this.depth,
  }) {
    if (width <= 0) {
      throw ArgumentError.value(width, 'width', 'must be greater than 0');
    }
    if (depth <= 0) {
      throw ArgumentError.value(depth, 'depth', 'must be greater than 0');
    }
    final expected = width * depth;
    if (mask.length != expected) {
      throw ArgumentError.value(
        mask.length,
        'mask.length',
        'must be width * depth ($expected)',
      );
    }
    var solid = 0;
    for (final cell in mask) {
      if (cell != 0) solid++;
    }
    solidCount = solid;
  }

  /// A solid rectangle: the plan of a box or a slab.
  factory SpriteStackPlan.rect({required int width, required int depth}) {
    if (width <= 0) {
      throw ArgumentError.value(width, 'width', 'must be greater than 0');
    }
    if (depth <= 0) {
      throw ArgumentError.value(depth, 'depth', 'must be greater than 0');
    }
    return SpriteStackPlan.fromMask(
      Uint8List(width * depth)..fillRange(0, width * depth, 255),
      width: width,
      depth: depth,
    );
  }

  /// An ellipse that touches all four sides of a [width] x [depth] box.
  ///
  /// Equal sides give the footprint of a cylinder; unequal sides give an
  /// elliptical column.
  factory SpriteStackPlan.ellipse({required int width, required int depth}) {
    if (width <= 0) {
      throw ArgumentError.value(width, 'width', 'must be greater than 0');
    }
    if (depth <= 0) {
      throw ArgumentError.value(depth, 'depth', 'must be greater than 0');
    }
    final mask = Uint8List(width * depth);
    final cx = width / 2;
    final cy = depth / 2;
    final rx = width / 2;
    final ry = depth / 2;
    for (var y = 0; y < depth; y++) {
      final ny = (y + 0.5 - cy) / ry;
      for (var x = 0; x < width; x++) {
        final nx = (x + 0.5 - cx) / rx;
        if (nx * nx + ny * ny <= 1.0) {
          mask[y * width + x] = 255;
        }
      }
    }
    return SpriteStackPlan.fromMask(mask, width: width, depth: depth);
  }

  /// A disc: [ellipse] with the same [diameter] on both axes.
  factory SpriteStackPlan.circle({required int diameter}) =>
      SpriteStackPlan.ellipse(width: diameter, depth: diameter);

  /// A stroke [width] cells thick along [points], as a wall or a corridor
  /// would be.
  ///
  /// Every segment is stroked with round joins, so corners come out solid at
  /// the turn and the ends come out rounded. Pass [closed] to stroke the
  /// segment from the last point back to the first — a closed path of four
  /// corners is a room's four walls.
  ///
  /// The mask is trimmed to the stroke's bounding box: points may sit at any
  /// coordinate, including negative ones.
  factory SpriteStackPlan.path(
    List<Offset> points, {
    required int width,
    bool closed = false,
  }) {
    if (width <= 0) {
      throw ArgumentError.value(width, 'width', 'must be greater than 0');
    }
    if (points.length < 2) {
      throw ArgumentError.value(
        points.length,
        'points.length',
        'needs at least two points',
      );
    }
    if (closed && points.length < 3) {
      throw ArgumentError.value(
        points.length,
        'points.length',
        'a closed path needs at least three points',
      );
    }
    final radius = width / 2;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    for (final point in points) {
      if (point.dx < minX) minX = point.dx;
      if (point.dy < minY) minY = point.dy;
      if (point.dx > maxX) maxX = point.dx;
      if (point.dy > maxY) maxY = point.dy;
    }
    final originX = (minX - radius).floorToDouble();
    final originY = (minY - radius).floorToDouble();
    final cellsW = math.max(1, ((maxX + radius) - originX).ceil());
    final cellsD = math.max(1, ((maxY + radius) - originY).ceil());
    final mask = Uint8List(cellsW * cellsD);
    final segments = closed ? points.length : points.length - 1;
    for (var y = 0; y < cellsD; y++) {
      final py = originY + y + 0.5;
      for (var x = 0; x < cellsW; x++) {
        final px = originX + x + 0.5;
        for (var i = 0; i < segments; i++) {
          final a = points[i];
          final b = points[(i + 1) % points.length];
          if (_distanceToSegment(px, py, a.dx, a.dy, b.dx, b.dy) <= radius) {
            mask[y * cellsW + x] = 255;
            break;
          }
        }
      }
    }
    return SpriteStackPlan.fromMask(mask, width: cellsW, depth: cellsD);
  }

  /// A filled polygon, even-odd rule, trimmed to its bounding box.
  ///
  /// Cells are tested at their centre, so a pixel is inside when its centre is.
  /// The outline runs from the last point back to the first.
  factory SpriteStackPlan.polygon(List<Offset> points) {
    if (points.length < 3) {
      throw ArgumentError.value(
        points.length,
        'points.length',
        'a polygon needs at least three points',
      );
    }
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    for (final point in points) {
      if (point.dx < minX) minX = point.dx;
      if (point.dy < minY) minY = point.dy;
      if (point.dx > maxX) maxX = point.dx;
      if (point.dy > maxY) maxY = point.dy;
    }
    final originX = minX.floorToDouble();
    final originY = minY.floorToDouble();
    final cellsW = math.max(1, (maxX - originX).ceil());
    final cellsD = math.max(1, (maxY - originY).ceil());
    final mask = Uint8List(cellsW * cellsD);
    for (var y = 0; y < cellsD; y++) {
      final py = originY + y + 0.5;
      for (var x = 0; x < cellsW; x++) {
        final px = originX + x + 0.5;
        var inside = false;
        for (var i = 0, j = points.length - 1; i < points.length; j = i++) {
          final xi = points[i].dx;
          final yi = points[i].dy;
          final xj = points[j].dx;
          final yj = points[j].dy;
          if ((yi > py) != (yj > py) &&
              px < (xj - xi) * (py - yi) / (yj - yi) + xi) {
            inside = !inside;
          }
        }
        if (inside) mask[y * cellsW + x] = 255;
      }
    }
    return SpriteStackPlan.fromMask(mask, width: cellsW, depth: cellsD);
  }

  /// Occupancy buffer: [depth] rows of [width] bytes, non-zero solid.
  ///
  /// Treat it as read-only: mutating it leaves [solidCount] stale.
  final Uint8List mask;

  /// Number of columns.
  final int width;

  /// Number of rows, far to near.
  final int depth;

  /// How many cells of the mask are solid.
  late final int solidCount;

  /// Whether cell ([x], [y]) is part of the shape.
  bool isSolid(int x, int y) =>
      x >= 0 && x < width && y >= 0 && y < depth && mask[y * width + x] != 0;

  @override
  String toString() =>
      'SpriteStackPlan(${width}x$depth, $solidCount solid cells)';
}

/// Distance from `(px, py)` to the segment from `(ax, ay)` to `(bx, by)`.
double _distanceToSegment(
  double px,
  double py,
  double ax,
  double ay,
  double bx,
  double by,
) {
  final dx = bx - ax;
  final dy = by - ay;
  final lengthSquared = dx * dx + dy * dy;
  var t = 0.0;
  if (lengthSquared > 0) {
    t = (((px - ax) * dx + (py - ay) * dy) / lengthSquared).clamp(0.0, 1.0);
  }
  final ex = px - (ax + t * dx);
  final ey = py - (ay + t * dy);
  return math.sqrt(ex * ex + ey * ey);
}
