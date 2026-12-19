import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:material_ui/material_ui.dart';

/// Side of the GPU render target, in target pixels. One target pixel is one
/// sprite-stack art pixel, so the result is blown up with nearest filtering
/// and keeps the stepped silhouette.
const int _kTargetSide = 256;

const String _kRobotAsset = 'assets/robot_stack.png';
const int _kRobotSlices = 24;

void main() {
  runApp(const GpuExampleApp());
}

class GpuExampleApp extends StatelessWidget {
  const GpuExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'flutter_sprite_stack_gpu',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4FC3F7),
          brightness: Brightness.dark,
        ),
      ),
      home: const GpuDemoPage(),
    );
  }
}

class GpuDemoPage extends StatefulWidget {
  const GpuDemoPage({super.key});

  @override
  State<GpuDemoPage> createState() => _GpuDemoPageState();
}

class _GpuDemoPageState extends State<GpuDemoPage>
    with SingleTickerProviderStateMixin {
  SpriteStack? _stack;
  SpriteStackAtlas? _atlas;
  SpriteStackGpuRenderer? _renderer;
  SpriteStackScene? _scene;
  Ticker? _ticker;

  /// The last frame rendered on the GPU, painted by [_FramePainter].
  ui.Image? _frame;
  String? _error;

  double _yaw = 0.6;
  double _pitch = SpriteStack.defaultPitch;
  double _scale = 1.7;
  double _spacing = 1.5;
  int _sliceStep = 1;
  bool _spinning = true;
  bool _showScene = false;
  bool _outlines = true;

  Duration _lastTick = Duration.zero;
  double _fps = 0;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _frame?.dispose();
    _renderer?.dispose();
    _atlas?.dispose();
    _stack?.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      final stack = await SpriteStack.load(
        _kRobotAsset,
        sliceCount: _kRobotSlices,
      );
      final atlas = await SpriteStackAtlas.pack([stack]);
      final renderer = SpriteStackGpuRenderer(atlas: atlas);
      await renderer.initialize();
      if (!mounted) {
        renderer.dispose();
        atlas.dispose();
        stack.dispose();
        return;
      }
      setState(() {
        _stack = stack;
        _atlas = atlas;
        _renderer = renderer;
        _scene = _buildScene(stack);
      });
      _renderOnce();
      _ticker = createTicker(_onTick)..start();
    } catch (error, stackTrace) {
      if (!mounted) return;
      setState(() => _error = '$error\n\n$stackTrace');
    }
  }

  /// A small diorama: the robot on a 5x3 grid under an orbiting camera, on a
  /// checker floor below a gradient sky. The core scene decides the
  /// projection, the culling, the slice LOD and the colours of the sky and
  /// ground; the GPU only paints the quads.
  SpriteStackScene _buildScene(SpriteStack stack) {
    final objects = <SpriteStackSceneObject>[];
    for (var row = -1; row <= 1; row++) {
      for (var col = -2; col <= 2; col++) {
        objects.add(
          SpriteStackSceneObject(
            stack: stack,
            position: SpriteStackPoint(col * 70.0, row * 70.0, 0),
            scale: 1.2,
          ),
        );
      }
    }
    return SpriteStackScene(
      camera: SpriteStackCamera.orbit(yaw: 0.6, pitch: 0.55, distance: 900),
      zoom: 1.5,
      sky: const SpriteStackSky(
        top: Color(0xFF08111C),
        horizon: Color(0xFF25405A),
        bottom: Color(0xFF0E1822),
      ),
      ground: const SpriteStackGround(
        extent: 900,
        step: 100,
        cellSize: 100,
        checker: <Color>[Color(0xFF1A2836), Color(0xFF1F3040)],
        color: Color(0x1AFFFFFF),
        axisColor: Color(0x33FFFFFF),
        fadeColor: Color(0xFF0E1822),
        fadeDistance: 1500,
      ),
      objects: objects,
    );
  }

  void _onTick(Duration elapsed) {
    final delta = (elapsed - _lastTick).inMicroseconds / 1000000;
    _lastTick = elapsed;
    if (delta > 0) {
      final instant = 1 / delta;
      _fps = _fps == 0 ? instant : _fps * 0.9 + instant * 0.1;
    }
    if (_spinning) {
      _yaw += delta * 1.1;
      _scene?.camera.yaw += delta * 0.35;
    }
    _renderOnce();
  }

  void _renderOnce() {
    final renderer = _renderer;
    if (renderer == null || !mounted) return;

    final scene = _scene;
    final ui.Image image;
    if (_showScene && scene != null) {
      // The ink pass is the scene's own flag: turning it off shows the props
      // without their ring, with no rebuild of the quads' source data.
      scene.drawOutlines = _outlines;
      image = renderer.renderScene(
        scene: scene,
        width: _kTargetSide,
        height: _kTargetSide,
        clearColor: const Color(0xFF1B2430),
      );
    } else {
      image = renderer.render(
        width: _kTargetSide,
        height: _kTargetSide,
        clearColor: const Color(0xFF1B2430),
        draws: [
          _drawAt(const Offset(64, 216), _yaw, depth: 0),
          _drawAt(const Offset(196, 216), -_yaw, depth: 0),
          _drawAt(const Offset(130, 200), _yaw * 1.7, depth: 1),
        ],
      );
    }
    final previous = _frame;
    setState(() => _frame = image);
    if (previous != null) {
      // Let one frame finish painting the old image before freeing it.
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  GpuSpriteStackDraw _drawAt(
    Offset position,
    double yaw, {
    required double depth,
  }) {
    return GpuSpriteStackDraw(
      stack: _stack!,
      position: position,
      yaw: yaw,
      pitch: _pitch,
      scale: _scale,
      spacing: _spacing,
      sliceStep: _sliceStep,
      depth: depth,
    );
  }

  void _update(VoidCallback change) {
    setState(change);
    _renderOnce();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('flutter_sprite_stack_gpu')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: SelectableText(
              'The GPU renderer failed to start:\n\n$error',
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('flutter_sprite_stack_gpu'),
        actions: [
          IconButton(
            tooltip: _showScene ? 'Sprites' : 'Scene',
            icon: Icon(_showScene ? Icons.grid_view : Icons.view_in_ar),
            onPressed: () => _update(() => _showScene = !_showScene),
          ),
          IconButton(
            tooltip: _spinning ? 'Pause' : 'Play',
            icon: Icon(_spinning ? Icons.pause : Icons.play_arrow),
            onPressed: () => setState(() => _spinning = !_spinning),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: _frame == null
                    ? const CircularProgressIndicator()
                    : Padding(
                        padding: const EdgeInsets.all(12),
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: CustomPaint(
                            painter: _FramePainter(_frame),
                            size: Size.infinite,
                          ),
                        ),
                      ),
              ),
            ),
            if (_showScene)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    const Text('outline'),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Switch(
                          value: _outlines,
                          onChanged: (value) =>
                              _update(() => _outlines = value),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (!_showScene) ...[
              _slider(
                label: 'pitch',
                value: _pitch,
                min: 0.2,
                max: math.pi / 2,
                display: _pitch.toStringAsFixed(2),
                onChanged: (value) => _update(() => _pitch = value),
              ),
              _slider(
                label: 'scale',
                value: _scale,
                min: 1.0,
                max: 2.6,
                display: _scale.toStringAsFixed(2),
                onChanged: (value) => _update(() => _scale = value),
              ),
              _slider(
                label: 'spacing',
                value: _spacing,
                min: 1.0,
                max: 2.5,
                display: _spacing.toStringAsFixed(2),
                onChanged: (value) => _update(() => _spacing = value),
              ),
              _slider(
                label: 'sliceStep',
                value: _sliceStep.toDouble(),
                min: 1,
                max: 4,
                divisions: 3,
                display: '$_sliceStep',
                onChanged: (value) => _update(() => _sliceStep = value.round()),
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _showScene
                    ? '${_kTargetSide}x$_kTargetSide target px · '
                        '${_renderer?.lastSceneStats ?? ''} · '
                        '${_fps.toStringAsFixed(0)} fps'
                    : '${_kTargetSide}x$_kTargetSide target px · '
                        '${_fps.toStringAsFixed(0)} fps',
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required String display,
    int? divisions,
    required ValueChanged<double> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          SizedBox(width: 72, child: Text(label)),
          Expanded(
            child: Slider(
              value: value.clamp(min, max).toDouble(),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 44,
            child: Text(display, textAlign: TextAlign.end),
          ),
        ],
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.image);

  final ui.Image? image;

  @override
  void paint(Canvas canvas, Size size) {
    final image = this.image;
    if (image == null) return;
    final source = ui.Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    canvas.drawImageRect(
      image,
      source,
      Offset.zero & size,
      Paint()
        ..filterQuality = FilterQuality.none
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_FramePainter oldDelegate) => oldDelegate.image != image;
}
