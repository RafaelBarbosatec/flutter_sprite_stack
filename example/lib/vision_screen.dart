import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'demo_shadow.dart';

/// Field of view and line of sight, computed on the same collision boxes.
///
/// The guard sweeps its cone; the cone is drawn on the ground with
/// `inFieldOfView`'s geometry and the line to the robot is cast with `raycast`
/// at eye height, so the tree and the house block it for real. The cone also
/// reports the state: amber while the robot is outside it, red when the robot is
/// inside but hidden, green when the guard can see it. Drag to orbit.
class VisionScreen extends StatefulWidget {
  const VisionScreen({super.key});

  @override
  State<VisionScreen> createState() => _VisionScreenState();
}

class _VisionScreenState extends State<VisionScreen>
    with SingleTickerProviderStateMixin {
  static const double _eyeHeight = 40;
  static const double _range = 340;
  static const double _orbitRadius = 250;

  final SpriteStackCache _cache = SpriteStackCache();
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);

  late final SpriteStackScene _scene;
  late final Ticker _ticker;

  SpriteStackSceneObject? _guard;
  SpriteStackSceneObject? _player;
  SpriteStackPoint? _blockPoint;

  double _halfAngle = 0.6;
  bool _autoTurn = true;
  bool _inCone = false;
  bool _clear = false;
  Duration _last = Duration.zero;
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: 0.75,
        pitch: 0.58,
        distance: 950,
        target: const SpriteStackPoint(0, 0, 30),
      ),
      zoom: 2,
      sky: const SpriteStackSky(
        top: Color(0xFF070D16),
        horizon: Color(0xFF27435E),
        bottom: Color(0xFF16232F),
      ),
      ground: const SpriteStackGround(
        extent: 900,
        step: 75,
        cellSize: 75,
        checker: [Color(0xFF142430), Color(0xFF1D303D)],
        fadeColor: Color(0xFF16232F),
        fadeDistance: 2000,
      ),
    );
    _ticker = createTicker(_tick)..start();
    _load();
  }

  Future<void> _load() async {
    try {
      final robot = await _cache.load('assets/robot_stack.png', sliceCount: 24);
      final house =
          await _cache.load('sprites/house/slices.png', sliceCount: 29);
      final tree = await _cache.load('sprites/tree/slices.png', sliceCount: 43);
      if (!mounted) return;

      final guard = SpriteStackSceneObject(
        shadowColor: kDemoShadow,
        stack: robot,
        scale: 1.4,
        collider: const SpriteStackCollider(),
      );
      final player = SpriteStackSceneObject(
        shadowColor: kDemoShadow,
        stack: robot,
        position: const SpriteStackPoint(_orbitRadius, 0, 0),
        yaw: -math.pi / 2,
        scale: 1.2,
        // It has a collider on purpose: its own body would stop the line at its
        // surface, which is why the query passes it in `ignoreAll`.
        collider: const SpriteStackCollider(),
      );
      _scene.objects.addAll([
        guard,
        player,
        SpriteStackSceneObject(
          shadowColor: kDemoShadow,
          stack: house,
          position: const SpriteStackPoint(-150, -170, 0),
          yaw: 0.6,
          scale: 1.3,
          collider: const SpriteStackCollider(padding: 2),
        ),
        SpriteStackSceneObject(
          shadowColor: kDemoShadow,
          stack: tree,
          position: const SpriteStackPoint(60, 190, 0),
          yaw: 0.2,
          scale: 1.4,
          collider: const SpriteStackCollider(padding: 2),
        ),
      ]);
      _guard = guard;
      _player = player;
      setState(() => _ready = true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    }
  }

  void _tick(Duration elapsed) {
    final dt = _last == Duration.zero
        ? 0.0
        : (elapsed - _last).inMicroseconds / 1000000;
    _last = elapsed;

    final guard = _guard;
    final player = _player;
    if (!_ready ||
        _error != null ||
        dt <= 0 ||
        guard == null ||
        player == null) {
      _frame.value++;
      return;
    }

    // The robot walks an ellipse around the guard so props cut the line.
    final angle = elapsed.inMilliseconds / 1000 * 0.35;
    player.position = SpriteStackPoint(
      math.cos(angle) * _orbitRadius,
      math.sin(angle) * _orbitRadius * 0.65,
      0,
    );
    player.yaw = -angle - math.pi / 2;
    if (_autoTurn) guard.yaw += dt * 0.7;

    _evaluate();
    _frame.value++;
  }

  void _evaluate() {
    final guard = _guard;
    final player = _player;
    if (guard == null || player == null) return;

    final guardEye = guard.position + const SpriteStackPoint(0, 0, _eyeHeight);
    final playerEye =
        player.position + const SpriteStackPoint(0, 0, _eyeHeight);
    final delta = playerEye - guardEye;
    final distance = delta.length;

    _inCone = _scene.inFieldOfView(
      guard.position,
      SpriteStackFollowCamera.forwardOf(guard.yaw),
      player.position,
      halfAngle: _halfAngle,
      maxDistance: _range,
    );

    // `ignore` drops the observer, `ignoreAll` the target: both bodies are
    // solid, so without them the line stops on the first surface it meets.
    final hit = _scene.raycast(
      guardEye,
      delta,
      maxDistance: distance,
      ignore: guard,
      ignoreAll: [player],
    );
    _clear = hit == null;
    _blockPoint = hit?.point;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    _cache.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Vision · cone and line of sight')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (details) {
              setState(() {
                _scene.camera.yaw -= details.delta.dx * 0.006;
                _scene.camera.pitch =
                    _scene.camera.pitch - details.delta.dy * 0.005;
              });
            },
            child: Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _VisionPainter(
                        scene: _scene,
                        repaint: _frame,
                        guard: _ready ? _guard : null,
                        player: _ready ? _player : null,
                        halfAngle: _halfAngle,
                        range: _range,
                        inCone: _inCone,
                        clear: _clear,
                        blockPoint: _blockPoint,
                      ),
                    ),
                  ),
                ),
                if (!_ready && _error == null)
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
                  right: 12,
                  child: _Pill(
                    child: ValueListenableBuilder<int>(
                      valueListenable: _frame,
                      builder: (context, _, __) {
                        final status = !_inCone
                            ? 'outside the cone'
                            : _clear
                                ? 'in the cone · line clear'
                                : 'in the cone · line blocked';
                        return Text(
                          status,
                          style: TextStyle(
                            fontSize: 11,
                            color: !_inCone
                                ? Colors.white60
                                : _clear
                                    ? Colors.greenAccent
                                    : Colors.orangeAccent,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 12,
                  child: _Pill(
                    child: Row(
                      children: [
                        const Text(
                          'cone',
                          style: TextStyle(
                            fontSize: 10,
                            color: Colors.white60,
                          ),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: const SliderThemeData(
                              trackHeight: 2,
                              thumbShape: RoundSliderThumbShape(
                                enabledThumbRadius: 6,
                              ),
                              overlayShape: RoundSliderOverlayShape(
                                overlayRadius: 12,
                              ),
                            ),
                            child: Slider(
                              value: _halfAngle,
                              min: 0.1,
                              max: 1.4,
                              onChanged: (value) => setState(() {
                                _halfAngle = value;
                                _evaluate();
                              }),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 52,
                          child: Text(
                            '${(_halfAngle * 2 * 180 / math.pi).round()}°',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 10,
                              color: Colors.white70,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Guard turns on its own',
                          onPressed: () =>
                              setState(() => _autoTurn = !_autoTurn),
                          icon: const Icon(Icons.rotate_right),
                          color:
                              _autoTurn ? Colors.greenAccent : Colors.white70,
                          iconSize: 18,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _VisionPainter extends CustomPainter {
  _VisionPainter({
    required this.scene,
    required Listenable repaint,
    required this.guard,
    required this.player,
    required this.halfAngle,
    required this.range,
    required this.inCone,
    required this.clear,
    required this.blockPoint,
  }) : super(repaint: repaint);

  final SpriteStackScene scene;
  final SpriteStackSceneObject? guard;
  final SpriteStackSceneObject? player;
  final double halfAngle;
  final double range;
  final bool inCone;
  final bool clear;
  final SpriteStackPoint? blockPoint;

  // The cone reports the state, so the demo reads at a glance: amber while the
  // target is outside it, red while the target is inside but hidden, green when
  // the guard can actually see it.
  static Paint _fill(int argb) => Paint()
    ..style = PaintingStyle.fill
    ..color = Color(argb);

  static Paint _edge(int argb) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1
    ..color = Color(argb);

  static final Paint _clearLine = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..color = const Color(0xCC6FE3C4);

  static final Paint _blockedLine = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..color = const Color(0xDDFF7A59);

  static final Paint _blockDot = Paint()
    ..style = PaintingStyle.fill
    ..color = const Color(0xFFFF7A59);

  static final Paint _guardDot = Paint()
    ..style = PaintingStyle.fill
    ..color = const Color(0xFFFFD166);

  @override
  void paint(Canvas canvas, Size size) {
    scene.paint(canvas, size);

    final guard = this.guard;
    if (guard == null) return;

    final forward = SpriteStackFollowCamera.forwardOf(guard.yaw);
    final bearing = math.atan2(forward.y, forward.x);
    final apex = scene.projectPoint(guard.position, size);
    if (apex == null) return;

    // The cone lives on the ground, so it is drawn triangle by triangle: an arc
    // point behind the camera projects to null and only that slice is dropped.
    final (coneFill, coneEdge) = !inCone
        ? (_fill(0x1AFFD166), _edge(0x55FFD166)) // searching
        : clear
            ? (_fill(0x1E6FE3C4), _edge(0x666FE3C4)) // target seen
            : (_fill(0x1EFF7A59), _edge(0x66FF7A59)); // in cone, blocked
    const segments = 26;
    for (var i = 0; i < segments; i++) {
      final a0 = bearing - halfAngle + 2 * halfAngle * i / segments;
      final a1 = bearing - halfAngle + 2 * halfAngle * (i + 1) / segments;
      final p0 = scene.projectPoint(
        guard.position +
            SpriteStackPoint(math.cos(a0) * range, math.sin(a0) * range, 0),
        size,
      );
      final p1 = scene.projectPoint(
        guard.position +
            SpriteStackPoint(math.cos(a1) * range, math.sin(a1) * range, 0),
        size,
      );
      if (p0 == null || p1 == null) continue;

      final path = Path()
        ..moveTo(apex.dx, apex.dy)
        ..lineTo(p0.dx, p0.dy)
        ..lineTo(p1.dx, p1.dy)
        ..close();
      canvas.drawPath(path, coneFill);
      canvas.drawLine(p0, p1, coneEdge);
      canvas.drawLine(apex, p0, coneEdge);
    }

    final player = this.player;
    if (player == null) return;

    const eyeHeight = 40.0;
    final guardEye = guard.position + const SpriteStackPoint(0, 0, eyeHeight);
    final playerEye = player.position + const SpriteStackPoint(0, 0, eyeHeight);
    final from = scene.projectPoint(guardEye, size);
    final to = scene.projectPoint(playerEye, size);
    if (from != null && to != null) {
      canvas.drawLine(from, to, clear ? _clearLine : _blockedLine);
    }

    final block = blockPoint;
    final blockScreen = block == null ? null : scene.projectPoint(block, size);
    if (blockScreen != null) {
      canvas.drawCircle(blockScreen, 3, _blockDot);
    }

    // A ring at the guard's feet makes the cone's origin readable.
    canvas.drawCircle(apex, 2.5, _guardDot);
  }

  @override
  bool shouldRepaint(_VisionPainter oldDelegate) => true;
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xCC0B1118),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: child,
      ),
    );
  }
}
