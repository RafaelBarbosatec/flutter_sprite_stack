import 'dart:math';
import 'dart:ui';

class Orbit {
  double yaw = 0, pitch = pi / 6, zoom = 1;
  Offset target = Offset.zero;
  bool playing = false, moving = false, dirty = true;

  void reset() {
    yaw = 0;
    pitch = pi / 6;
    zoom = 1;
    target = Offset.zero;
    playing = moving = false;
    dirty = true;
  }

  void magnify(double factor) {
    zoom = (zoom * factor).clamp(.48, 4);
    dirty = true;
  }

  double scale(Size view) => min(view.width / 768, view.height / 512) * zoom;

  void drag(Offset delta, Size view, {bool pan = false}) {
    playing = false;
    if (pan || moving) {
      final dx = -delta.dx / scale(view),
          dy = delta.dy / (scale(view) * sin(pitch));
      final x = target.dx + dx * cos(yaw) - dy * sin(yaw);
      final y = target.dy + dx * sin(yaw) + dy * cos(yaw);
      target = Offset(x.clamp(-400, 400), y.clamp(-540, 340));
    } else {
      yaw += delta.dx * 2 * pi / view.width;
      pitch = (pitch + delta.dy * 2 / view.height).clamp(.31, 1.36);
    }
    dirty = true;
  }
}
