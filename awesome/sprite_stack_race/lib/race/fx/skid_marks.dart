import 'dart:typed_data';
import 'dart:ui';

import 'package:bonfire/bonfire.dart';

import '../track/track.dart';

/// Black tyre marks left on the asphalt when the car brakes.
///
/// The marks are short segments in world coordinates, accumulated while the
/// brake is on and replayed in a single `drawRawPoints` call — hundreds of them
/// cost one draw, not one each.
class SkidMarks extends GameComponent {
  SkidMarks(Track track) {
    size = track.mapSize;
  }

  /// Roughly 50 s of braking for a single car, or a third of that with every
  /// car on the brakes at once — the grid shares one list.
  static const int _capacity = 6000;

  final List<Vector2> _from = [];
  final List<Vector2> _to = [];
  final Float32List _buffer = Float32List(_capacity * 4);

  void addMark(Vector2 from, Vector2 to) {
    if (_from.length >= _capacity) {
      // Amortised trim instead of removing one by one.
      _from.removeRange(0, 200);
      _to.removeRange(0, 200);
    }
    _from.add(from);
    _to.add(to);
  }

  @override
  int get priority => LayerPriority.MAP + 2;

  @override
  void render(Canvas canvas) {
    final count = _from.length;
    if (count == 0) return;

    for (var i = 0; i < count; i++) {
      final offset = i * 4;
      _buffer[offset] = _from[i].x;
      _buffer[offset + 1] = _from[i].y;
      _buffer[offset + 2] = _to[i].x;
      _buffer[offset + 3] = _to[i].y;
    }

    final paint = Paint()
      ..color = const Color(0x59000000)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    canvas.drawRawPoints(
      PointMode.lines,
      Float32List.sublistView(_buffer, 0, count * 4),
      paint,
    );
  }
}
