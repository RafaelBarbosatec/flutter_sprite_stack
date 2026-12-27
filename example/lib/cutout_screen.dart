import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'demo_shadow.dart';

/// Cutout demo: a robot walks a circle around the house while the camera
/// watches from a fixed 3/4 angle.
///
/// Every time the robot passes behind the house it would disappear. With
/// [SpriteStackSceneCutout] the scene cuts a soft window through the house —
/// or fades the whole prop — so the player stays readable without moving the
/// camera. Keep the framing, clear what covers the subject.
///
/// The radius slider is worth playing with. At the default chase pitch the
/// camera looks down at 49°, so a prop only covers the subject while the depth
/// gap between them is smaller than the prop's height on screen: walk too far
/// behind the house and the robot pops up above the roof instead.
class CutoutScreen extends StatefulWidget {
  const CutoutScreen({super.key});

  @override
  State<CutoutScreen> createState() => _CutoutScreenState();
}

class _CutoutScreenState extends State<CutoutScreen>
    with SingleTickerProviderStateMixin {
  static const double _angularSpeed = 0.45; // radians per second

  final SpriteStackCache _cache = SpriteStackCache();
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);

  late final SpriteStackScene _scene;
  late final SpriteStackSceneCutout _cutout;
  late final Ticker _ticker;

  SpriteStackSceneObject? _robot;
  SpriteStackSceneObject? _house;

  double _angle = 0;
  double _orbit = 110;
  double _radius = 80;
  double _feather = 0.45;
  SpriteStackCutoutMode? _mode = SpriteStackCutoutMode.hole;
  SpriteStackCutoutStyle _style = SpriteStackCutoutStyle.soft;
  double _pixelSize = 2;
  bool _paused = false;
  bool _loading = true;
  String? _error;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: -0.62,
        pitch: SpriteStack.defaultPitch,
        distance: 700,
        target: const SpriteStackPoint(0, 0, 46),
      ),
      zoom: 1.4,
      sky: const SpriteStackSky(
        top: Color(0xFF0A1220),
        horizon: Color(0xFF2C4A63),
        bottom: Color(0xFF17242F),
      ),
      ground: const SpriteStackGround(
        extent: 1800,
        step: 80,
        cellSize: 80,
        checker: [Color(0xFF162632), Color(0xFF1F323E)],
        color: Color(0x332E4050),
        axisColor: Color(0x664E6A84),
        fadeColor: Color(0xFF17242F),
        fadeDistance: 1800,
        followCamera: true,
      ),
    );
    _cutout = SpriteStackSceneCutout(
      radius: _radius,
      feather: _feather,
      mode: SpriteStackCutoutMode.hole,
      fadeOpacity: 0.22,
      style: _style,
      pixelSize: _pixelSize,
      subjectHeight: 12,
    );
    _scene.cutout = _cutout;
    _ticker = createTicker(_tick)..start();
    _load();
  }

  Future<void> _load() async {
    try {
      final robot = await _cache.load('assets/robot_stack.png', sliceCount: 24);
      final house =
          await _cache.load('sprites/house/slices.png', sliceCount: 29);
      if (!mounted) return;

      _robot = SpriteStackSceneObject(
        shadowColor: kDemoShadow,
        stack: robot,
        position: SpriteStackPoint(_orbit, 0, 0),
        scale: 1.3,
        collider: const SpriteStackCollider(),
      );
      _house = SpriteStackSceneObject(
        shadowColor: kDemoShadow,
        stack: house,
        position: SpriteStackPoint.zero,
        scale: 3,
        collider: const SpriteStackCollider(),
      );
      _scene.objects.addAll([_house!, _robot!]);
      _cutout.subject = _robot;

      setState(() => _loading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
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
    robot
      ..position = SpriteStackPoint(
        math.cos(_angle) * _orbit,
        math.sin(_angle) * _orbit,
        0,
      )
      // Face along the tangent, so it reads as walking the circle.
      ..yaw = _angle + math.pi / 2;

    _frame.value++;
  }

  void _setMode(SpriteStackCutoutMode? mode) {
    setState(() {
      _mode = mode;
      _cutout
        ..enabled = mode != null
        ..mode = mode ?? SpriteStackCutoutMode.hole;
    });
  }

  void _toggleStyle() {
    setState(() {
      _style = _style == SpriteStackCutoutStyle.pixel
          ? SpriteStackCutoutStyle.soft
          : SpriteStackCutoutStyle.pixel;
      _cutout.style = _style;
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    _cache.clear();
    super.dispose();
  }

  String get _readout {
    final mode = _mode;
    if (mode == null) return 'cutout off';
    final stats = _scene.stats;
    final style = _style == SpriteStackCutoutStyle.pixel
        ? 'pixel ${_pixelSize.round()}'
        : 'soft';
    return '${mode.name} · $style · r ${_radius.toStringAsFixed(0)} · '
        'cut ${stats.cutouts}/${stats.drawn}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF10141A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF10141A),
        foregroundColor: Colors.white,
        title: const Text('Scene cutout', overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: _style == SpriteStackCutoutStyle.pixel
                ? 'Cutout edge: pixel dither'
                : 'Cutout edge: soft',
            icon: Icon(
              _style == SpriteStackCutoutStyle.pixel
                  ? Icons.grid_on
                  : Icons.blur_on,
            ),
            onPressed: _toggleStyle,
          ),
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
                  SegmentedButton<SpriteStackCutoutMode?>(
                    segments: const [
                      ButtonSegment(value: null, label: Text('Off')),
                      ButtonSegment(
                        value: SpriteStackCutoutMode.hole,
                        label: Text('Hole'),
                      ),
                      ButtonSegment(
                        value: SpriteStackCutoutMode.fade,
                        label: Text('Fade'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (selection) =>
                        _setMode(selection.first),
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  _Slider(
                    label: 'radius',
                    value: _radius,
                    min: 30,
                    max: 140,
                    onChanged: (value) {
                      setState(() => _radius = value);
                      _cutout.radius = value;
                    },
                  ),
                  _Slider(
                    label: 'feather',
                    value: _feather,
                    min: 0,
                    max: 0.9,
                    onChanged: (value) {
                      setState(() => _feather = value);
                      _cutout.feather = value;
                    },
                  ),
                  if (_style == SpriteStackCutoutStyle.pixel)
                    _Slider(
                      label: 'cell',
                      value: _pixelSize,
                      min: 1,
                      max: 8,
                      onChanged: (value) {
                        setState(() => _pixelSize = value);
                        _cutout.pixelSize = value;
                      },
                    ),
                  _Slider(
                    label: 'orbit',
                    value: _orbit,
                    min: 60,
                    max: 200,
                    onChanged: (value) => setState(() => _orbit = value),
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

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 56,
          child: Text(
            label,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            value.toStringAsFixed(value < 1 ? 2 : 0),
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ),
      ],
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
