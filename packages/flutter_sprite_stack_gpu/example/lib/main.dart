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

const Color _kClearColor = Color(0xFF1B2430);

/// The three stacks the demo packs into one atlas, with the number of
/// cross-sections each strip holds.
const String _kRobotAsset = 'assets/robot_stack.png';
const int _kRobotSlices = 24;
const String _kHouseAsset = 'assets/house_stack.png';
const int _kHouseSlices = 29;
const String _kTreeAsset = 'assets/tree_stack.png';
const int _kTreeSlices = 43;

/// Prop counts the stress scene offers.
const List<int> _kStressCounts = <int>[250, 500, 1000, 2000, 5000];

/// World distance between two props of the stress grid.
const double _kStressSpacing = 12;

/// Scale of each stress prop: small enough that a 256 px target holds
/// hundreds of them at once.
const double _kStressScale = 0.25;

enum _DemoMode { sprites, scene, stress }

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
  SpriteStack? _robot;
  SpriteStack? _house;
  SpriteStack? _tree;
  SpriteStackAtlas? _atlas;
  SpriteStackGpuRenderer? _renderer;
  SpriteStackScene? _diorama;
  SpriteStackScene? _stress;
  Ticker? _ticker;

  /// The last frame rendered on the GPU, painted by [_FramePainter].
  ui.Image? _frame;
  String? _error;

  _DemoMode _mode = _DemoMode.sprites;

  // Sprites mode: the three stacks on a flat background.
  double _yaw = 0.6;
  double _pitch = SpriteStack.defaultPitch;
  double _scale = 1.7;
  double _spacing = 1;
  int _sliceStep = 1;
  double _roll = 0;

  // Scene mode: the diorama camera.
  double _sceneYaw = 0.6;
  double _scenePitch = 0.55;
  double _sceneZoom = 1.5;

  // Stress mode: an orbit camera over a crowd of props.
  double _stressYaw = 0.6;
  double _stressPitch = 0.62;
  double _stressZoom = 1.0;
  int _stressIndex = 2;
  int _stressCount = _kStressCounts[2];
  bool _sliceLod = true;
  bool _culling = true;

  bool _spinning = true;
  bool _outlines = true;
  bool _shadows = true;
  bool _cutout = false;

  /// The robot the cutout window follows in the Scene mode.
  SpriteStackSceneObject? _cutoutSubject;

  /// Front of the `SliceCut` applied to the houses, in slices.
  double _roof = _kHouseSlices.toDouble();

  /// Scale (sprites) and zoom (scene/stress) captured when a pinch starts.
  double _pinchScale = 1;
  double _pinchZoom = 1;

  Duration _lastTick = Duration.zero;
  double _fps = 0;

  /// Smoothed Dart time of the `renderScene` call, in milliseconds.
  ///
  /// It covers the projection, the vertex stream and the submit — not the
  /// GPU's own execution, which happens after the call returns.
  double _cpuMs = 0;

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
    _robot?.dispose();
    _house?.dispose();
    _tree?.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      final robot = await SpriteStack.load(
        _kRobotAsset,
        sliceCount: _kRobotSlices,
      );
      final house = await SpriteStack.load(
        _kHouseAsset,
        sliceCount: _kHouseSlices,
      );
      final tree = await SpriteStack.load(
        _kTreeAsset,
        sliceCount: _kTreeSlices,
      );
      final atlas = await SpriteStackAtlas.pack(<SpriteStack>[
        robot,
        house,
        tree,
      ]);
      final footprints = SpriteStackFootprintAtlas.pack(<SpriteStack>[
        robot,
        house,
        tree,
      ]);
      final renderer = SpriteStackGpuRenderer(
        atlas: atlas,
        footprints: footprints,
      );
      await renderer.initialize();
      if (!mounted) {
        renderer.dispose();
        atlas.dispose();
        robot.dispose();
        house.dispose();
        tree.dispose();
        return;
      }
      setState(() {
        _robot = robot;
        _house = house;
        _tree = tree;
        _atlas = atlas;
        _renderer = renderer;
        _diorama = _buildDiorama();
        _stress = _buildStressScene(_stressCount);
      });
      _renderOnce();
      _ticker = createTicker(_onTick)..start();
    } catch (error, stackTrace) {
      if (!mounted) return;
      setState(() => _error = '$error\n\n$stackTrace');
    }
  }

  /// A diorama: houses at the back, trees in the middle, robots in front, on
  /// a checker floor below a gradient sky. The core scene decides the
  /// projection, the culling, the slice LOD and the colours of the sky and
  /// ground; the GPU only paints the quads.
  SpriteStackScene _buildDiorama() {
    final objects = <SpriteStackSceneObject>[];
    for (var row = -1; row <= 1; row++) {
      for (var col = -2; col <= 2; col++) {
        final SpriteStack stack;
        final double scale;
        if (row == -1) {
          stack = _house!;
          scale = 1.05;
        } else if (row == 0) {
          stack = _tree!;
          scale = 0.95;
        } else {
          stack = _robot!;
          scale = 1.2;
        }
        final object = SpriteStackSceneObject(
          stack: stack,
          position: SpriteStackPoint(col * 78.0, row * 78.0, 0),
          scale: scale,
          yaw: col * 0.12,
          motion: identical(stack, _tree)
              ? StackMotion(
                  sway: 1.4,
                  speed: 1.5,
                  wave: 0.6,
                  phase: col * 0.8,
                )
              : null,
        );
        if (row == 1 && col == 0) _cutoutSubject = object;
        objects.add(object);
      }
    }
    return SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: _sceneYaw,
        pitch: _scenePitch,
        distance: 900,
      ),
      zoom: _sceneZoom,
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

  /// A crowd: [count] props on a square grid, dense enough that a 256 px
  /// target shows several hundred of them at once. The grid is wider than the
  /// view, so a share of the props falls to the culling checks — that is the
  /// point of the mode: the counters and the frame time mean something here.
  SpriteStackScene _buildStressScene(int count) {
    final side = math.sqrt(count).ceil();
    final half = (side - 1) / 2;
    final stacks = <SpriteStack>[_robot!, _tree!, _house!];
    final objects = <SpriteStackSceneObject>[];
    for (var i = 0; i < count; i++) {
      final col = i % side;
      final row = i ~/ side;
      final stack = stacks[(col * 7 + row * 13) % stacks.length];
      objects.add(
        SpriteStackSceneObject(
          stack: stack,
          position: SpriteStackPoint(
            (col - half) * _kStressSpacing,
            (row - half) * _kStressSpacing,
            0,
          ),
          scale: _kStressScale,
          motion: identical(stack, _tree)
              ? StackMotion(sway: 1.0, speed: 1.6, wave: 0.5, phase: col * 0.4)
              : null,
        ),
      );
    }
    return SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: _stressYaw,
        pitch: _stressPitch,
        distance: 900,
      ),
      zoom: _stressZoom,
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
        followCamera: true,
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
      final dt = delta.clamp(0.0, 0.1);
      switch (_mode) {
        case _DemoMode.sprites:
          _yaw += delta * 1.1;
        case _DemoMode.scene:
          _sceneYaw += delta * 0.35;
          _diorama?.update(dt);
        case _DemoMode.stress:
          _stressYaw += delta * 0.35;
          _stress?.update(dt);
      }
    }
    _renderOnce();
  }

  void _renderOnce() {
    final renderer = _renderer;
    if (renderer == null || !mounted) return;

    final ui.Image image;
    switch (_mode) {
      case _DemoMode.sprites:
        image = renderer.render(
          width: _kTargetSide,
          height: _kTargetSide,
          clearColor: _kClearColor,
          draws: <GpuSpriteStackDraw>[
            _spriteDraw(_house!, const Offset(62, 214), yaw: _yaw, depth: 0),
            _spriteDraw(_tree!, const Offset(194, 210), yaw: -_yaw, depth: 0),
            _spriteDraw(
              _robot!,
              const Offset(128, 224),
              yaw: _yaw * 1.7,
              depth: 1,
            ),
          ],
        );
      case _DemoMode.scene:
        final scene = _diorama!;
        scene.camera
          ..yaw = _sceneYaw
          ..pitch = _scenePitch;
        scene.zoom = _sceneZoom;
        scene.drawOutlines = _outlines;
        scene.drawShadows = _shadows;
        final house = _house;
        if (house != null) {
          final cut = _roof >= house.sliceCount ? null : SliceCut(top: _roof);
          for (final object in scene.objects) {
            if (identical(object.stack, house)) object.cut = cut;
          }
        }
        scene.cutout = _cutout
            ? SpriteStackSceneCutout(subject: _cutoutSubject, radius: 70)
            : null;
        image = _renderScene(renderer, scene);
      case _DemoMode.stress:
        final scene = _stress!;
        scene.camera
          ..yaw = _stressYaw
          ..pitch = _stressPitch;
        scene.zoom = _stressZoom;
        scene.drawOutlines = _outlines;
        scene.drawShadows = _shadows;
        scene.sliceLod = _sliceLod;
        scene.minimumProjectedPixels = _culling ? 0.5 : 0;
        image = _renderScene(renderer, scene);
    }
    final previous = _frame;
    setState(() => _frame = image);
    if (previous != null) {
      // Let one frame finish painting the old image before freeing it.
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  ui.Image _renderScene(
    SpriteStackGpuRenderer renderer,
    SpriteStackScene scene,
  ) {
    final stopwatch = Stopwatch()..start();
    final image = renderer.renderScene(
      scene: scene,
      width: _kTargetSide,
      height: _kTargetSide,
      clearColor: _kClearColor,
    );
    stopwatch.stop();
    final ms = stopwatch.elapsedMicroseconds / 1000;
    _cpuMs = _cpuMs == 0 ? ms : _cpuMs * 0.8 + ms * 0.2;
    return image;
  }

  GpuSpriteStackDraw _spriteDraw(
    SpriteStack stack,
    Offset position, {
    required double yaw,
    required double depth,
  }) {
    return GpuSpriteStackDraw(
      stack: stack,
      position: position,
      yaw: yaw,
      pitch: _pitch,
      scale: _scale,
      spacing: _spacing,
      sliceStep: _sliceStep,
      depth: depth,
      roll: _roll,
      rollPivot: 0.5,
    );
  }

  void _onScaleStart(ScaleStartDetails details) {
    _pinchScale = _scale;
    _pinchZoom = _mode == _DemoMode.stress ? _stressZoom : _sceneZoom;
    if (_spinning) setState(() => _spinning = false);
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final dx = details.focalPointDelta.dx;
    final dy = details.focalPointDelta.dy;
    setState(() {
      switch (_mode) {
        case _DemoMode.sprites:
          _yaw += dx * 0.012;
          _pitch =
              (_pitch + dy * 0.004).clamp(0.15, math.pi / 2 - 0.01).toDouble();
          _scale = (_pinchScale * details.scale).clamp(0.6, 4.0).toDouble();
        case _DemoMode.scene:
          _sceneYaw += dx * 0.01;
          _scenePitch = (_scenePitch + dy * 0.004)
              .clamp(0.08, SpriteStackCamera.maxPitch)
              .toDouble();
          _sceneZoom = (_pinchZoom * details.scale).clamp(0.4, 4.0).toDouble();
        case _DemoMode.stress:
          _stressYaw += dx * 0.01;
          _stressPitch = (_stressPitch + dy * 0.004)
              .clamp(0.08, SpriteStackCamera.maxPitch)
              .toDouble();
          _stressZoom =
              (_pinchZoom * details.scale).clamp(0.15, 2.0).toDouble();
      }
    });
    _renderOnce();
  }

  void _setMode(_DemoMode mode) {
    if (mode == _mode) return;
    setState(() => _mode = mode);
    _renderOnce();
  }

  void _resetView() {
    _update(() {
      switch (_mode) {
        case _DemoMode.sprites:
          _yaw = 0.6;
          _pitch = SpriteStack.defaultPitch;
          _scale = 1.7;
          _spacing = 1;
          _sliceStep = 1;
          _roll = 0;
        case _DemoMode.scene:
          _sceneYaw = 0.6;
          _scenePitch = 0.55;
          _sceneZoom = 1.5;
          _roof = _kHouseSlices.toDouble();
        case _DemoMode.stress:
          _stressYaw = 0.6;
          _stressPitch = 0.62;
          _stressZoom = 1.0;
      }
    });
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

    final stats = _renderer?.lastSceneStats;

    return Scaffold(
      appBar: AppBar(
        title: const Text('flutter_sprite_stack_gpu'),
        actions: [
          IconButton(
            tooltip: 'Reset view',
            icon: const Icon(Icons.refresh),
            onPressed: _resetView,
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
                          child: MouseRegion(
                            cursor: SystemMouseCursors.grab,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onScaleStart: _onScaleStart,
                              onScaleUpdate: _onScaleUpdate,
                              child: CustomPaint(
                                painter: _FramePainter(_frame),
                                size: Size.infinite,
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                _mode == _DemoMode.sprites
                    ? 'drag: turn · pinch: scale'
                    : 'drag: orbit · pinch: zoom',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<_DemoMode>(
                showSelectedIcon: false,
                segments: const <ButtonSegment<_DemoMode>>[
                  ButtonSegment<_DemoMode>(
                    value: _DemoMode.sprites,
                    label: Text('Sprites'),
                  ),
                  ButtonSegment<_DemoMode>(
                    value: _DemoMode.scene,
                    label: Text('Scene'),
                  ),
                  ButtonSegment<_DemoMode>(
                    value: _DemoMode.stress,
                    label: Text('Stress'),
                  ),
                ],
                selected: <_DemoMode>{_mode},
                onSelectionChanged: (selection) => _setMode(selection.first),
              ),
            ),
            ..._controls(),
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 12),
              child: Text(
                _footer(stats),
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _controls() {
    switch (_mode) {
      case _DemoMode.sprites:
        return <Widget>[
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
          _slider(
            label: 'roll',
            value: _roll,
            min: -0.6,
            max: 0.6,
            display: _roll.toStringAsFixed(2),
            onChanged: (value) => _update(() => _roll = value),
          ),
        ];
      case _DemoMode.scene:
        return <Widget>[
          _switchRow(
            'outline',
            _outlines,
            (value) => _update(() => _outlines = value),
          ),
          _switchRow(
            'shadow',
            _shadows,
            (value) => _update(() => _shadows = value),
          ),
          _switchRow(
            'cutout',
            _cutout,
            (value) => _update(() => _cutout = value),
          ),
          _slider(
            label: 'roof',
            value: _roof,
            min: 0,
            max: _kHouseSlices.toDouble(),
            divisions: _kHouseSlices,
            display: '${_roof.round()}',
            onChanged: (value) => _update(() => _roof = value.roundToDouble()),
          ),
        ];
      case _DemoMode.stress:
        return <Widget>[
          _slider(
            label: 'props',
            value: _stressIndex.toDouble(),
            min: 0,
            max: (_kStressCounts.length - 1).toDouble(),
            divisions: _kStressCounts.length - 1,
            display: '$_stressCount',
            onChanged: (value) => _update(() {
              _stressIndex = value.round();
              _stressCount = _kStressCounts[_stressIndex];
              _stress = _buildStressScene(_stressCount);
            }),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: <Widget>[
                FilterChip(
                  label: const Text('outline'),
                  selected: _outlines,
                  onSelected: (value) => _update(() => _outlines = value),
                ),
                FilterChip(
                  label: const Text('shadow'),
                  selected: _shadows,
                  onSelected: (value) => _update(() => _shadows = value),
                ),
                FilterChip(
                  label: const Text('slice LOD'),
                  selected: _sliceLod,
                  onSelected: (value) => _update(() => _sliceLod = value),
                ),
                FilterChip(
                  label: const Text('culling'),
                  selected: _culling,
                  onSelected: (value) => _update(() => _culling = value),
                ),
              ],
            ),
          ),
        ];
    }
  }

  String _footer(GpuSceneStats? stats) {
    final fps = _fps.toStringAsFixed(0);
    switch (_mode) {
      case _DemoMode.sprites:
        return '${_kTargetSide}x$_kTargetSide target px · $fps fps';
      case _DemoMode.scene:
        return '${_kTargetSide}x$_kTargetSide target px · '
            '${stats ?? ''} · ${_cpuMs.toStringAsFixed(1)} ms · $fps fps';
      case _DemoMode.stress:
        if (stats == null) return '$fps fps';
        return 'drawn ${stats.drawn} · culled ${stats.culled} · '
            'behind ${stats.behindCamera} · tiny ${stats.tooSmall}\n'
            'slices ${stats.slicesDrawn}/${stats.slicesTotal} · '
            'ink ${stats.inkQuads} quads\n'
            'cpu ${_cpuMs.toStringAsFixed(1)} ms · $fps fps';
    }
  }

  Widget _switchRow(
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Text(label),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: Switch(value: value, onChanged: onChanged),
            ),
          ),
        ],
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
