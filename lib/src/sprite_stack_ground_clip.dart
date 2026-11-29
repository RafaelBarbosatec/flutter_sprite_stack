import 'dart:ui' show Offset, Rect;

/// Clips [polygon] to [bounds] with Sutherland–Hodgman.
///
/// Ground cells are clipped against the camera's near plane and then projected,
/// and a corner that lands a hair in front of that plane projects to a
/// coordinate millions of pixels away. A rasteriser turns path coordinates into
/// fixed point, so those magnitudes overflow and the fill comes out as stray
/// wedges that appear and vanish as the camera moves. Clipping here bounds every
/// coordinate to the canvas. It is exact for the visible region, so the pixels
/// that make it to the screen do not change.
List<Offset> clipGroundPolygonToRect(List<Offset> polygon, Rect bounds) {
  var output = polygon;
  for (var edge = 0; edge < 4 && output.isNotEmpty; edge++) {
    final input = output;
    output = <Offset>[];
    for (var i = 0; i < input.length; i++) {
      final current = input[i];
      final previous = input[(i + input.length - 1) % input.length];
      if (!current.dx.isFinite ||
          !current.dy.isFinite ||
          !previous.dx.isFinite ||
          !previous.dy.isFinite) {
        return const <Offset>[];
      }
      final currentInside = _inside(current, edge, bounds);
      final previousInside = _inside(previous, edge, bounds);
      if (currentInside) {
        if (!previousInside) {
          output.add(_intersect(previous, current, edge, bounds));
        }
        output.add(current);
      } else if (previousInside) {
        output.add(_intersect(previous, current, edge, bounds));
      }
    }
  }
  return output;
}

/// Clips the segment [a]–[b] to [bounds] with Liang–Barsky.
///
/// Returns `null` when the segment does not touch the rectangle. See
/// [clipGroundPolygonToRect] for why this is needed on projected ground
/// geometry.
(Offset, Offset)? clipGroundSegmentToRect(Offset a, Offset b, Rect bounds) {
  if (!a.dx.isFinite || !a.dy.isFinite || !b.dx.isFinite || !b.dy.isFinite) {
    return null;
  }
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  var t0 = 0.0;
  var t1 = 1.0;

  bool clip(double p, double q) {
    if (p == 0) return q >= 0;
    final r = q / p;
    if (p < 0) {
      if (r > t1) return false;
      if (r > t0) t0 = r;
    } else {
      if (r < t0) return false;
      if (r < t1) t1 = r;
    }
    return true;
  }

  if (!clip(-dx, a.dx - bounds.left)) return null;
  if (!clip(dx, bounds.right - a.dx)) return null;
  if (!clip(-dy, a.dy - bounds.top)) return null;
  if (!clip(dy, bounds.bottom - a.dy)) return null;

  return (
    Offset(a.dx + dx * t0, a.dy + dy * t0),
    Offset(a.dx + dx * t1, a.dy + dy * t1),
  );
}

bool _inside(Offset point, int edge, Rect bounds) => switch (edge) {
      0 => point.dx >= bounds.left,
      1 => point.dx <= bounds.right,
      2 => point.dy >= bounds.top,
      _ => point.dy <= bounds.bottom,
    };

/// Point where [from]–[to] crosses the boundary of [bounds] for [edge].
Offset _intersect(Offset from, Offset to, int edge, Rect bounds) {
  final dx = to.dx - from.dx;
  final dy = to.dy - from.dy;
  switch (edge) {
    case 0:
      final t = dx == 0 ? 0.0 : (bounds.left - from.dx) / dx;
      return Offset(bounds.left, from.dy + dy * t);
    case 1:
      final t = dx == 0 ? 0.0 : (bounds.right - from.dx) / dx;
      return Offset(bounds.right, from.dy + dy * t);
    case 2:
      final t = dy == 0 ? 0.0 : (bounds.top - from.dy) / dy;
      return Offset(from.dx + dx * t, bounds.top);
    default:
      final t = dy == 0 ? 0.0 : (bounds.bottom - from.dy) / dy;
      return Offset(from.dx + dx * t, bounds.bottom);
  }
}
