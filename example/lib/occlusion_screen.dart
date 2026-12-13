import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// Camera occlusion demo: a robot circles a tall tree while the chase camera
/// trails it. The tree sits exactly on the camera boom, so without occlusion
/// the view ends up inside the tree; with [SpriteStackCameraOcclusion] the boom
/// shortens to stay in front of it and eases back out on the far side.
///
/// The tree is deliberately scaled up: at a 49° chase angle a low house is
/// *under* the line of sight (the camera sees over it), so a tall prop is what
/// makes the pull-in visible. That is also the rule for a real city: occlusion
/// matters for buildings taller than ~`tan(pitch) × distance`.
class OcclusionScreen extends StatefulWidget {
  const OcclusionScreen({super.key});

  @override
  State<OcclusionScreen> createState() => _OcclusionScreenState();
}

class _OcclusionScreenState extends State<OcclusionScreen>
    with SingleTickerProviderStateMixin {
  static const double _radius = 200;
  static const double _angularSpeed = 0.35; // radians per second

  final SpriteStackCache _cache = SpriteStackCache();
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);

  late final SpriteStackScene _scene;
  late final SpriteStackFollowCamera _follow;
  late final SpriteStackCameraOcclusion _occlusion;
  late final Ticker _ticker;

  SpriteStackSceneObject? _robot;
  SpriteStackSceneObject? _tree;
  SpriteStackSceneObject? _house;

  double _angle = 0;
  double _boom = 260;
  bool _enabled = true;
  bool _paused = false;
  bool _loading = true;
  String? _error;
  SpriteStackCameraOcclusionResult? _result;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: 0,
        pitch: SpriteStack.defaultPitch,
        distance: _boom,
        target: const SpriteStackPoint(0, 0, 24),
      ),
      zoom: 1.7,
      sky: const SpriteStackSky(
        top: Color(0xFF070D16),
        horizon: Color(0xFF27435E),
        bottom: Color(0xFF16232F),
      ),
      ground: const SpriteStackGround(
        extent: 1600,
        step: 80,
        cellSize: 80,
        checker: [Color(0xFF142430), Color(0xFF1D303D)],
        color: Color(0x332E4050),
        axisColor: Color(0x664E6A84),
        fadeColor: Color(0xFF16232F),
        fadeDistance: 1600,
        followCamera: true,
      ),
    );
    _follow = SpriteStackFollowCamera(
      positionRate: 5,
      yawRate: 2.6,
      lookAhead: 0,
      height: 24,
    );
    _occlusion = SpriteStackCameraOcclusion(
      desiredDistance: _boom,
      margin: 14,
      minDistance: 70,
      probeHeight: 18,
    );
    _ticker = createTicker(_tick)..start();
    _load();
  }

  Future<void> _load() async {
    try {
      final robot = await _cache.load('assets/robot_stack.png', sliceCount: 24);
      final tree = await _cache.load('sprites/tree/slices.png', sliceCount: 43);
      final house =
          await _cache.load('sprites/house/slices.png', sliceCount: 29);
      if (!mounted) return;

      _robot = SpriteStackSceneObject(
        stack: robot,
        position: const SpriteStackPoint(_radius, 0, 0),
        scale: 1.2,
        collider: const SpriteStackCollider(),
      );
      _tree = SpriteStackSceneObject(
        stack: tree,
        position: SpriteStackPoint.zero,
        scale: 4,
        collider: const SpriteStackCollider(),
      );
      _house = SpriteStackSceneObject(
        stack: house,
        position: const SpriteStackPoint(-250, -190, 0),
        scale: 2,
        collider: const SpriteStackCollider(),
      );
      _scene.objects.addAll([_tree!, _house!, _robot!]);
      _occlusion.ignore = _robot;

      final start = _poseAt(0);
      _scene.camera
        ..target = start.$1 + const SpriteStackPoint(0, 0, 24)
        ..yaw = start.$2;

      setState(() => _loading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  /// Robot position and facing at [angle]: it faces away from the tree, so the
  /// chase camera trails it towards the centre — straight through the tree.
  (SpriteStackPoint, double) _poseAt(double angle) {
    final position = SpriteStackPoint(
      math.cos(angle) * _radius,
      math.sin(angle) * _radius,
      0,
    );
    final yaw = angle - math.pi / 2;
    return (position, yaw);
  }

  void _tick(Duration elapsed) {
    final dt = _last == Duration.zero
        ? 0.0
        : (elapsed - _last).inMicroseconds / 1000000;
    _last = elapsed;

    final robot = _robot;
    if (_loading || robot == null || dt <= 0) {
      _frame.value++;
      return;
    }

    if (!_paused) _angle = (_angle + dt * _angularSpeed) % (2 * math.pi);
    final pose = _poseAt(_angle);
    robot
      ..position = pose.$1
      ..yaw = pose.$2;

    _follow.update(
      _scene.camera,
      subject: pose.$1,
      yaw: pose.$2,
      dt: _paused ? 0 : dt,
    );

    if (_enabled) {
      _result = _occlusion.update(
        _scene,
        _scene.camera,
        subject: pose.$1,
        desiredDistance: _boom,
        dt: _paused ? 0 : dt,
      );
    } else {
      _scene.camera.distance = _boom;
      _result = null;
    }
    _frame.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    _cache.clear();
    super.dispose();
  }

  String get _readout {
    final result = _result;
    if (result == null) return 'occlusion off';
    if (!result.occluded) {
      return 'boom ${_boom.toStringAsFixed(0)} · clear';
    }
    final occluder = identical(result.occluder, _tree)
        ? 'tree'
        : identical(result.occluder, _house)
            ? 'house'
            : 'prop';
    return 'boom ${_boom.toStringAsFixed(0)} → '
        '${result.distance.toStringAsFixed(0)} · $occluder';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF10141A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF10141A),
        foregroundColor: Colors.white,
        title: const Text(
          'Camera occlusion',
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: _paused ? 'Resume' : 'Pause',
            icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
            onPressed: () => setState(() => _paused = !_paused),
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(painter: _ScenePainter(_scene, _frame)),
            ),
          ),
          if (_loading) const Center(child: CircularProgressIndicator()),
          if (_error != null)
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
            top: 12,
            left: 12,
            child: _Pill(
              child: ValueListenableBuilder<int>(
                valueListenable: _frame,
                builder: (context, _, __) => Text(
                  _readout,
                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                ),
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: _Pill(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Switch(
                        value: _enabled,
                        onChanged: (value) => setState(() => _enabled = value),
                      ),
                      const SizedBox(width: 4),
                      const Text(
                        'Occlusion',
                        style: TextStyle(fontSize: 12, color: Colors.white70),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'pull the camera in front of the tree',
                          textAlign: TextAlign.end,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white38,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const Text(
                        'boom',
                        style: TextStyle(fontSize: 11, color: Colors.white70),
                      ),
                      Expanded(
                        child: Slider(
                          value: _boom,
                          min: 180,
                          max: 360,
                          onChanged: (value) {
                            setState(() => _boom = value);
                            _occlusion.desiredDistance = value;
                          },
                        ),
                      ),
                      Text(
                        _boom.toStringAsFixed(0),
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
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
