import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'sprite_stack.dart';
import 'sprite_stack_camera.dart';
import 'sprite_stack_point.dart';
import 'slice_cut.dart';

/// A snapshot of one live particle, for tests, tooling and custom painters.
///
/// The system itself keeps its state in typed arrays and never allocates one of
/// these while painting; [SpriteStackParticleSystem.particleAt] builds one on
/// demand.
class SpriteStackParticle {
  const SpriteStackParticle({
    required this.position,
    required this.velocity,
    required this.age,
    required this.life,
    required this.size,
    required this.color,
    required this.angle,
    required this.stack,
    required this.frame,
    this.fadeIn = 0,
    this.fadeOut = 0,
  });

  /// World position, in scene units (`z` is up).
  final SpriteStackPoint position;

  /// World velocity, in units per second.
  final SpriteStackPoint velocity;

  /// Seconds lived, and the lifetime it was born with.
  final double age;
  final double life;

  /// Current size: art pixels for a pixel particle, scale for a stack one.
  final double size;

  /// Current colour, with the fade envelope already in its alpha.
  final Color color;

  /// Current rotation: screen-space radians for a pixel particle, a yaw offset
  /// around the vertical for a stack one.
  final double angle;

  /// The stack this particle draws, or `null` for a pixel particle.
  final SpriteStack? stack;

  /// The frame of [stack] drawn (stack particles only).
  final int frame;

  /// Fade-in and fade-out, as fractions of the lifetime, as passed to
  /// [SpriteStackParticleSystem.emit]. A pixel particle's alpha runs over the
  /// envelope they describe (already folded into [color]); a stack particle
  /// dissolves its top slices over [fadeOut] instead, and a tool that draws
  /// particles itself needs both numbers to reproduce either.
  final double fadeIn;
  final double fadeOut;

  /// Where in its life the particle is, `0` at birth to `1` at death.
  double get progress => life <= 0 ? 1 : (age / life).clamp(0.0, 1.0);

  @override
  String toString() =>
      'SpriteStackParticle(pos ${position.x.toStringAsFixed(1)}, '
      '${position.y.toStringAsFixed(1)}, ${position.z.toStringAsFixed(1)} · '
      'age ${age.toStringAsFixed(2)}/${life.toStringAsFixed(2)})';
}

/// A pool of short-lived particles drawn inside a [SpriteStackScene].
///
/// Two kinds of particle share one pool:
///
/// * **pixel particles** (the default) are squares of [SpriteStackParticleSystem.emit]
///   `size` art pixels, tinted by `color` and snapped to the art-pixel grid.
///   No atlas, no image: the colour *is* the particle. Use them for sparks,
///   dust, rain, embers — 2000 of them are 2000 small rectangles.
/// * **stack particles** carry a [SpriteStack] (and a `frame`) and are drawn
///   like a tiny prop: world-aligned, at the camera's yaw, with the particle's
///   size as the art scale. Use them for leaves, petals, or puffs built out of
///   a 3-slice stack. A stack particle dissolves from its top slice during its
///   fade-out instead of lowering an alpha — the pixel look survives.
///
/// The system is a simulation: fixed [capacity] slots in typed arrays, a
/// seeded [math.Random], a gravity vector and a drag, updated with
/// [update] and painted in depth order by the scene ([SpriteStackScene.particles]).
/// Particles are emitted with [emit] — a single particle, a whole burst — and a
/// continuous emitter is that call in an accumulator:
///
/// ```dart
/// final smoke = SpriteStackParticleSystem(
///   capacity: 256,
///   gravity: const SpriteStackPoint(0, 0, 26), // rises, so gravity is up
///   drag: 0.6,
/// );
/// scene.particles = smoke;
///
/// var carry = 0.0;
/// void tick(double dt) {
///   carry += 30 * dt;                       // 30 puffs a second
///   while (carry >= 1) {
///     carry -= 1;
///     smoke.emit(
///       position: campfire,
///       velocity: const SpriteStackPoint(10, 0, 0),
///       scatter: 8, spread: 0.5,
///       color: const Color(0xFFBFB4A8), endColor: const Color(0x009A9088),
///       size: 3, endSize: 6,
///       life: 1.8, fadeOut: 0.5,
///     );
///   }
///   scene.update(dt);
/// }
/// ```
///
/// Every particle is depth-sorted against the scene's props: smoke behind a
/// house stays behind it. [SpriteStackScene.stats] counts them in
/// `particles`.
class SpriteStackParticleSystem {
  SpriteStackParticleSystem({
    int capacity = 512,
    int seed = 1,
    this.gravity = const SpriteStackPoint(0, 0, 0),
    this.drag = 0,
  })  : assert(capacity > 0, 'capacity must be positive'),
        _capacity = capacity,
        _random = math.Random(seed),
        _x = Float32List(capacity),
        _y = Float32List(capacity),
        _z = Float32List(capacity),
        _vx = Float32List(capacity),
        _vy = Float32List(capacity),
        _vz = Float32List(capacity),
        _age = Float32List(capacity),
        _life = Float32List(capacity),
        _size0 = Float32List(capacity),
        _size1 = Float32List(capacity),
        _spin = Float32List(capacity),
        _angle = Float32List(capacity),
        _fadeIn = Float32List(capacity),
        _fadeOut = Float32List(capacity),
        _color0 = Int32List(capacity),
        _color1 = Int32List(capacity),
        _frame = Int32List(capacity),
        _stack = List<SpriteStack?>.filled(capacity, null),
        _screenX = Float32List(capacity),
        _screenY = Float32List(capacity),
        _screenScale = Float32List(capacity),
        _depth = Float64List(capacity);

