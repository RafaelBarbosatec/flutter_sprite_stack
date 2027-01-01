part of 'sprite_stack_scene.dart';

/// Orders an already depth-sorted list from back to front using the props'
/// world-space bounds where those bounds establish an unambiguous order.
///
/// A long wall's centre can be behind a small prop even when its visible end
/// is in front of it. Centre depth alone cannot order that pair correctly.
/// This adds ordering constraints for overlapping screen bounds and separated
/// world-space boxes. Ambiguous/intersecting boxes retain the caller's depth
/// order where possible. Cycles are broken deterministically in that order.
///
/// Groups, billboards and rolled props retain the centre-depth fallback until
/// their world-space bounds can be established. This is a painter ordering
/// improvement; intersecting geometry still requires per-pixel depth.
void sortSpriteStackDepth<T>(
  List<T> entries, {
  required SpriteStackPoint eye,
  required SpriteStackSceneObject Function(T) objectOf,
  required SpriteStackSceneProjection Function(T) projectionOf,
  required bool Function(T) groundShadowOf,
}) {
  final n = entries.length;
  if (n < 2) return;
  final projections = [for (final entry in entries) projectionOf(entry)];
  final objects = [for (final entry in entries) objectOf(entry)];
  final shadows = [for (final entry in entries) groundShadowOf(entry)];
  final boxes = [
    for (var i = 0; i < n; i++) _DepthBox.forObject(objects[i], shadows[i]),
  ];
  final byLeft = List<int>.generate(n, (i) => i)
    ..sort((a, b) =>
        projections[a].bounds.left.compareTo(projections[b].bounds.left));
  final next = List<List<int>?>.filled(n, null);
  final incoming = Int32List(n);
  var constraints = 0;
  @pragma('vm:prefer-inline')
  void constrain(int i, int j) {
    int order;
    if (identical(objects[i], objects[j])) {
      if (shadows[i] == shadows[j]) return;
      order = shadows[i] ? -1 : 1;
    } else {
      final first = boxes[i], second = boxes[j];
      if (first == null || second == null) return;
      order = first.compareFrom(second, eye);
    }
    if (order == 0) return;
    final far = order < 0 ? i : j;
    final near = order < 0 ? j : i;
    (next[far] ??= <int>[]).add(near);
    incoming[near]++;
    constraints++;
  }

  final partition = _depthBands(byLeft, projections);
  if (partition == null) {
    for (var a = 0; a < n; a++) {
      final i = byLeft[a];
      final bounds = projections[i].bounds;
      for (var b = a + 1; b < n; b++) {
        final j = byLeft[b];
        final other = projections[j].bounds;
        if (other.left >= bounds.right) break;
        if (bounds.overlaps(other)) constrain(i, j);
      }
    }
  } else {
    final (:rows, :starts) = partition;
    for (var band = 0; band < rows.length; band++) {
      final row = rows[band];
      for (var a = 0; a < row.length; a++) {
        final i = row[a];
        final bounds = projections[i].bounds;
        final carried = starts[i] < band;
        for (var b = a + 1; b < row.length; b++) {
          final j = row[b];
          final other = projections[j].bounds;
          if (other.left >= bounds.right) break;
          // A pair spanning multiple bands belongs to its first shared band.
          if (carried && starts[j] < band) continue;
          if (bounds.overlaps(other)) constrain(i, j);
        }
      }
    }
  }
  if (constraints == 0) return;

  // Original indices are the centre-depth priority for unconstrained entries.
  final ready = SplayTreeSet<int>();
  // Negative counts mark emitted entries. On cycles, take the smallest
  // remaining index, advancing the cursor at most n times across the sort.
  var firstRemaining = 0;
  for (var i = 0; i < n; i++) {
    if (incoming[i] == 0) ready.add(i);
  }
  final result = List<T>.filled(n, entries.first);
  for (var k = 0; k < n; k++) {
    while (incoming[firstRemaining] < 0) {
      firstRemaining++;
    }
    final i = ready.isNotEmpty ? ready.first : firstRemaining;
    ready.remove(i);
    incoming[i] = -1;
    result[k] = entries[i];
    final edges = next[i];
    if (edges == null) continue;
    for (final j in edges) {
      if (incoming[j] < 0) continue;
      incoming[j]--;
      if (incoming[j] == 0) ready.add(j);
    }
  }
  entries.setAll(0, result);
}

