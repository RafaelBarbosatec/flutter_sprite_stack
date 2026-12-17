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
/// `drawRawPoints` call (two while the window wraps).
class SkidMarks extends GameComponent {
  SkidMarks(Track track) {
    size = track.mapSize;
  }

  /// Hard cap on marks alive on the track. With the ring buffer this is the
  /// whole memory of the effect: no list grows, no shift, no GC churn.
  static const int capacity = 1600;

  /// Four floats per segment: `x0, y0, x1, y1`.
  final Float32List _points = Float32List(capacity * 4);

  /// How many slots are in use; saturates at [capacity].
  int _count = 0;

  /// Slot the next segment goes into (the oldest one once full).
  int _next = 0;

  /// Segments currently on the track, never more than [capacity].
  int get markCount => _count;

  void addMark(Vector2 from, Vector2 to) {
    final at = _next * 4;
    _points[at] = from.x;
    _points[at + 1] = from.y;
    _points[at + 2] = to.x;
    _points[at + 3] = to.y;
    _next = _next + 1 == capacity ? 0 : _next + 1;
    if (_count < capacity) _count++;
  }

  @override
  int get priority => LayerPriority.MAP + 2;

  static final Paint _paint = Paint()
    ..color = const Color(0x59000000)
    ..strokeWidth = 3
    ..strokeCap = StrokeCap.round;

  @override
  void render(Canvas canvas) {
    final count = _count;
    if (count == 0) return;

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