  /// How many particles the pool holds. Fixed at construction.
  final int _capacity;
  int get capacity => _capacity;

  final math.Random _random;

  /// Acceleration applied to every particle, in units per second squared. `z`
  /// is up, so a falling particle wants a negative `z`; a smoke plume that
  /// rises can be had with a positive one.
  SpriteStackPoint gravity;

  /// Exponential speed decay per second: `v *= exp(-drag * dt)`. `0` keeps the
  /// velocity constant.
  double drag;

  /// A paused system does not advance in [update] (the scene still draws what
  /// is on screen).
  bool paused = false;

  /// Live particles, `0..capacity`.
  int get count => _count;
  int _count = 0;

  /// Whether nothing is alive.
  bool get isEmpty => _count == 0;

  /// Bumped whenever the simulation changes; the scene's still-frame cache
  /// hashes it so a paused, unchanged system still caches and a moving one
  /// never replays a stale frame.
  int get revision => _revision;
  int _revision = 0;

  int _nextSlot = 0;

  final Float32List _x;
  final Float32List _y;
  final Float32List _z;
  final Float32List _vx;
  final Float32List _vy;
  final Float32List _vz;
  final Float32List _age;
  final Float32List _life;
  final Float32List _size0;
  final Float32List _size1;
  final Float32List _spin;
  final Float32List _angle;
  final Float32List _fadeIn;
  final Float32List _fadeOut;
  final Int32List _color0;
  final Int32List _color1;
  final Int32List _frame;
  final List<SpriteStack?> _stack;

  // Per-frame projection scratch, reused across frames.
  final Float32List _screenX;
  final Float32List _screenY;
  final Float32List _screenScale;
  final Float64List _depth;
  final List<int> _order = <int>[];
  SpriteStackCamera? _frameCamera;
  int _prepared = 0;
  int _cursor = 0;