// Sweep by x within horizontal screen bands. Rebuild from the current
// projections so camera motion, animation and moving shadows need no
// invalidation. Keep a single sweep for small or vertically dense scenes.
({List<List<int>> rows, Uint8List starts})? _depthBands(
  List<int> byLeft,
  List<SpriteStackSceneProjection> projections,
) {
  final n = byLeft.length;
  if (n < 1024) return null;
  var top = double.infinity, bottom = double.negativeInfinity;
  var heights = 0.0;
  for (final projection in projections) {
    final bounds = projection.bounds;
    if (bounds.height < 0) return null;
    top = math.min(top, bounds.top);
    bottom = math.max(bottom, bounds.bottom);
    heights += bounds.height;
  }
  final span = bottom - top;
  if (!span.isFinite || span <= 0 || !heights.isFinite || heights <= 0) {
    return null;
  }
  // Target two average prop heights per row and bound duplication for walls.
  final count = (span / (heights / n) / 2).clamp(1, 32).floor();
  if (count < 3) return null;
  final rows = List.generate(count, (_) => <int>[], growable: false);
  final starts = Uint8List(n);
  int bandOf(double y) =>
      math.min(count - 1, ((y - top) / span * count).floor());
  for (final i in byLeft) {
    final bounds = projections[i].bounds;
    final first = starts[i] = bandOf(bounds.top);
    final last = bandOf(bounds.bottom);
    for (var b = first; b <= last; b++) {
      rows[b].add(i);
    }
  }
  return (rows: rows, starts: starts);
}

class _DepthBox {
  const _DepthBox(
      this.center, this.xAxis, this.yAxis, this.halfX, this.halfY, this.halfZ);

  final SpriteStackPoint center, xAxis, yAxis;
  final double halfX, halfY, halfZ;
  static const zAxis = SpriteStackPoint(0, 0, 1);

  static _DepthBox? forObject(SpriteStackSceneObject object, bool shadow) {
    if (object.group != null || object.billboard || object.roll != 0) {
      return null;
    }
    final stack = object.stack;
    final footprint = stack.footprintFor(frame: object.frame);
    final scale = object.scale.abs();
    final width = (footprint?.width ?? stack.sliceWidth.toDouble()) * scale;
    final depth = (footprint?.height ?? stack.sliceHeight.toDouble()) * scale;
    final height =
        shadow ? 0.0 : stack.sliceCount * object.spacing.abs() * scale;
    final p = object.position;
    final baseZ = shadow ? 0.0 : p.z;
    final c = math.cos(object.yaw), s = math.sin(object.yaw);
    return _DepthBox(
      SpriteStackPoint(p.x, p.y, baseZ + height / 2),
      SpriteStackPoint(c, s, 0),
      SpriteStackPoint(-s, c, 0),
      width / 2,
      depth / 2,
      height / 2,
    );
  }

  double radiusOn(SpriteStackPoint axis) =>
      halfX * xAxis.dot(axis).abs() +
      halfY * yAxis.dot(axis).abs() +
      halfZ * zAxis.dot(axis).abs();

  /// Negative means this box is farther, positive means it is nearer.
  int compareFrom(_DepthBox other, SpriteStackPoint eye) {
    var order = 0;
    for (var i = 0; i < 5; i++) {
      final axis = switch (i) {
        0 => xAxis,
        1 => yAxis,
        2 => other.xAxis,
        3 => other.yAxis,
        _ => zAxis,
      };
      final a = center.dot(axis), b = other.center.dot(axis);
      final ra = radiusOn(axis), rb = other.radiusOn(axis);
      const epsilon = 1e-6;
      // Touching faces also establish an order (e.g. a cup resting on a
      // table). Treating them as overlapping loses the height constraint.
      if ((a - b).abs() <= epsilon || (a - b).abs() < ra + rb - epsilon) {
        continue;
      }
      final eyeOnAxis = eye.dot(axis);
      final int direction;
      if (eyeOnAxis > math.max(a + ra, b + rb) + epsilon) {
        direction = a > b ? 1 : -1;
      } else if (eyeOnAxis < math.min(a - ra, b - rb) - epsilon) {
        direction = a < b ? 1 : -1;
      } else {
        // The eye lies between or inside the separating slabs. A ray cannot
        // establish an order for both boxes on this axis.
        return 0;
      }
      if (order != 0 && order != direction) return 0;
      order = direction;
    }
    return order;
  }
}
