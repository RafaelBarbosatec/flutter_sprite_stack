import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// Interlagos drawn as a **perspective ground texture**.
///
/// The whole circuit — asphalt, kerbs, run-off, grass, lake and the pit lane —
/// is baked once into a 2000×2000 image and painted as one textured mesh by
/// [SpriteStackGroundTextureMode.perspective]. At 2000 texels over a 2000-unit
/// world that is **one texel per world unit**, so the floor and the sprite art
/// share the same pixel grid: no mosaic cells, no per-cell colour lookups, one
/// draw call.
///
/// Drive with WASD / arrows. The map button in the app bar pulls the camera up
/// so the whole lap is visible — the same texture, just seen from above.
class InterlagosScreen extends StatefulWidget {
  const InterlagosScreen({super.key});

  @override
  State<InterlagosScreen> createState() => _InterlagosScreenState();
}

class _InterlagosScreenState extends State<InterlagosScreen>
    with SingleTickerProviderStateMixin {
  /// World units are metres: the circuit sits in a 2000 m square.
  static const _worldExtent = 1000.0;

  /// One texel per metre. The map covers -1000..1000 on both axes.
  static const _mapPixels = 2000;

  /// Track width in metres (Interlagos is 12–15 m; slightly wide reads better).
  static const _trackWidth = 16.0;

  static const _bounds = SpriteStackWorldBounds.rect(
    Rect.fromLTRB(-920, -920, 920, 920),
    softMargin: 60,
  );

  final SpriteStackCache _cache = SpriteStackCache();
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  final Set<LogicalKeyboardKey> _pressed = <LogicalKeyboardKey>{};
  final FocusNode _focus = FocusNode();

  late final SpriteStackScene _scene;
  late final SpriteStackFollowCamera _follow;
  late final SpriteStackSceneObject _car;
  late final Ticker _ticker;

  SpriteStackGroundTexture? _texture;
  double _heading = 0;
  double _speed = 0;
  Duration _lastElapsed = Duration.zero;
  bool _loading = true;
  bool _mapView = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: 0,
        pitch: 1.05,
        distance: 45,
        target: const SpriteStackPoint(0, 0, 4),
      ),
      zoom: 9,
      sky: const SpriteStackSky(
        top: Color(0xFF0A1622),
        horizon: Color(0xFF3C6376),
        bottom: Color(0xFF25352D),
      ),
      ground: const SpriteStackGround(
        extent: _worldExtent,
        step: 0,
        fill: Color(0xFF2A3A2C),
      ),
    );
    _follow = SpriteStackFollowCamera(
      lookAhead: 12,
      positionRate: 6,
      yawRate: 3,
      height: 4,
    );
    _ticker = createTicker(_tick)..start();
    _load();
  }

  Future<void> _load() async {
    try {
      final car = await _cache.load('sprites/car/slices.png', sliceCount: 15);
      final tree = await _cache.load('sprites/tree/slices.png', sliceCount: 43);
      final image = await _bakeCircuit();
      if (!mounted) return;

      _texture = SpriteStackGroundTexture.image(
        image,
        tileSize: _worldExtent * 2,
        offset: const Offset(-_worldExtent, -_worldExtent),
        repeat: false,
        filterQuality: ui.FilterQuality.medium,
      );

      // Start on the pit straight, pointing up it (towards the Senna S).
      final route = _interlagosRoute();
      final start = route[2];
      final next = route[3];
      _heading = math.atan2(next.dy - start.dy, next.dx - start.dx);
      _car = SpriteStackSceneObject(
        stack: car,
        position: SpriteStackPoint(start.dx, start.dy, 0),
        yaw: _heading - math.pi / 2,
        scale: 0.16,
      );

      _scene.objects.addAll([
        _car,
        for (final (x, y, yaw, scale) in const [
          (-620.0, -540.0, 0.4, 0.5),
          (-760.0, 140.0, 1.9, 0.6),
          (-430.0, 690.0, 2.7, 0.45),
          (520.0, 700.0, 0.9, 0.5),
          (790.0, 300.0, 1.4, 0.55),
          (650.0, -640.0, 2.2, 0.5),
          (140.0, -760.0, 0.2, 0.4),
          (-180.0, 520.0, 3.0, 0.45),
        ])
          SpriteStackSceneObject(
            stack: tree,
            position: SpriteStackPoint(x, y, 0),
            yaw: yaw,
            scale: scale,
          ),
      ]);

      _scene.ground = SpriteStackGround(
        extent: _worldExtent,
        step: 0,
        fill: const Color(0xFF2A3A2C),
        texture: _texture,
        textureMode: SpriteStackGroundTextureMode.perspective,
      );
      setState(() => _loading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  /// Bakes the whole circuit into one image.
  ///
  /// The drawing happens in world coordinates (1 canvas pixel = 1 world metre),
  /// which is exactly the mapping the shader expects with `tileSize` = 2000 and
  /// `offset` = (-1000, -1000). The route is hand-traced from an aerial photo of
  /// the Autódromo José Carlos Pace: the long pit straight runs bottom-right to
  /// top-left, the Senna S sits at the top left, the Sol curve closes the top,
  /// and the Mergulho/Junção pair ends the lap.
  static Future<ui.Image> _bakeCircuit() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    // World (-1000,-1000) lands on texture pixel (0,0).
    canvas.translate(_worldExtent, _worldExtent);

    final world = Rect.fromLTWH(
      -_worldExtent,
      -_worldExtent,
      _worldExtent * 2,
      _worldExtent * 2,
    );
    canvas.drawRect(world, Paint()..color = const Color(0xFF4C6B4F));

    // Grass variation: soft blotches instead of a flat fill.
    final random = math.Random(11);
    for (var i = 0; i < 460; i++) {
      final centre = Offset(
        -_worldExtent + random.nextDouble() * _worldExtent * 2,
        -_worldExtent + random.nextDouble() * _worldExtent * 2,
      );
      final radius = 18 + random.nextDouble() * 80;
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..color = random.nextBool()
              ? const Color(0x14324D35)
              : const Color(0x14102718),
      );
    }

    // The lake beside the circuit.
    final lake = _toWorld(const Offset(560, 125));
    canvas.drawOval(
      Rect.fromCenter(center: lake, width: 140, height: 205),
      Paint()..color = const Color(0xFF7FB6C9),
    );

    final track = _closedSpline(_interlagosRoute());

    // Run-off, then the white/red kerb edge, then the asphalt. Wide to narrow:
    // each stroke leaves the next one a band on both sides.
    Paint stroke(double width, Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = color;

    canvas.drawPath(track, stroke(_trackWidth + 30, const Color(0xFFC9C4B6)));
    canvas.drawPath(track, stroke(_trackWidth + 10, const Color(0xFFE8E4DA)));
    canvas.drawPath(track, stroke(_trackWidth + 6, const Color(0xFFC8453F)));
    canvas.drawPath(track, stroke(_trackWidth, const Color(0xFF3B3B40)));

    // Pit lane and pit wall, on the outside of the main straight.
    final a = _toWorld(const Offset(472, 838));
    final b = _toWorld(const Offset(206, 352));
    final direction = (b - a) / (b - a).distance;
    final outward = Offset(direction.dy, -direction.dx);
    final laneA = a + outward * 30;
    final laneB = b + outward * 30;
    canvas.drawLine(laneA, laneB, stroke(11, const Color(0xFF8E8A82)));
    canvas.drawLine(
      a + outward * 46,
      b + outward * 46,
      stroke(3, const Color(0xFFE8E4DA)),
    );

    // Pit building: a long white block parallel to the straight.
    final middle = (laneA + laneB) / 2;
    final angle = math.atan2(direction.dy, direction.dx);
    canvas.save();
    canvas.translate(middle.dx, middle.dy);
    canvas.rotate(angle);
    canvas.translate(0, 34);
    canvas.drawRect(
      Rect.fromCenter(center: Offset.zero, width: 300, height: 26),
      Paint()..color = const Color(0xFFE2DED4),
    );
    canvas.drawRect(
      Rect.fromCenter(center: Offset.zero, width: 300, height: 26),
      stroke(2, const Color(0xFFB8B3A8)),
    );
    canvas.restore();

    final picture = recorder.endRecording();
    final image = await picture.toImage(_mapPixels, _mapPixels);
    picture.dispose();
    return image;
  }

  /// The circuit centreline, clockwise, traced from the aerial photo.
  ///
  /// Coordinates are image pixels (980×980) and get converted to world metres,
  /// with +y down the image and +y down the texture — the same convention the
  /// ground texture uses.
  static List<Offset> _interlagosRoute() {
    const raw = <Offset>[
      Offset(472, 838), // Junção, start of the pit straight
      Offset(446, 790),
      Offset(410, 720),
      Offset(370, 645),
      Offset(330, 570),
      Offset(290, 495),
      Offset(255, 425),
      Offset(225, 370),
      Offset(208, 322), // end of the straight, turn 1
      Offset(214, 290),
      Offset(232, 264),
      Offset(258, 249),
      Offset(286, 249),
      Offset(308, 265),
      Offset(316, 291),
      Offset(309, 318),
      Offset(293, 340),
      Offset(281, 363),
      Offset(282, 386),
      Offset(297, 404),
      Offset(320, 416),
      Offset(346, 419),
      Offset(368, 411),
      Offset(386, 392),
      Offset(401, 366),
      Offset(416, 334),
      Offset(434, 296),
      Offset(454, 254),
      Offset(476, 214),
      Offset(502, 180),
      Offset(534, 152),
      Offset(570, 132),
      Offset(607, 119),
      Offset(641, 115),
      Offset(668, 121),
      Offset(688, 135),
      Offset(701, 155),
      Offset(707, 180),
      Offset(713, 214),
      Offset(721, 256),
      Offset(731, 306),
      Offset(741, 364),
      Offset(749, 424),
      Offset(755, 484),
      Offset(757, 544),
      Offset(755, 602),
      Offset(749, 655),
      Offset(737, 704),
      Offset(719, 744),
      Offset(691, 774),
      Offset(656, 791),
      Offset(619, 799),
      Offset(586, 797),
      Offset(561, 787),
      Offset(541, 774),
      Offset(523, 773),
      Offset(509, 788),
      Offset(497, 810),
      Offset(483, 828),
    ];
    const scale = 1400 / 980;
    return <Offset>[
      for (final point in raw)
        Offset((point.dx - 490) * scale, (point.dy - 490) * scale),
    ];
  }

  static Offset _toWorld(Offset imagePixels) {
    const scale = 1400 / 980;
    return Offset(
      (imagePixels.dx - 490) * scale,
      (imagePixels.dy - 490) * scale,
    );
  }

  /// A closed Catmull–Rom spline through [points], so the traced polyline reads
  /// as a race track instead of a chain of angles.
  static Path _closedSpline(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length; i++) {
      final p0 = points[(i - 1 + points.length) % points.length];
      final p1 = points[i];
      final p2 = points[(i + 1) % points.length];
      final p3 = points[(i + 2) % points.length];
      final c1 = p1 + (p2 - p0) / 6;
      final c2 = p2 - (p3 - p1) / 6;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path..close();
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
    final route = _interlagosRoute();
    final start = route[2];
    _heading = math.atan2(
      route[3].dy - start.dy,
      route[3].dx - start.dx,
    );
    _speed = 0;
    _car
      ..position = SpriteStackPoint(start.dx, start.dy, 0)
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

    if (forward) {
      _speed += 19 * dt;
    } else if (back) {
      _speed -= 26 * dt;
    } else {
      _speed -= _speed * 0.9 * dt;
    }
    _speed = _speed.clamp(-24.0, 92.0).toDouble();

    if (left != right && _speed.abs() > 1) {
      final authority = (_speed.abs() / 92).clamp(0.3, 1.0).toDouble();
      _heading -=
          (left ? -1 : 1) * 1.5 * authority * dt * (_speed < 0 ? -1 : 1);
    }

    final step = Offset(math.cos(_heading), math.sin(_heading)) * (_speed * dt);
    final moved = _scene.move(
      _car.position,
      delta: step,
      radius: 3,
      ignore: _car,
      bounds: _bounds,
    );
    if (moved.clampedToBounds) _speed *= 0.4;
    _car.position = moved.position;

    // Yaw follows the heading, never the step: reversing must not flip the car.
    _car.yaw = SpriteStackFollowCamera.approachAngle(
      _car.yaw,
      _heading - math.pi / 2,
      1 - math.exp(-12 * dt),
    );
  }

  void _tick(Duration elapsed) {
    final dt = _lastElapsed == Duration.zero
        ? 0.0
        : (elapsed - _lastElapsed).inMicroseconds / 1000000;
    _lastElapsed = elapsed;
    if (_loading || _error != null || dt <= 0) {
      _frame.value++;
      return;
    }

    _drive(dt);
    if (_mapView) {
      _scene.camera
        ..yaw = 0
        ..pitch = 1.52
        ..distance = 1500
        ..target = const SpriteStackPoint(0, 0, 0);
      _scene.zoom = 0.42;
    } else {
      _scene.camera
        ..pitch = 1.05
        ..distance = 45;
      _scene.zoom = 9;
      _follow.update(
        _scene.camera,
        subject: _car.position,
        yaw: _car.yaw,
        velocity: SpriteStackPoint(
          math.cos(_heading) * _speed.abs(),
          math.sin(_heading) * _speed.abs(),
          0,
        ),
        dt: dt,
      );
    }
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Interlagos · perspective ground'),
        actions: [
          IconButton(
            tooltip: _mapView ? 'Back to the car' : 'See the whole circuit',
            icon: Icon(_mapView ? Icons.sports_score : Icons.map),
            onPressed: () => setState(() => _mapView = !_mapView),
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
                  child: CustomPaint(painter: _ScenePainter(_scene, _frame)),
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
                  'WASD / arrows · R to reset · map button for the whole lap',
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
            '${(_speed.abs() * 3.6).toStringAsFixed(0)} km/h',
            style: const TextStyle(
              fontSize: 13,
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Autódromo José Carlos Pace · 4.3 km',
            style: TextStyle(fontSize: 11, color: Colors.white70),
          ),
          const SizedBox(height: 2),
          Text(
            _mapView
                ? 'ground: perspective · 1 texel/m · map view'
                : 'ground: perspective · 1 texel/m · 1 draw',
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