  /// Emits [count] particles at [position].
  ///
  /// [velocity] is added to every particle and, when it is not zero, sets the
  /// axis of the emission cone (straight up otherwise). [scatter] is the top
  /// speed of a random kick inside that cone, [spread] its half-angle in
  /// radians (`pi` is a full sphere) — so a burst upward is
  /// `velocity: up, scatter: 60, spread: 0.6`, and an omnidirectional burst is
  /// `scatter: 70, spread: math.pi`. [radius] scatters the spawn point over a
  /// disc on the ground plane; [speedJitter], [lifeJitter], [sizeJitter] and
  /// [spinJitter] are fractions (`0` makes that the same for every particle).
  ///
  /// A particle with a [stack] is a stack particle: [size] and [endSize] are
  /// its art scale (default is `1`, not `2`), [color]/[endColor] are ignored
  /// and the fade-out dissolves slices instead of alpha. Without a [stack],
  /// [size] and [endSize] are art pixels and [color]/[endColor] tint the
  /// square; [fadeIn] and [fadeOut] are fractions of the lifetime, and the
  /// alpha envelope runs over the pooled colour.
  ///
  /// When the pool is full the slot at the round-robin cursor is recycled, so
  /// the oldest emission is the one that goes.
  void emit({
    required SpriteStackPoint position,
    int count = 1,
    SpriteStackPoint velocity = const SpriteStackPoint(0, 0, 0),
    double scatter = 0,
    double spread = 0,
    double radius = 0,
    double life = 1.2,
    double lifeJitter = 0.25,
    double size = 2,
    double? endSize,
    double sizeJitter = 0,
    double speedJitter = 0.3,
    double spin = 0,
    double spinJitter = 0,
    Color color = const Color(0xFFFFFFFF),
    Color? endColor,
    double fadeIn = 0.1,
    double fadeOut = 0.3,
    SpriteStack? stack,
    int frame = 0,
  }) {
    if (count <= 0 || life <= 0) return;
    final axis = velocity.length > 1e-9
        ? velocity.normalized
        : const SpriteStackPoint(0, 0, 1);
    final c0 = color.toARGB32();
    final c1 = (endColor ?? color).toARGB32();
    final end = endSize ?? size;
    for (var i = 0; i < count; i++) {
      final slot = _allocate();
      var px = position.x;
      var py = position.y;
      if (radius > 0) {
        final r = radius * math.sqrt(_random.nextDouble());
        final a = _random.nextDouble() * 2 * math.pi;
        px += math.cos(a) * r;
        py += math.sin(a) * r;
      }
      final kick = scatter * (1 - speedJitter * _random.nextDouble());
      final direction = _cone(axis, spread);
      _x[slot] = px;
      _y[slot] = py;
      _z[slot] = position.z;
      _vx[slot] = velocity.x + direction.x * kick;
      _vy[slot] = velocity.y + direction.y * kick;
      _vz[slot] = velocity.z + direction.z * kick;
      _age[slot] = 0;
      _life[slot] = life * (1 - lifeJitter * _random.nextDouble());
      final s0 = math.max(0.01, size * (1 - sizeJitter * _random.nextDouble()));
      final s1 = math.max(0.01, end * (1 - sizeJitter * _random.nextDouble()));
      _size0[slot] = s0;
      _size1[slot] = s1;
      _spin[slot] = spin * (1 - spinJitter * _random.nextDouble());
      _angle[slot] = 0;
      _fadeIn[slot] = fadeIn.clamp(0.0, 1.0);
      _fadeOut[slot] = fadeOut.clamp(0.0, 1.0);
      _color0[slot] = c0;
      _color1[slot] = c1;
      _frame[slot] = frame;
      _stack[slot] = stack;
    }
    _revision++;
  }

  /// Kills every particle. The pool keeps its memory.
  void clear() {
    _count = 0;
    _nextSlot = 0;
    _prepared = 0;
    _cursor = 0;
    _revision++;
  }

  /// Advances the simulation by [dt] seconds.
  void update(double dt) {
    if (paused || !dt.isFinite || dt <= 0) return;
    _revision++;
    final damping = drag <= 0 ? 1.0 : math.exp(-drag * dt);
    final gx = gravity.x * dt;
    final gy = gravity.y * dt;
    final gz = gravity.z * dt;
    var i = 0;
    while (i < _count) {
      final age = _age[i] + dt;
      if (age >= _life[i]) {
        _removeAt(i);
        continue;
      }
      _age[i] = age;
      final vx = (_vx[i] + gx) * damping;
      final vy = (_vy[i] + gy) * damping;
      final vz = (_vz[i] + gz) * damping;
      _vx[i] = vx;
      _vy[i] = vy;
      _vz[i] = vz;
      _x[i] += vx * dt;
      _y[i] += vy * dt;
      _z[i] += vz * dt;
      _angle[i] += _spin[i] * dt;
      i++;
    }
  }

