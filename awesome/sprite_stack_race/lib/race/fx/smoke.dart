import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:bonfire/bonfire.dart';

import '../track/track.dart';

/// Tyre smoke, kept in one fixed pool.
///
/// Every puff is lit while a car locks its wheels, off the same rear contact
/// patches the skid marks come from. (It used to be exhaust smoke that
/// followed every car around, at ~75 puffs a second — and each puff was a
/// `ParticleSystemComponent` added to and removed from the game, ~150
/// component churns a second: own `Paint`, closures, particle objects, async
/// `onLoad`, priority insertion. That churn showed up as a hitch every few
/// seconds once the minimap and the skid marks had stopped costing anything.)
///
/// Now every puff is ten floats in a fixed-size pool owned by this single
/// component. Emitting allocates nothing, dying swaps the last puff into the
/// hole, and a frame costs one pass over the live puffs and one `drawRect`
/// each with a shared `Paint`.
class SmokeTrail extends GameComponent {
  SmokeTrail(Track track, {this.capacity = 160}) {
    // Bonfire's 4.3 render culling clips a component to its `cullingRect`,
    // which defaults to its own rect. With no size the component is a
    // zero-area box at the origin and never "visible" — the puffs were
    // simulated and never painted. Owning the whole map rect fixes that.
    size = track.mapSize;
  }

  /// Hard cap on puffs alive at once.
  ///
  /// A braking car puffs twice every 70 ms and a puff lives under a second:
  /// three cars braking together need ~60 slots at the very worst, so 160
  /// leaves room for a fuller grid without ever growing.
  final int capacity;

  /// Floats per puff.
  static const int _stride = 10;
  static const int _x = 0;
  static const int _y = 1;
  static const int _vx = 2;
  static const int _vy = 3;
  static const int _ax = 4;
  static const int _ay = 5;
  static const int _age = 6;
  static const int _life = 7;
  static const int _size = 8;
  static const int _grow = 9;

  late final Float32List _puffs = Float32List(capacity * _stride);

  int _count = 0;

  /// Puffs currently alive, never more than [capacity].
  int get puffCount => _count;

  /// Smoke paints above every car.
  ///
  /// Bonfire y-sorts components: a car's priority is
  /// `LayerPriority.getComponentPriority(bottom)` = 30 + its y in the world.
  /// The old per-puff component inherited the car's priority plus one; this
  /// pool is one component for the whole map, so it takes a priority above the
  /// lowest point of the map — otherwise it would sit in the map layer (20s)
  /// and the ground (21) would paint right over it.
  @override
  int get priority => LayerPriority.getComponentPriority(size.y.ceil() + 1);

  /// Emits one puff.
  ///
  /// Numbers are passed in rather than vectors so a caller does not have to
  /// allocate anything to feed the trail.
  void puff({
    required double x,
    required double y,
    required double vx,
    required double vy,
    required math.Random random,
    double intensity = 1,
  }) {
    // Full: overwrite the newest slot. The pool is sized for the worst case,
    // so this is a safety valve rather than a path the race ever takes.
    final index = _count < capacity ? _count++ : capacity - 1;
    final at = index * _stride;

    // Small puffs: rubber smoke is a thin wisp at the wheel, not a cloud.
    final startSize = 2 + random.nextInt(2) * 1.0;
    final grow = (4 + random.nextDouble() * 3) * (0.7 + intensity * 0.5);

    _puffs[at + _x] = x;
    _puffs[at + _y] = y;
    _puffs[at + _vx] = vx;
    _puffs[at + _vy] = vy;
    // Hot rubber smoke drifts up the screen while it slows down.
    _puffs[at + _ax] = -vx * 1.4;
    _puffs[at + _ay] = -18 - vy * 1.4;
    _puffs[at + _age] = 0;
    _puffs[at + _life] = 0.35 + random.nextDouble() * 0.35;
    _puffs[at + _size] = startSize;
    _puffs[at + _grow] = grow;
  }

  void clear() {
    _count = 0;
  }

  @override
  void update(double dt) {
    var i = 0;
    while (i < _count) {
      final at = i * _stride;
      final age = _puffs[at + _age] + dt;
      if (age >= _puffs[at + _life]) {
        _removeAt(i);
        // The last puff moved into this slot: look at it again next round.
        continue;
      }
      _puffs[at + _age] = age;
      _puffs[at + _x] += _puffs[at + _vx] * dt;
      _puffs[at + _y] += _puffs[at + _vy] * dt;
      _puffs[at + _vx] += _puffs[at + _ax] * dt;
      _puffs[at + _vy] += _puffs[at + _ay] * dt;
      i++;
    }
  }

  void _removeAt(int index) {
    final last = _count - 1;
    if (index != last) {
      final to = index * _stride;
      final from = last * _stride;
      for (var k = 0; k < _stride; k++) {
        _puffs[to + k] = _puffs[from + k];
      }
    }
    _count = last;
  }

  static final Paint _paint = Paint()..isAntiAlias = false;

  @override
  void render(Canvas canvas) {
    final count = _count;
    if (count == 0) return;

    // No layout yet (or no game, as in the tests): draw every puff. Off screen
    // there is nothing to reject against.
    final view = hasGameRef && gameRef.hasLayout
        ? gameRef.camera.visibleWorldRect
        : null;

    for (var i = 0; i < count; i++) {
      final at = i * _stride;
      final t = _puffs[at + _age] / _puffs[at + _life];
      final side =
          (_puffs[at + _size] + _puffs[at + _grow] * t).roundToDouble();
      if (side <= 0) continue;
      final cx = _puffs[at + _x];
      final cy = _puffs[at + _y];
      if (view != null) {
        final half = side / 2;
        if (cx + half < view.left ||
            cx - half > view.right ||
            cy + half < view.top ||
            cy - half > view.bottom) {
          continue;
        }
      }

      // Fade in 4 pixel-art steps, light grey at birth and darker as it
      // dissipates — the same look as the old per-puff particle.
      final alpha = switch (t) {
        < 0.25 => 0.85,
        < 0.5 => 0.62,
        < 0.75 => 0.38,
        _ => 0.18,
      };
      final tone = (236 - t * 46).round();
      _paint.color = Color.fromRGBO(tone, tone, tone + 6, alpha);
      canvas.drawRect(
        Rect.fromCenter(center: Offset(cx, cy), width: side, height: side),
        _paint,
      );
    }
  }
}
