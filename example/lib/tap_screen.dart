import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'demo_shadow.dart';

/// Click a prop to identify it, or click the grass to send the robot there.
///
/// The point of this screen is the three pointer queries:
///
/// * `scene.objectAt` picks the prop under the cursor (nearest to the camera);
/// * `scene.groundPointAt` turns a tap on the ground into a world point;
/// * `scene.raycastGround` checks whether anything stands between the robot and
///   the prop it is looking at.
///
/// Drag to orbit. A drag cancels the tap, so orbiting never teleports the robot.
class TapScreen extends StatefulWidget {
  const TapScreen({super.key});

  @override
  State<TapScreen> createState() => _TapScreenState();
}

class _TapScreenState extends State<TapScreen>
    with SingleTickerProviderStateMixin {
  static const double _speed = 170; // world units per second
  static const double _radius = 13; // the robot's ground radius
  static const double _stopRadius = 10; // close enough to call it arrived
  static const double _turnRate = 7; // 1/s, how fast the body swings round

  final SpriteStackCache _cache = SpriteStackCache();
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);

  late final SpriteStackScene _scene;
  late final SpriteStackSceneObject _player;
  late final Ticker _ticker;

  SpriteStackPoint? _target;
  SpriteStackSceneObject? _selected;
  SpriteStackSceneObject? _blocker;
  double _distance = 0;
  double _pickPadding = 0; // art pixels, applied to every prop
  bool _showAreas = false;
  String _status = 'tap a prop, or tap the grass to walk';
  Duration _lastElapsed = Duration.zero;
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: 0.7,
        pitch: 0.55,
        distance: 900,
        target: const SpriteStackPoint(0, 20, 20),
      ),
      zoom: 2,
      sky: const SpriteStackSky(
        top: Color(0xFF070D16),
        horizon: Color(0xFF27435E),
        bottom: Color(0xFF16232F),
      ),
      ground: SpriteStackGround(
        extent: 700,
        step: 70,
        cellSize: 70,
        checker: const [Color(0xFF142430), Color(0xFF1D303D)],
        fadeColor: const Color(0xFF16232F),
        fadeDistance: 2200,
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
      final palm =
          await _cache.load('sprites/palmeira/slices.png', sliceCount: 26);
      final car = await _cache.load('sprites/car/slices.png', sliceCount: 15);
      if (!mounted) return;

      _player = SpriteStackSceneObject(
        shadowColor: kDemoShadow,
        stack: robot,
        position: const SpriteStackPoint(0, 0, 0),
        scale: 1.4,
      );
      _scene.objects.addAll([
        _player,
        SpriteStackSceneObject(
          shadowColor: kDemoShadow,
          stack: house,
          position: const SpriteStackPoint(-240, -60, 0),
          yaw: 0.5,
          scale: 1.2,
          collider: const SpriteStackCollider(padding: 2),
          userData: const _Pick('House'),
        ),
        SpriteStackSceneObject(
          shadowColor: kDemoShadow,
          stack: tree,
          position: const SpriteStackPoint(150, 140, 0),
          yaw: 0.2,
          scale: 1.3,
          collider: const SpriteStackCollider(padding: 2),
          userData: const _Pick('Tree'),
        ),
        SpriteStackSceneObject(
          shadowColor: kDemoShadow,
          stack: palm,
          position: const SpriteStackPoint(250, -130, 0),
          yaw: 1.2,
          scale: 1.2,
          collider: const SpriteStackCollider(padding: 2),
          userData: const _Pick('Palm'),
        ),
        SpriteStackSceneObject(
          shadowColor: kDemoShadow,
          stack: car,
          position: const SpriteStackPoint(-30, 170, 0),
          yaw: 2.4,
          collider: const SpriteStackCollider(),
          userData: const _Pick('Car'),
        ),
      ]);

      setState(() => _ready = true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    }
  }

  void _tick(Duration elapsed) {
    final dt = _lastElapsed == Duration.zero
        ? 0.0
        : (elapsed - _lastElapsed).inMicroseconds / 1000000;
    _lastElapsed = elapsed;

    if (!_ready || _error != null || dt <= 0) {
      _frame.value++;
      return;
    }

    final target = _target;
    if (target != null) {
      final dx = target.x - _player.position.x;
      final dy = target.y - _player.position.y;
      final distance = math.sqrt(dx * dx + dy * dy);

      if (distance <= _stopRadius) {
        _target = null;
        _distance = 0;
        _status = 'arrived';
      } else {
        _distance = distance;
        final step = math.min(_speed * dt, distance);
        final direction = Offset(dx / distance, dy / distance);
        final result = _scene.move(
          _player.position,
          delta: direction * step,
          radius: _radius,
          ignore: _player,
        );
        _player.position = result.position;

        // Wedged against something the slide could not get around: stop, or the
        // robot would grind into the wall forever.
        if (result.applied.distance < step * 0.05) {
          _target = null;
          _distance = 0;
          _status = result.collided ? 'path blocked' : 'arrived';
        } else {
          // The asset's front is +Y, so this yaw points the body along the
          // movement. Ease into it instead of snapping.
          _player.yaw = SpriteStackFollowCamera.approachAngle(
            _player.yaw,
            math.atan2(dy, dx) - math.pi / 2,
            SpriteStackFollowCamera.smoothing(_turnRate, dt),
          );
        }
      }
    }

    _frame.value++;
  }

  /// `objectAt` first: a prop under the finger always wins over the ground
  /// behind it, which is what a player expects when clicking a tree.
  void _onTap(Offset local, Size size) {
    if (!_ready) return;

    final prop = _scene.objectAt(local, size, padding: _pickPadding);
    // Tapping the robot itself is a "walk here", not a pick: it is in the
    // scene's object list but it is not something you can inspect.
    if (prop != null && !identical(prop, _player)) {
      setState(() {
        _selected = prop;
        _target = null;
        _distance = 0;
        _status = 'picked ${_nameOf(prop)}';
      });
      _refreshRay();
      return;
    }

    final ground = _scene.groundPointAt(local, size);
    setState(() {
      _selected = null;
      _blocker = null;
      _status =
          ground == null ? 'that tap missed the ground' : 'walking to a point';
      _target = ground;
    });
  }

  /// Is anything standing between the robot and the selected prop?
  ///
  /// The ray stops at the prop's own collider, so a hit on a *different* prop
  /// means the straight line is blocked.
  void _refreshRay() {
    final selected = _selected;
    if (selected == null) {
      _blocker = null;
      return;
    }
    final dx = selected.position.x - _player.position.x;
    final dy = selected.position.y - _player.position.y;
    final distance = math.sqrt(dx * dx + dy * dy);
    if (distance < 1e-6) {
      _blocker = null;
      return;
    }
    final hit = _scene.raycastGround(
      _player.position,
      Offset(dx, dy),
      maxDistance: distance,
      ignore: _player,
    );
    _blocker = identical(hit?.object, selected) ? null : hit?.object;
  }

  static String _nameOf(SpriteStackSceneObject object) {
    final info = object.userData;
    return info is _Pick ? info.name : 'a prop';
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
      appBar: AppBar(title: const Text('Tap to pick · tap to walk')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => _onTap(details.localPosition, size),
            onPanUpdate: (details) {
              // Orbit. The drag steals the gesture from the tap, so orbiting
              // never counts as a click.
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
                      painter: _TapPainter(
                        _scene,
                        _frame,
                        player: _ready ? _player : null,
                        target: _target,
                        selected: _selected,
                        blocker: _blocker,
                        padding: _pickPadding,
                        showAreas: _showAreas,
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
                        final buffer = StringBuffer(_status);
                        if (_distance > 0) {
                          buffer.write(' · ${_distance.toStringAsFixed(0)} u');
                        }
                        final blocker = _blocker;
                        if (blocker != null) {
                          buffer.write(' · blocked by ${_nameOf(blocker)}');
                        }
                        return Text(
                          buffer.toString(),
                          style: TextStyle(
                            fontSize: 11,
                            color: blocker == null
                                ? Colors.white70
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
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'drag to orbit · tap a prop to pick · '
                                'tap the grass to walk',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.white60,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Stop walking',
                              onPressed: () => setState(() {
                                _target = null;
                                _distance = 0;
                                _status = 'stopped';
                              }),
                              icon: const Icon(Icons.pan_tool),
                              color: Colors.white70,
                              iconSize: 18,
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            const Text(
                              'hit area',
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
                                  value: _pickPadding,
                                  min: -6,
                                  max: 12,
                                  divisions: 36,
                                  label:
                                      '${_pickPadding.toStringAsFixed(1)} px',
                                  onChanged: (value) =>
                                      setState(() => _pickPadding = value),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 34,
                              child: Text(
                                _pickPadding.toStringAsFixed(1),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.white70,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Show pick areas',
                              onPressed: () => setState(
                                () => _showAreas = !_showAreas,
                              ),
                              icon: const Icon(Icons.select_all),
                              color: _showAreas
                                  ? Colors.greenAccent
                                  : Colors.white70,
                              iconSize: 18,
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
        },
      ),
    );
  }
}

/// The label the demo attaches to every prop through `userData`.
class _Pick {
  const _Pick(this.name);

  final String name;
}

class _TapPainter extends CustomPainter {
  _TapPainter(
    this.scene,
    Listenable repaint, {
    this.player,
    this.target,
    this.selected,
    this.blocker,
    this.padding = 0,
    this.showAreas = false,
  }) : super(repaint: repaint);

  final SpriteStackScene scene;
  final SpriteStackSceneObject? player;
  final SpriteStackPoint? target;
  final SpriteStackSceneObject? selected;
  final SpriteStackSceneObject? blocker;
  final double padding;
  final bool showAreas;

  static final Paint _walkRing = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..color = const Color(0xFF6FE3C4);

  static final Paint _walkFill = Paint()
    ..style = PaintingStyle.fill
    ..color = const Color(0x226FE3C4);

  static final Paint _pathPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1
    ..color = const Color(0x556FE3C4);

  static final Paint _pickStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2;

  static final Paint _pickFill = Paint()..style = PaintingStyle.fill;

  static final Paint _rayPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1;

  static final Paint _areaStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1
    ..color = const Color(0x556FE3C4);

  static final Paint _areaFill = Paint()
    ..style = PaintingStyle.fill
    ..color = const Color(0x116FE3C4);

  @override
  void paint(Canvas canvas, Size size) {
    scene.paint(canvas, size);

    final player = this.player;
    final playerScreen =
        player == null ? null : scene.projectPoint(player.position, size);

    // Every pick rectangle, with the slider's padding applied, so the effect of
    // the knob is visible instead of guessed.
    if (showAreas) {
      for (final object in scene.objects) {
        if (identical(object, player)) continue;
        final projection = scene.projectObject(object, size);
        if (projection == null) continue;
        final extra = (padding + object.pickPadding) * projection.scale;
        final bounds =
            extra == 0 ? projection.bounds : projection.bounds.inflate(extra);
        if (bounds.isEmpty) continue;
        canvas.drawRect(bounds, _areaFill);
        canvas.drawRect(bounds, _areaStroke);
      }
    }

    // Where the robot is walking to: an ellipse squashed by the camera
    // elevation, so it reads as a ring lying on the ground.
    final target = this.target;
    if (target != null) {
      final screen = scene.projectPoint(target, size);
      if (screen != null) {
        final squash = math.max(0.12, math.sin(scene.camera.pitch));
        final ring = Rect.fromCenter(
          center: screen,
          width: 38,
          height: 38 * squash,
        );
        canvas.drawOval(ring, _walkFill);
        canvas.drawOval(ring, _walkRing);
        if (playerScreen != null) {
          canvas.drawLine(playerScreen, screen, _pathPaint);
        }
      }
    }

    // The picked prop: its projected bounds, and the line the raycast checks.
    final selected = this.selected;
    final projection =
        selected == null ? null : scene.projectObject(selected, size);
    if (projection != null) {
      final colour =
          blocker != null ? const Color(0xFFFF7043) : const Color(0xFF6FE3C4);
      _pickStroke.color = colour;
      _rayPaint.color = colour;
      _pickFill.color = colour.withValues(alpha: 0.12);

      canvas.drawRect(projection.bounds, _pickFill);
      canvas.drawRect(projection.bounds, _pickStroke);

      final anchor = projection.position;
      if (playerScreen != null) {
        canvas.drawLine(playerScreen, anchor, _rayPaint);
      }
      canvas.drawCircle(anchor, 5, _pickStroke);
    }
  }

  @override
  bool shouldRepaint(covariant _TapPainter oldDelegate) =>
      oldDelegate.scene != scene ||
      oldDelegate.target != target ||
      oldDelegate.selected != selected ||
      oldDelegate.blocker != blocker ||
      oldDelegate.player != player ||
      oldDelegate.padding != padding ||
      oldDelegate.showAreas != showAreas;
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