  /// A snapshot of the live particle at [index] (`0 .. count - 1`).
  SpriteStackParticle particleAt(int index) {
    RangeError.checkValidIndex(index, null, 'index', _count);
    final t = _progress(index);
    return SpriteStackParticle(
      position: SpriteStackPoint(_x[index], _y[index], _z[index]),
      velocity: SpriteStackPoint(_vx[index], _vy[index], _vz[index]),
      age: _age[index],
      life: _life[index],
      size: _lerp(_size0[index], _size1[index], t),
      color: Color(_argbAt(index)),
      angle: _angle[index],
      stack: _stack[index],
      frame: _frame[index],
      fadeIn: _fadeIn[index],
      fadeOut: _fadeOut[index],
    );
  }

  /// Projects the particles for [size] and sorts them far to near. The scene
  /// calls this once per paint, then [paintFarTo] as it walks its props.
  void beginFrame(SpriteStackCamera camera, double zoom, Size size) {
    _frameCamera = camera;
    _order.clear();
    _prepared = 0;
    _cursor = 0;
    if (_count == 0 || size.isEmpty) return;
    final basis = camera.basis;
    final eye = basis.eye;
    final forward = basis.forward;
    final right = basis.right;
    final up = basis.up;
    final halfWidth = size.width / 2;
    final halfHeight = size.height / 2;
    for (var i = 0; i < _count; i++) {
      final rx = _x[i] - eye.x;
      final ry = _y[i] - eye.y;
      final rz = _z[i] - eye.z;
      final depth = rx * forward.x + ry * forward.y + rz * forward.z;
      if (depth < camera.near) continue;
      final scale = zoom * camera.distance / depth;
      final sx =
          halfWidth + (rx * right.x + ry * right.y + rz * right.z) * scale;
      final sy = halfHeight - (rx * up.x + ry * up.y + rz * up.z) * scale;
      // Coarse culling with room for the largest particle (a stack can be
      // bigger than its art scale; 64 px of slack is plenty at art sizes).
      if (sx < -64 ||
          sy < -64 ||
          sx > size.width + 64 ||
          sy > size.height + 64) {
        continue;
      }
      _screenX[i] = sx;
      _screenY[i] = sy;
      _screenScale[i] = scale;
      _depth[i] = depth;
      _order.add(i);
    }
    _order.sort((a, b) => _depth[b].compareTo(_depth[a]));
    _prepared = _order.length;
  }

  /// Paints every prepared particle that is behind (or exactly at) [beforeDepth]
  /// and returns how many it painted.
  ///
  /// The scene calls this once before each prop with that prop's depth, and a
  /// last time with `double.negativeInfinity` after the props: particles and
  /// props then share one depth order.
  int paintFarTo(Canvas canvas, double beforeDepth) {
    var painted = 0;
    final camera = _frameCamera;
    if (camera == null) return 0;
    while (_cursor < _prepared && _depth[_order[_cursor]] >= beforeDepth) {
      _paintParticle(canvas, camera, _order[_cursor]);
      _cursor++;
      painted++;
    }
    return painted;
  }

  /// Paints the particles on their own, in depth order, without the props of a
  /// scene. Inside a [SpriteStackScene] the scene calls [beginFrame] /
  /// [paintFarTo] itself.
  void paint(Canvas canvas, SpriteStackCamera camera, double zoom, Size size) {
    beginFrame(camera, zoom, size);
    paintFarTo(canvas, double.negativeInfinity);
  }

  void _paintParticle(Canvas canvas, SpriteStackCamera camera, int i) {
    final sx = _screenX[i];
    final sy = _screenY[i];
    final scale = _screenScale[i];
    final t = _progress(i);
    final size = _lerp(_size0[i], _size1[i], t);
    final stack = _stack[i];
    if (stack == null) {
      final pixels = math.max(1.0, size * scale);
      final paint = Paint()..color = Color(_argbAt(i));
      if (_angle[i] == 0) {
        // Snap to the target pixel grid: the square keeps its hard edges and
        // does not shimmer as it drifts.
        final w = pixels.roundToDouble();
        canvas.drawRect(
          Rect.fromLTWH(
            (sx - w / 2).roundToDouble(),
            (sy - w / 2).roundToDouble(),
            w,
            w,
          ),
          paint,
        );
      } else {
        canvas.save();
        canvas.translate(sx, sy);
        canvas.rotate(_angle[i]);
        final half = pixels / 2;
        canvas.drawRect(Rect.fromLTRB(-half, -half, half, half), paint);
        canvas.restore();
      }
      return;
    }
    final sliceCount = stack.sliceCount;
    if (sliceCount == 0) return;
    final fadeOut = _fadeOut[i];
    SliceCut? cut;
    if (fadeOut > 0 && t > 1 - fadeOut) {
      final remaining = ((1 - t) / fadeOut).clamp(0.0, 1.0);
      cut = SliceCut(top: sliceCount * remaining);
    }
    stack.render(
      canvas,
      position: Offset(sx, sy),
      yaw: camera.yaw + math.pi + _angle[i],
      pitch: camera.pitch,
      scale: scale * size,
      frame: _frame[i],
      cut: cut,
      outline: false,
      shadow: SpriteStackShadowMode.none,
      pixelSnap: true,
      anchor: SpriteStackAnchor.footprintCentre,
    );
  }

