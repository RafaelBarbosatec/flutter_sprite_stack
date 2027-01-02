import 'dart:math';
import 'dart:ui';

double _angle(double a) => atan2(sin(a), cos(a));
Offset _forward(double a) => Offset(-sin(a), cos(a));

class _Obstacle {
  final Offset center, half;
  final double c, s;
  _Obstacle(this.center, this.half, double yaw) : c = cos(yaw), s = sin(yaw);
  Offset local(Offset p) {
    final v = p - center;
    return Offset(c * v.dx + s * v.dy, c * v.dy - s * v.dx);
  }

  bool contains(Offset p) {
    if ((p.dx - center.dx).abs() > half.dx + half.dy + 5 ||
        (p.dy - center.dy).abs() > half.dx + half.dy + 5) {
      return false;
    }
    final v = local(p);
    final dx = max(0.0, v.dx.abs() - half.dx),
        dy = max(0.0, v.dy.abs() - half.dy);
    return dx * dx + dy * dy < 16;
  }
}

/// World coordinates match the generated scene. Only solid footprints block
/// walking, so tree canopies and the platform roof can overhang the path.
class Paths {
  final _blocks = <_Obstacle>[];
  late final _Obstacle _bridge;
  late final double span;
  static const footprints = <String, Offset>{
    'academy': Offset(49, 20),
    'clock': Offset(13, 13),
    'cottage': Offset(31, 22),
    'cafe': Offset(31, 22),
    'station': Offset(31, 22),
    'bakery': Offset(31, 22),
    'train': Offset(32, 11),
    'stone': Offset(8, 7),
    'wall': Offset(17, 4),
    'fence': Offset(15, 1),
    'bench': Offset(11, 4),
    'pot': Offset(5, 5),
    'lamp': Offset(1, 1),
    'signal': Offset(2, 2),
    'parasol': Offset(7, 7),
    'sheep': Offset(6, 4),
    'oak': Offset(2, 2),
    'maple': Offset(2, 2),
    'fir': Offset(2, 2),
    'sakura': Offset(2, 2),
  };
  Paths(List<dynamic> objects) {
    for (final obj in objects) {
      final pos = obj['position'] as List;
      final center = Offset(pos[0].toDouble(), pos[1].toDouble());
      final double scale = obj['scale'].toDouble(), yaw = obj['yaw'].toDouble();
      if (obj['stack'] == 'bridge') {
        span = 35 * scale;
        _bridge = _Obstacle(center, Offset(span, 16 * scale), yaw);
      }
      final half = footprints[obj['stack']];
      if (half != null) _blocks.add(_Obstacle(center, half * scale, yaw));
    }
  }
  bool allows(Offset p) {
    final x = p.dx + 384, y = 256 - p.dy / 2;
    if (pow(p.dx / 419, 6) + pow((y - 307) / 229, 8) > .96) return false;
    final b = _bridge.local(p);
    if (b.dx.abs() < span) {
      if (b.dy.abs() < _bridge.half.dy - 5) return true;
      if (b.dy.abs() < _bridge.half.dy + 5) return false;
    }
    final river = 140 + .76 * (y - 110) + 17 * sin(y / 29) + 8 * sin(y / 12);
    if ((x - river).abs() < 27) return false;
    for (final item in _blocks) {
      if (item.contains(p)) return false;
    }
    return true;
  }

  double elevation(Offset p) {
    final b = _bridge.local(p);
    if (b.dy.abs() > _bridge.half.dy) return 0;
    final u = b.dx.abs() / span;
    if (u > 1) return max(0.0, 5 - (u - 1) * span);
    return 5 + 8.75 * (1 - u * u);
  }

  Offset move(Offset p, Offset delta) {
    final n = max(1, (delta.distance / 1.5).ceil());
    final step = delta / n.toDouble();
    for (var i = 0; i < n; i++) {
      if (allows(p + step)) {
        p += step;
      } else if (allows(p.translate(step.dx, 0))) {
        p = p.translate(step.dx, 0);
      } else if (allows(p.translate(0, step.dy))) {
        p = p.translate(0, step.dy);
      }
    }
    return p;
  }
}

class Walk {
  Walk(this.paths);
  final Paths paths;
  static const spawn = Offset(197, -294);
  Offset position = spawn, stick = Offset.zero;
  double heading = 0, yaw = 0, pitch = .56, zoom = 1;
  double _stride = 0, _basis = 0, _speed = 0;
  bool running = false, active = false, _held = false;
  bool settling = false;
  int frame = 0;
  double get height => paths.elevation(position);
  double scale(Size view) => min(view.height / 175, view.width / 115) * zoom;
  Offset target(Size view) =>
      position + _forward(yaw) * (.19 * view.height / scale(view) / sin(pitch));
  void stop() {
    stick = Offset.zero;
    running = false;
    settling = false;
    _stopMotion();
  }

  void look(Offset delta, Size screen) {
    settling = false;
    final turn = delta.dx * 2 * pi / screen.width;
    yaw += turn;
    _basis += turn;
    pitch = (pitch + delta.dy * 1.7 / screen.height).clamp(.34, 1.05);
  }

  void magnify(double factor) => zoom = (zoom * factor).clamp(.65, 1.7);
  void tick(double dt, Offset keys, bool sprint) {
    final input = keys == Offset.zero ? stick : keys;
    final strength = min(1.0, input.distance);
    if (strength < .12) {
      _stopMotion();
      if (settling) {
        final gap = _angle(heading - yaw);
        if (gap.abs() < .001) {
          yaw = heading;
          settling = false;
        } else {
          yaw += gap * (1 - exp(-6 * dt));
        }
      }
      return;
    }
    // Freeze the movement reference for a continuous gesture. The camera
    // turning behind Nina must not feed back into her own steering.
    if (!_held) {
      _basis = yaw;
      _held = true;
    }
    settling = true;
    final desired = _basis + atan2(-input.dx, -input.dy);
    heading += _angle(desired - heading) * (1 - exp(-16 * dt));
    yaw += _angle(heading - yaw) * (1 - exp(-4.6 * dt));
    _speed +=
        ((running || sprint ? 94 : 51) * strength - _speed) *
        (1 - exp(-12 * dt));
    final next = paths.move(position, _forward(desired) * (_speed * dt));
    final distance = (next - position).distance;
    position = next;
    _stride += distance;
    frame = distance < .001 ? 0 : 1 + (_stride / 3).floor() % 8;
  }

  void _stopMotion() {
    _held = false;
    frame = 0;
    _speed = 0;
  }
}
