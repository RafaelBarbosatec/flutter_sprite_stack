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

  // Outward normal of the rounded footprint expanded by Nina's radius.
  Offset? contact(Offset p) {
    if ((p.dx - center.dx).abs() > half.dx + half.dy + 5 ||
        (p.dy - center.dy).abs() > half.dx + half.dy + 5) {
      return null;
    }
    final v = local(p);
    final x = v.dx - v.dx.clamp(-half.dx, half.dx);
    final y = v.dy - v.dy.clamp(-half.dy, half.dy);
    final square = x * x + y * y;
    if (square >= 16) return null;
    if (square == 0) return Offset.zero;
    return Offset(c * x - s * y, s * x + c * y) / sqrt(square);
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
  bool allows(Offset p) => _contact(p) == null;
  Offset? _contact(Offset p) {
    final x = p.dx + 384, y = 256 - p.dy / 2;
    if (pow(p.dx / 419, 6) + pow((y - 307) / 229, 8) > .96) return Offset.zero;
    final b = _bridge.local(p);
    if (b.dx.abs() < span) {
      if (b.dy.abs() < _bridge.half.dy - 5) return null;
      if (b.dy.abs() < _bridge.half.dy + 5) {
        return Offset(-_bridge.s, _bridge.c);
      }
    }
    final river = 140 + .76 * (y - 110) + 17 * sin(y / 29) + 8 * sin(y / 12);
    if ((x - river).abs() < 27) return Offset.zero;
    for (final item in _blocks) {
      final normal = item.contact(p);
      if (normal != null) return normal;
    }
    return null;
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
      final normal = _contact(p + step);
      if (normal == null) {
        p += step;
      } else if (normal != Offset.zero) {
        final slide =
            step - normal * (step.dx * normal.dx + step.dy * normal.dy);
        // Avoid creeping sideways during a nearly head-on collision.
        if (slide.distanceSquared > .04 * step.distanceSquared &&
            allows(p + slide)) {
          p += slide;
        }
      } else if (step.dx != 0 && allows(p.translate(step.dx, 0))) {
        p = p.translate(step.dx, 0);
      } else if (step.dy != 0 && allows(p.translate(0, step.dy))) {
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
  double _stride = 0, _speed = 0;
  bool running = false, active = false;
  double? _recenterYaw;
  bool get settling => _recenterYaw != null;
  int frame = 0;
  double get height => paths.elevation(position);
  double scale(Size view) => min(view.height / 190, view.width / 115) * zoom;
  Offset target(Size view) =>
      position + _forward(yaw) * (.12 * view.height / scale(view) / sin(pitch));
  void stop() {
    stick = Offset.zero;
    running = false;
    _recenterYaw = null;
    _stopMotion();
  }

  void look(Offset delta, Size screen) {
    _recenterYaw = null;
    final turn = delta.dx * 1.4 * pi / screen.width;
    yaw += turn;

    pitch = (pitch + delta.dy * 1.7 / screen.height).clamp(.34, 1.05);
  }

  void magnify(double factor) => zoom = (zoom * factor).clamp(.65, 1.7);
  // The camera follows the position. A turn is always explicit so that
  // holding a direction, releasing it and tapping it again all agree.
  void recenter() {
    _recenterYaw = heading;
    zoom = 1;
    pitch = .56;
  }

  static const deadZone = .16;
  bool get stickActive => stick.distanceSquared > deadZone * deadZone;
  static Offset analog(Offset raw) {
    final distance = raw.distance;
    if (distance <= deadZone) return Offset.zero;
    final t = (min(1.0, distance) - deadZone) / (1 - deadZone);
    final axis = raw / distance;
    // Allow a little thumb drift on straight paths.
    final x = axis.dx.abs() < .09 ? 0.0 : axis.dx;
    final y = axis.dy.abs() < .09 ? 0.0 : axis.dy;
    final direction = Offset(x, y);
    return direction * ((.6 * t + .4 * t * t) / direction.distance);
  }

  void tick(double dt, Offset keys, bool sprint) {
    final input = keys == Offset.zero ? analog(stick) : keys;
    final strength = min(1.0, input.distance);
    final targetYaw = _recenterYaw;
    if (targetYaw != null) {
      final gap = _angle(targetYaw - yaw);
      if (gap.abs() < .002) {
        yaw = targetYaw;
        _recenterYaw = null;
      } else {
        yaw += (gap * (1 - exp(-9 * dt))).clamp(-5 * dt, 5 * dt);
      }
    }
    if (strength == 0) {
      _stopMotion();
      return;
    }
    final desired = yaw + atan2(-input.dx, -input.dy);
    heading += _angle(desired - heading) * (1 - exp(-19 * dt));
    final speed = (running || sprint ? 85.0 : 46.0) * strength;
    // A short press must respond immediately, while releasing the stick or
    // dropping out of a sprint must let the player stop accurately.
    if (_speed == 0) _speed = speed * .5;
    _speed += (speed - _speed) * (1 - exp(-(_speed > speed ? 25 : 15) * dt));
    final next = paths.move(position, _forward(desired) * (_speed * dt));
    final distance = (next - position).distance;
    position = next;
    _stride += distance;
    frame = distance < .001 ? 0 : 1 + (_stride / 3).floor() % 8;
  }

  void _stopMotion() {
    frame = 0;
    _speed = 0;
  }
}