  int _argbAt(int i) {
    final t = _progress(i);
    final a0 = (_color0[i] >> 24) & 0xFF;
    final r0 = (_color0[i] >> 16) & 0xFF;
    final g0 = (_color0[i] >> 8) & 0xFF;
    final b0 = _color0[i] & 0xFF;
    final a1 = (_color1[i] >> 24) & 0xFF;
    final r1 = (_color1[i] >> 16) & 0xFF;
    final g1 = (_color1[i] >> 8) & 0xFF;
    final b1 = _color1[i] & 0xFF;
    final r = (r0 + (r1 - r0) * t).round();
    final g = (g0 + (g1 - g0) * t).round();
    final b = (b0 + (b1 - b0) * t).round();
    final a = ((a0 + (a1 - a0) * t) * _envelope(i)).round().clamp(0, 255);
    return (a << 24) | (r << 16) | (g << 8) | b;
  }

  /// Fade in over [fadeIn] and out over [fadeOut], both fractions of the life.
  double _envelope(int i) {
    final life = _life[i];
    if (life <= 0) return 0;
    final t = (_age[i] / life).clamp(0.0, 1.0);
    var a = 1.0;
    final fadeIn = _fadeIn[i];
    final fadeOut = _fadeOut[i];
    if (fadeIn > 0 && t < fadeIn) a = t / fadeIn;
    if (fadeOut > 0 && t > 1 - fadeOut) {
      a = math.min(a, (1 - t) / fadeOut);
    }
    return a.clamp(0.0, 1.0);
  }

  double _progress(int i) {
    final life = _life[i];
    return life <= 0 ? 1 : (_age[i] / life).clamp(0.0, 1.0);
  }

  /// A random unit direction inside a cone of half-angle [spread] around
  /// [axis].
  SpriteStackPoint _cone(SpriteStackPoint axis, double spread) {
    if (spread <= 0) return axis;
    final reference = axis.z.abs() < 0.9
        ? const SpriteStackPoint(0, 0, 1)
        : const SpriteStackPoint(1, 0, 0);
    final u = axis.cross(reference).normalized;
    final v = axis.cross(u).normalized;
    final theta = spread * math.sqrt(_random.nextDouble());
    final phi = _random.nextDouble() * 2 * math.pi;
    final sinTheta = math.sin(theta);
    return axis * math.cos(theta) +
        u * (sinTheta * math.cos(phi)) +
        v * (sinTheta * math.sin(phi));
  }

  int _allocate() {
    if (_count < _capacity) return _count++;
    final slot = _nextSlot;
    _nextSlot = (_nextSlot + 1) % _capacity;
    return slot;
  }

  /// Drops particle [i] by moving the last live one into its slot.
  void _removeAt(int i) {
    final last = --_count;
    if (i != last) _copy(last, i);
  }

  void _copy(int from, int to) {
    _x[to] = _x[from];
    _y[to] = _y[from];
    _z[to] = _z[from];
    _vx[to] = _vx[from];
    _vy[to] = _vy[from];
    _vz[to] = _vz[from];
    _age[to] = _age[from];
    _life[to] = _life[from];
    _size0[to] = _size0[from];
    _size1[to] = _size1[from];
    _spin[to] = _spin[from];
    _angle[to] = _angle[from];
    _fadeIn[to] = _fadeIn[from];
    _fadeOut[to] = _fadeOut[from];
    _color0[to] = _color0[from];
    _color1[to] = _color1[from];
    _frame[to] = _frame[from];
    _stack[to] = _stack[from];
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;
}
