import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'demo_shadow.dart';

/// Animated character demo: one sprite stack with two clips.
///
/// `sprites/hero/frames.png` is a single 12-frame atlas of 30 cross-sections
/// each: frames 0–3 are an idle loop (breathing bob, arms swaying), frames
/// 4–11 are one eight-frame run cycle (thighs and bent arms swinging opposite,
/// knees folding on the recovery swing, a forward lean). The two
/// [SpriteStackClip]s take different frame ranges of the same [SpriteStack], so
/// [SpriteStackAnimator] switches animation without a second strip or any
/// re-render code: a [SpriteStackStateMachine] on top of it moves between
/// `idle` and `run` on the `moving` parameter, and the scene clock steps it.
///
/// The hero runs back and forth along the plate while `run` is active and
/// faces the camera when stopped; dragging turns the camera. This is the
/// building block for a controllable character: the same animator drives a
/// scene object in the GPU renderer (`flutter_sprite_stack_gpu` example) and a
/// `SpriteStackAnimation` drives a single-frame prop on the canvas.
class HeroScreen extends StatefulWidget {
  const HeroScreen({super.key});

  @override
  State<HeroScreen> createState() => _HeroScreenState();
}

class _HeroScreenState extends State<HeroScreen>
    with SingleTickerProviderStateMixin {
  static const int _sliceCount = 30;
  static const int _frameCount = 12;

  /// Idle is 4 frames at 0.16 s; run is 8 frames at 0.07 s (a full stride in
  /// 0.56 s), matching the cadence the frames were authored for.
  static const double _idleFrameDuration = 0.16;
  static const double _runFrameDuration = 0.07;

  /// World units per second the hero covers while running, and how far it
  /// travels from the centre before turning round.
  static const double _runSpeed = 64;
  static const double _pathHalf = 68;

  late final SpriteStackScene _scene;
  late final Ticker _ticker;
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);

  SpriteStackStateMachine? _machine;
  SpriteStackSceneObject? _hero;
  Object? _error;
  bool _loading = true;
  bool _running = true;
  double _direction = 1;
  double _yaw = 0.55;
  double _pitch = 0.62;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: _yaw,
        pitch: _pitch,
        distance: 900,
        target: const SpriteStackPoint(0, 0, 12),
      ),
      zoom: 2.0,
      sky: const SpriteStackSky(
        top: Color(0xFF16212E),
        horizon: Color(0xFF33495F),
        bottom: Color(0xFF0E141C),
      ),
      ground: const SpriteStackGround(
        extent: 200,
        step: 40,
        cellSize: 40,
        checker: <Color>[Color(0xFF1B2A38), Color(0xFF223544)],
        color: Color(0x1AFFFFFF),
        axisColor: Color(0x33FFFFFF),
        fadeColor: Color(0xFF0E141C),
        fadeDistance: 700,
      ),
    );
    _ticker = createTicker(_tick)..start();
    _load();
  }

  Future<void> _load() async {
    try {
      final stack = await SpriteStack.load(
        'sprites/hero/frames.png',
        sliceCount: _sliceCount,
        frameCount: _frameCount,
      );
      // Both clips live in the same strip: idle takes the first four frames,
      // run takes the eight after them.
      final animator = SpriteStackAnimator(<String, SpriteStackClip>{
        'idle': SpriteStackClip(
          stack,
          firstFrame: 0,
          frameCount: 4,
          frameDuration: _idleFrameDuration,
        ),
        'run': SpriteStackClip(
          stack,
          firstFrame: 4,
          frameCount: 8,
          frameDuration: _runFrameDuration,
        ),
      });
      // Two states over the animator: the `moving` parameter swaps them, and
      // the scene clock steps the machine (it is a SpriteStackFramePlayer).
      final machine = SpriteStackStateMachine(animator)
        ..addState('idle')
        ..addState('run')
        ..addTransition('idle', 'run', when: (m) => m.isTrue('moving'))
        ..addTransition('run', 'idle', when: (m) => !m.isTrue('moving'));
      final hero = SpriteStackSceneObject(
        stack: stack,
        position: const SpriteStackPoint(-_pathHalf, 0, 0),
        yaw: -math.pi / 2,
        shadowColor: kDemoShadow,
        animation: machine,
      );
      if (!mounted) {
        stack.dispose();
        return;
      }
      _scene.objects.add(hero);
      setState(() {
        _machine = machine;
        _hero = hero;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  void _tick(Duration elapsed) {
    final delta = _last == Duration.zero
        ? 0.0
        : (elapsed - _last).inMicroseconds / 1000000;
    _last = elapsed;

    final hero = _hero;
    final machine = _machine;
    if (hero != null && machine != null) {
      // A stalled frame (resume from background, first tick) must not
      // teleport the hero across the plate.
      final dt = delta.clamp(0.0, 0.1);
      machine.setParameter('moving', _running);
      if (_running) {
        var x = hero.position.x + _direction * _runSpeed * dt;
        if (x.abs() > _pathHalf) {
          x = x.sign * _pathHalf;
          _direction = -_direction;
        }
        hero
          ..position = SpriteStackPoint(x, 0, 0)
          // The prop's art faces +y; a quarter turn makes it face +-x.
          ..yaw = _direction > 0 ? -math.pi / 2 : math.pi / 2;
      } else {
        // Stand facing the camera (the prop faces +y at yaw 0).
        hero.yaw = math.pi + _scene.camera.yaw;
      }
      // Steps the machine (which steps the animator) and copies the current
      // frame — and stack, when the state changed clip — into the prop.
      _scene.update(dt);
    }

    _scene.camera
      ..yaw = _yaw
      ..pitch = _pitch;
    _repaint.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    // The animator does not own the stack; the clips share one strip.
    _hero?.stack.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final machine = _machine;
    return Scaffold(
      appBar: AppBar(title: const Text('Hero (idle / run)')),
      body: Column(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) {
                setState(() {
                  _yaw -= details.delta.dx * 0.008;
                  _pitch = (_pitch - details.delta.dy * 0.006)
                      .clamp(0.15, 1.35)
                      .toDouble();
                });
              },
              child: Stack(
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _ScenePainter(_scene, _repaint),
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
                          'Failed to load the hero: $_error',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      ),
                    )
                  else if (machine != null)
                    Positioned(
                      left: 12,
                      bottom: 12,
                      child: _StatusPill(
                        text: 'state ${machine.state} · '
                            'frame ${machine.frame} / '
                            '${machine.animator.frameCount}',
                      ),
                    ),
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: Row(
                children: [
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const <ButtonSegment<bool>>[
                      ButtonSegment<bool>(value: false, label: Text('Idle')),
                      ButtonSegment<bool>(value: true, label: Text('Run')),
                    ],
                    selected: <bool>{_running},
                    onSelectionChanged: (selection) =>
                        setState(() => _running = selection.first),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'drag: orbit camera\none strip, two clips',
                      style: TextStyle(fontSize: 11, color: Colors.white54),
                    ),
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

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 10, color: Colors.white70),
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
