import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:bonfire/bonfire.dart';

import '../track/track.dart';

/// Black tyre marks left on the asphalt when a car brakes.
///
/// Segments live in a fixed-size ring buffer of world coordinates, so the cost
/// of a frame is bounded no matter how long the race runs — the trail is a
/// rolling window over the last [capacity] marks and the oldest one is
/// recycled as soon as a new one arrives. Replaying them is a single
/// `drawRawPoints` call.
///
/// Once the buffer fills (a couple of laps, with three cars braking) a naive
/// replay would hand the canvas all [capacity] segments every frame, almost
/// all of them outside the camera — the clip only rejects them downstream,
/// after the vertices were built. [render] therefore keeps only the segments
/// that overlap the visible world rect, in a scratch buffer that belongs to
/// this component: the cost per frame follows what is on screen, not how long
/// the race has been running.
class SkidMarks extends GameComponent {
  SkidMarks(Track track) {
    size = track.mapSize;
  }

  /// Hard cap on marks alive on the track. With the ring buffer this is the
  /// whole memory of the effect: no list grows, no shift, no GC churn.
  static const int capacity = 1600;

  /// Four floats per segment: `x0, y0, x1, y1`.
  final Float32List _points = Float32List(capacity * 4);

  /// Scratch buffer for the segments that survived the viewport test. Same
  /// layout as [_points]; reused every frame.
  final Float32List _visible = Float32List(capacity * 4);

  /// How many slots are in use; saturates at [capacity].
  int _count = 0;

  /// Slot the next segment goes into (the oldest one once full).
  int _next = 0;

  /// Segments currently on the track, never more than [capacity].
  int get markCount => _count;

  void addMark(Vector2 from, Vector2 to) =>
      addMarkAt(from.x, from.y, to.x, to.y);

  /// Same as [addMark] with plain numbers, so a car braking every frame does
  /// not have to build four vectors just to feed the trail.
  void addMarkAt(double x0, double y0, double x1, double y1) {
    final at = _next * 4;
    _points[at] = x0;
    _points[at + 1] = y0;
    _points[at + 2] = x1;
    _points[at + 3] = y1;
    _next = _next + 1 == capacity ? 0 : _next + 1;
    if (_count < capacity) _count++;
  }

  @override
  int get priority => LayerPriority.MAP + 2;

  static final Paint _paint = Paint()
    ..color = const Color(0x59000000)
    ..strokeWidth = 3
    ..strokeCap = StrokeCap.round;

  /// How far outside a segment its stroke can still paint: half the stroke
  /// width plus a pixel of slack for the round cap.
  static const double _pad = 2.5;

  /// Marks whose segment box overlaps [viewport].
  ///
  /// The stroke is taken into account, so a mark is kept even when only its
  /// round cap still touches the edge of the screen. Exposed for tests.
  int countIn(Rect viewport) {
    final left = viewport.left - _pad;
    final right = viewport.right + _pad;
    final top = viewport.top - _pad;
    final bottom = viewport.bottom + _pad;

    final count = _count;
    var n = 0;
    for (var i = 0; i < count; i++) {
      final at = i * 4;
      final x0 = _points[at];
      final y0 = _points[at + 1];
      final x1 = _points[at + 2];
      final y1 = _points[at + 3];
      if (math.max(x0, x1) < left || math.min(x0, x1) > right) continue;
      if (math.max(y0, y1) < top || math.min(y0, y1) > bottom) continue;
      n++;
    }
    return n;
  }

  @override
  void render(Canvas canvas) {
    final count = _count;
    if (count == 0) return;

    // No layout yet (or no game, as in the golden tests): draw the whole
    // trail. There is no viewport to reject anything against.
    final view = hasGameRef && gameRef.hasLayout
        ? gameRef.camera.visibleWorldRect
        : null;

    if (view == null) {
      _drawAll(canvas);
      return;
    }

    final left = view.left - _pad;
    final right = view.right + _pad;
    final top = view.top - _pad;
    final bottom = view.bottom + _pad;

    var n = 0;
    for (var i = 0; i < count; i++) {
      final at = i * 4;
      final x0 = _points[at];
      final y0 = _points[at + 1];
      final x1 = _points[at + 2];
      final y1 = _points[at + 3];
      if (math.max(x0, x1) < left || math.min(x0, x1) > right) continue;
      if (math.max(y0, y1) < top || math.min(y0, y1) > bottom) continue;
      final out = n * 4;
      _visible[out] = x0;
      _visible[out + 1] = y0;
      _visible[out + 2] = x1;
      _visible[out + 3] = y1;
      n++;
    }
    if (n == 0) return;

    canvas.drawRawPoints(
      PointMode.lines,
      Float32List.sublistView(_visible, 0, n * 4),
      _paint,
    );
  }

  /// Replays the whole ring, oldest first, as two runs while it wraps.
  void _drawAll(Canvas canvas) {
    final count = _count;
    if (count < capacity) {
      canvas.drawRawPoints(
        PointMode.lines,
        Float32List.sublistView(_points, 0, count * 4),
        _paint,
      );
      return;
    }

    // Full: the window wraps around the buffer, so the tail is the newest
    // stretch and everything before _next is the oldest.
    canvas.drawRawPoints(
      PointMode.lines,
      Float32List.sublistView(_points, _next * 4, capacity * 4),
      _paint,
    );
    if (_next > 0) {
      canvas.drawRawPoints(
        PointMode.lines,
        Float32List.sublistView(_points, 0, _next * 4),
        _paint,
      );
    }
  }
}
