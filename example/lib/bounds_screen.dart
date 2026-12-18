import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'demo_shadow.dart';

/// A circular track on a mosaic-tiled ground, with a playable region around it.
///
/// Two features share the stage:
///
/// * the floor is a [SpriteStackGroundTexture] sampled per cell, so the asphalt
///   and the grass read as pixel art instead of a flat fill;
/// * movement goes through [SpriteStackWorldBounds], so the car is slowed on the
///   grass (inside the soft band of the track), warned near the world edge and
///   finally clamped instead of driving off the map.
///
/// Drive with WASD / arrows. The HUD shows the world-bounds penetration, which
/// is the number a game would turn into friction, damage or a countdown.
class BoundsScreen extends StatefulWidget {
  const BoundsScreen({super.key});

  @override
  State<BoundsScreen> createState() => _BoundsScreenState();
}

class _BoundsScreenState extends State<BoundsScreen>
    with SingleTickerProviderStateMixin {
  static const _trackRadius = 300.0;
  static const _trackHalfWidth = 60.0;
  static const _kerbWidth = 10.0;

  /// The playable square, with 120 world units of soft band past the edge.
  static const _bounds = SpriteStackWorldBounds.rect(
    Rect.fromLTRB(-600, -600, 600, 600),
    softMargin: 120,
  );

  final SpriteStackCache _cache = SpriteStackCache();
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  final Set<LogicalKeyboardKey> _pressed = <LogicalKeyboardKey>{};
  final FocusNode _focus = FocusNode();

  late final SpriteStackScene _scene;
  late final Ticker _ticker;
  late final SpriteStackFollowCamera _follow;
  late final SpriteStackSceneObject _car;

  double _heading = math.pi / 2;
  double _speed = 0;
  Duration _lastElapsed = Duration.zero;
  bool _loading = true;
  String? _error;

  // Read by the HUD.
  double _trackOffset = 0;
  double _penetration = 0;
  bool _clamped = false;

  /// Which ground mode the demo is showing. Toggled from the app bar.
  bool _perspective = false;
  SpriteStackGroundTexture? _mosaicTexture;
  SpriteStackGroundTexture? _perspectiveTexture;

  /// The floor, built for the current mode.
  ///
  /// Both modes share the same camera, extent and colours, so toggling compares
  /// the surface treatment and nothing else. The window has to outrun what this
  /// camera can see: at pitch 1.1 the far ground is ~600 units past the eye.
  /// There is no fade on purpose — a steep camera keeps `depth` nearly constant
  /// across the floor, so a depth fade only fogs everything.
  SpriteStackGround _ground() => SpriteStackGround(
        extent: 900,
        step: 0,
        cellSize: 24,
        followCamera: true,
        texture: _perspective ? _perspectiveTexture : _mosaicTexture,
        textureMode: _perspective
            ? SpriteStackGroundTextureMode.perspective
            : SpriteStackGroundTextureMode.mosaic,
        // The perspective shader covers the whole plane, so per-cell colours do
        // not exist there; the whole map is baked into the texture instead.
        colorAt: _perspective ? null : _groundColor,
      );

  @override
  void initState() {
    super.initState();
    _mosaicTexture = _asphaltTexture();
    _scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        // Behind the car: the follow camera expects the sprite's yaw.
        yaw: _heading - math.pi / 2,
        pitch: 1.1,
        distance: 480,
        target: const SpriteStackPoint(_trackRadius, 0, 30),
      ),
      zoom: 1.2,
      sky: const SpriteStackSky(
        top: Color(0xFF070D16),
        horizon: Color(0xFF27435E),
        bottom: Color(0xFF16232F),
      ),
      ground: _ground(),
    );
    _follow = SpriteStackFollowCamera(
      lookAhead: 70,
      positionRate: 7,
      yawRate: 3,
      height: 26,
    );
    _ticker = createTicker(_tick)..start();
    _load();
  }

  /// A 16x16 asphalt tile: mid greys with grain and a few lighter cracks, so
  /// the mosaic reads as a road rather than flat colour.
  static SpriteStackGroundTexture _asphaltTexture() {
    const size = 16;
    final random = math.Random(7);
    final bytes = Uint8List(size * size * 4);
    for (var i = 0; i < size * size; i++) {
      final offset = i * 4;
      final grain = random.nextInt(34);
      final crack = random.nextInt(22) == 0 ? 52 : 0;
      final tone = 54 + grain + crack;
      bytes[offset] = tone;
      bytes[offset + 1] = tone + 4;
      bytes[offset + 2] = tone + 9;
      bytes[offset + 3] = 255;
    }
    return SpriteStackGroundTexture(
      width: size,
      height: size,
      rgba: bytes,
      // 384 / 16 = 24 world units per texel, exactly one ground cell, so every
      // cell samples its own texel instead of skipping some.
      tileSize: 384,
    );
  }

  /// Bakes the whole floor — track, kerbs, grass — into one image.
  ///
  /// 1024 px over the 1800-unit window is ~1.8 world units per texel: thirteen
  /// times finer than the 24-unit mosaic, for one draw call. A shipped game
  /// would bake at **one texel per world unit** (1800 x 1800) so the ground
  /// pixel grid matches the sprite art exactly; the demo keeps 1024 to stay
  /// light.
  static Future<SpriteStackGroundTexture> _bakeMap() async {
    const size = 1024;
    const extent = 900.0;
    final bytes = Uint8List(size * size * 4);
    for (var py = 0; py < size; py++) {
      final y = -extent + (py + 0.5) / size * extent * 2;
      for (var px = 0; px < size; px++) {
        final x = -extent + (px + 0.5) / size * extent * 2;
        // The grain is generated per texel, not per world unit: sampling a
        // 1-unit noise with a 1.8-unit texel turns the asphalt into white noise.
        final argb =
            (_groundColor(x, y) ?? Color(_asphaltAt(px, py))).toARGB32();
        final index = (py * size + px) * 4;
        bytes[index] = (argb >> 16) & 0xFF;
        bytes[index + 1] = (argb >> 8) & 0xFF;
        bytes[index + 2] = argb & 0xFF;
        bytes[index + 3] = (argb >> 24) & 0xFF;
      }
    }
    final image = await _decode(bytes, size, size);
    return SpriteStackGroundTexture(
      width: size,
      height: size,
      rgba: bytes,
      image: image,
      // The map covers -900..900 and repeats beyond it, so the window never
      // runs off the texture when the follow camera approaches the world edge.
      offset: const Offset(-900, -900),
      tileSize: extent * 2,
      repeat: true,
      // Mipmaps: the map is minified hard towards the horizon, and bilinear
      // sampling without them turns the asphalt grain back into shimmer.
      filterQuality: ui.FilterQuality.medium,
    );
  }

  /// Asphalt grain for the baked map, in the same tonal range as the mosaic
  /// tile. [px] and [py] are texel coordinates: the grain has to be generated
  /// at the resolution of the image, otherwise the bake undersamples it and the
  /// road comes out as white noise.
  static int _asphaltAt(int px, int py) {
    final noise = math.sin(px * 12.9898 + py * 78.233) * 43758.5453;
    final tone = 54 + (noise - noise.floorToDouble()) * 34;
    final v = tone.floor();
    return 0xFF000000 | (v << 16) | ((v + 4) << 8) | (v + 9);
  }

  static Future<ui.Image> _decode(Uint8List pixels, int width, int height) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  /// Distance from the track centreline, unsigned.
  static double _trackDistance(double x, double y) =>
      (math.sqrt(x * x + y * y) - _trackRadius).abs();

  /// Paints the kerb, the grass and the world-bounds marker on top of the
  /// asphalt texture. Returning `null` lets the texture show through — that is
  /// the asphalt itself.
  static Color? _groundColor(double x, double y) {
    final distance = _trackDistance(x, y);
    if (distance < _trackHalfWidth) return null; // textured asphalt
    if (distance < _trackHalfWidth + _kerbWidth) {
      // Red and white blocks around the circle.
      final angle = math.atan2(y, x);
      return (angle * 16).floor().isEven
          ? const Color(0xFFB23A3A)
          : const Color(0xFFD8D4CB);
    }

    // Outside the world edge, the marker turns from a warning band into a hard
    // red: the soft band is visible before the car is clamped.
    if (x.abs() > 600 || y.abs() > 600) {
      return (x.abs() > 720 || y.abs() > 720)
          ? const Color(0xFF7A1F1F)
          : const Color(0xFFB4711F);
    }
    if (x.abs() > 592 || y.abs() > 592) return const Color(0xFF8A5A1E);

    // Grass: two tones with a slow wave, so the ground is not a flat green.
    final wave = math.sin(x * 0.035) * math.cos(y * 0.031);
    return Color.lerp(
      const Color(0xFF2F5C3B),
      const Color(0xFF3B6B46),
      (wave + 1) / 2,
    );
  }

  Future<void> _load() async {
    try {
      final car = await _cache.load('sprites/car/slices.png', sliceCount: 15);
      final tree = await _cache.load('sprites/tree/slices.png', sliceCount: 43);
      final house =
          await _cache.load('sprites/house/slices.png', sliceCount: 29);
      if (!mounted) return;
      _car = SpriteStackSceneObject(
        shadowColor: kDemoShadow,
        stack: car,
        position: const SpriteStackPoint(_trackRadius, 0, 0),
        yaw: _heading - math.pi / 2,
        scale: 0.9,
      );
      _scene.objects.addAll([
        _car,
        _tree(tree, -40, -455, 0.4),
        _tree(tree, 455, 40, 1.9),
        _tree(tree, 30, 470, 2.7),
        _tree(tree, -470, -30, 0.9),
        SpriteStackSceneObject(
          shadowColor: kDemoShadow,
          stack: house,
          position: const SpriteStackPoint(-420, 190, 0),
          yaw: 0.6,
          collider: const SpriteStackCollider(size: Size(70, 60), height: 90),
        ),
      ]);
      _perspectiveTexture = await _bakeMap();
      if (!mounted) return;
      // Start showing the freshly baked map; the toggle switches back.
      if (_perspective) _scene.ground = _ground();
      setState(() => _loading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  SpriteStackSceneObject _tree(
      SpriteStack stack, double x, double y, double yaw) {
    return SpriteStackSceneObject(
      shadowColor: kDemoShadow,
      stack: stack,
      position: SpriteStackPoint(x, y, 0),
      yaw: yaw,
      collider: const SpriteStackCollider(size: Size(34, 34), height: 60),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      _pressed.remove(event.logicalKey);
    } else {
      _pressed.add(event.logicalKey);
    }
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.keyR) {
      _reset();
    }
    return KeyEventResult.handled;
  }

  void _reset() {
    if (_loading) return;
    _heading = math.pi / 2;
    _speed = 0;
    _car
      ..position = const SpriteStackPoint(_trackRadius, 0, 0)
      ..yaw = _heading - math.pi / 2;
  }

  bool _held(LogicalKeyboardKey key) => _pressed.contains(key);

  void _drive(double dt) {
    final forward =
        _held(LogicalKeyboardKey.keyW) || _held(LogicalKeyboardKey.arrowUp);
    final back =
        _held(LogicalKeyboardKey.keyS) || _held(LogicalKeyboardKey.arrowDown);
    final left =
        _held(LogicalKeyboardKey.keyA) || _held(LogicalKeyboardKey.arrowLeft);
    final right =
        _held(LogicalKeyboardKey.keyD) || _held(LogicalKeyboardKey.arrowRight);

    final onGrass =
        _trackDistance(_car.position.x, _car.position.y) > _trackHalfWidth;
    final grip = onGrass ? 2.6 : 1.0;
    final maxSpeed = onGrass ? 190.0 : 430.0;

    if (forward) {
      _speed += 380 * dt;
    } else if (back) {
      _speed -= 300 * dt;
    } else {
      _speed -= _speed * 1.6 * grip * dt;
    }
    _speed = _speed.clamp(-140.0, maxSpeed).toDouble();

    if (left != right && _speed.abs() > 4) {
      final authority = (_speed.abs() / 430).clamp(0.25, 1.0).toDouble();
      // `move`'s screen right is forward x up, which is (sin, -cos) of the
      // heading: increasing the heading turns left on screen. So steering right
      // has to decrease it.
      _heading -=
          (left ? -1 : 1) * 2.1 * authority * dt * (_speed < 0 ? -1 : 1);
    }

    final step = Offset(math.cos(_heading), math.sin(_heading)) * (_speed * dt);
    final moved = _scene.move(
      _car.position,
      delta: step,
      radius: 13,
      ignore: _car,
      bounds: _bounds,
    );
    if (moved.clampedToBounds) _speed *= 0.35;
    _car.position = moved.position;

    // The sprite follows the heading, never the step: deriving it from the
    // movement delta flips the car 180 degrees when reversing, and the chase
    // camera then swings around to the other side — which reads as "reverse is
    // forward".
    _car.yaw = SpriteStackFollowCamera.approachAngle(
      _car.yaw,
      _heading - math.pi / 2,
      1 - math.exp(-10 * dt),
    );

    final contact = moved.bounds;
    _trackOffset = _trackDistance(_car.position.x, _car.position.y);
    _penetration = contact?.penetration ?? 0;
    // About the move, not the final position: a move stopped by the edge ends
    // *on* it, where the result's own `clamped` is already false.
    _clamped = moved.clampedToBounds;
  }

  void _tick(Duration elapsed) {
    final dt = _lastElapsed == Duration.zero
        ? 0.0
        : (elapsed - _lastElapsed).inMicroseconds / 1000000;
    _lastElapsed = elapsed;
    if (_loading || dt <= 0) {
      _frame.value++;
      return;
    }

    _drive(dt);
    _follow.update(
      _scene.camera,
      subject: _car.position,
      yaw: _car.yaw,
      velocity: SpriteStackPoint(
        // `abs` on purpose: look-ahead is about where the nose points, not
        // where the car is travelling, so reversing does not swing the camera.
        math.cos(_heading) * _speed.abs(),
        math.sin(_heading) * _speed.abs(),
        0,
      ),
      dt: dt,
    );
    // Clock: keeps StackMotion and sprite animations running without a ticker
    // per prop.
    _scene.update(dt);
    _frame.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _focus.dispose();
    _frame.dispose();
    _cache.clear();
    super.dispose();
  }

  void _toggleGround() {
    // The baked map is ready only after loading; before that, stay on mosaic.
    if (!_perspective && _perspectiveTexture == null) return;
    setState(() {
      _perspective = !_perspective;
      _scene.ground = _ground();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('World bounds + ground'),
        actions: [
          IconButton(
            tooltip: _perspective
                ? 'Ground: perspective · tap for mosaic'
                : 'Ground: mosaic · tap for perspective',
            icon: Icon(_perspective ? Icons.texture : Icons.grid_on),
            onPressed: _toggleGround,
          ),
        ],
      ),
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _focus.requestFocus,
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _ScenePainter(_scene, _frame),
                  ),
                ),
              ),
              if (_loading)
                const Center(child: CircularProgressIndicator())
              else if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                ),
              Positioned(
                left: 12,
                top: 12,
                child: ValueListenableBuilder<int>(
                  valueListenable: _frame,
                  builder: (context, _, __) => _hud(),
                ),
              ),
              const Positioned(
                left: 12,
                bottom: 12,
                child: Text(
                  'WASD / arrows · R to reset',
                  style: TextStyle(fontSize: 11, color: Colors.white54),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hud() {
    final state = _penetration <= 0
        ? 'inside'
        : _clamped
            ? 'CLAMPED'
            : 'soft band ${_penetration.toStringAsFixed(0)}';
    final stateColor = _penetration <= 0
        ? Colors.greenAccent
        : _clamped
            ? Colors.redAccent
            : Colors.orangeAccent;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${(_speed.abs() * 3.6).toStringAsFixed(0)} km/h'
            '${_trackOffset > _trackHalfWidth ? '  ·  on grass' : ''}',
            style: const TextStyle(
              fontSize: 13,
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'bounds: $state',
            style: TextStyle(fontSize: 11, color: stateColor),
          ),
          const SizedBox(height: 2),
          Text(
            _perspective
                ? 'ground: perspective · 1.8 u/texel · 1 draw'
                : 'ground: mosaic · 24 u/cell · 5625 cells',
            style: const TextStyle(fontSize: 10, color: Colors.white54),
          ),
        ],
      ),
    );
  }
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.scene, Listenable repaint) : super(repaint: repaint);

  final SpriteStackScene scene;

  @override
  void paint(Canvas canvas, Size size) => scene.paint(canvas, size);

  @override
  bool shouldRepaint(covariant _ScenePainter oldDelegate) =>
      oldDelegate.scene != scene;
}
