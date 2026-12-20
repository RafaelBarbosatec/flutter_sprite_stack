import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:material_ui/material_ui.dart';

import 'drive_car.dart';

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
const String _kCarAsset = 'assets/car_stack.png';
const int _kCarSlices = 15;

/// The car `SpriteStackGroup` of the Sprites mode: the chassis (the F1 strip
/// with its front tyres erased) plus two single-tyre stacks attached to the
/// sockets the tyres were cut from. The children steer on their own.
const String _kChassisAsset = 'assets/chassis_stack.png';
const int _kChassisSlices = 15;
const String _kWheelLeftAsset = 'assets/wheel_left_stack.png';
const String _kWheelRightAsset = 'assets/wheel_right_stack.png';
const int _kWheelSlices = 12;

/// The helicopter that hovers over the Scene diorama, drawn through a
/// `SpriteStackAnimator`. Its sheet is one rotor quarter-turn in eight frames
/// (24 slices per frame), so the two clips share the whole strip and differ in
/// speed: `idle` is a slow rotor, `full` the fast one.
const String _kHelicopterAsset = 'assets/helicopter_stack.png';
const int _kHelicopterSlices = 24;
const int _kHelicopterFrames = 8;
const double _kRotorIdleFrame = 0.26;
const double _kRotorFullFrame = 0.055;

/// Attach points on the chassis, in its art pixels from the centre of its
/// ground slice — the same numbers the tyres were cut from.
const Map<String, SpriteStackSocket> _kCarSockets = <String, SpriteStackSocket>{
  'wheelFL': SpriteStackSocket(offset: Offset(-12, 18.5)),
  'wheelFR': SpriteStackSocket(offset: Offset(12, 18.5)),
};

/// Prop counts the stress scene offers.
const List<int> _kStressCounts = <int>[250, 500, 1000, 2000, 5000];

/// World distance between two props of the stress grid.
const double _kStressSpacing = 12;

/// Scale of each stress prop: small enough that a 256 px target holds
/// hundreds of them at once.
const double _kStressScale = 0.25;

enum _DemoMode { sprites, scene, stress, drive }

// The residential block the Drive mode drives around: streets on a grid, one
// house per block and trees in the corners.
const double _kBlockPitch = 260;
const double _kRoadHalf = 32;
const double _kSidewalk = 10;
const Color _kAsphalt = Color(0xFF34383D);
const Color _kConcrete = Color(0xFF8C8D88);
const Color _kGrassA = Color(0xFF33512F);
const Color _kGrassB = Color(0xFF2E4A2B);
const Color _kWorldHorizon = Color(0xFF9EC4E2);
const Color _kWorldBottom = Color(0xFF6B8CA6);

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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  SpriteStack? _robot;
  SpriteStack? _house;
  SpriteStack? _tree;
  SpriteStack? _car;
  SpriteStack? _chassis;
  SpriteStack? _wheelLeft;
  SpriteStack? _wheelRight;
  SpriteStack? _helicopter;
  SpriteStackAnimator? _rotor;
  SpriteStackSceneObject? _helicopterObject;
  SpriteStackGroup? _carGroup;
  SpriteStackChild? _wheelFL;
  SpriteStackChild? _wheelFR;
  SpriteStackAtlas? _atlas;
  SpriteStackGpuRenderer? _renderer;
  SpriteStackScene? _diorama;
  SpriteStackScene? _stress;
  SpriteStackScene? _world;
  SpriteStackSceneObject? _worldCar;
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

  /// Whether the robot slot draws the car [SpriteStackGroup] (chassis plus two
  /// steering front wheels) instead of the robot, and the wheels' steering.
  bool _showGroup = false;
  double _steer = 0;

  /// Name of the clip the helicopter is playing: `idle` or `full`.
  String _rotorClip = 'idle';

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
  bool _cutout = true;

  /// The robot the cutout window follows in the Scene mode.
  SpriteStackSceneObject? _cutoutSubject;

  // Drive mode: the car on the grid of streets, and the chase camera.
  final SpriteStackFollowCamera _follow = SpriteStackFollowCamera(
    positionRate: 6,
    yawRate: 3,
    lookAhead: 40,
    height: 26,
  );
  final DriveCar _driveCar = DriveCar();
  final List<GpuGroundPatch> _worldPatches = <GpuGroundPatch>[];
  bool _driveUp = false;
  bool _driveDown = false;
  bool _driveLeft = false;
  bool _driveRight = false;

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
    // Keys are read straight from the hardware keyboard instead of a focused
    // `KeyboardListener`: the FocusManager's default shortcut for the arrow
    // keys moves focus to the nearest control, so the key-up would be
    // delivered elsewhere and the throttle would stay held.
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Switching apps swallows the key-up: drop every held input.
    if (state != AppLifecycleState.resumed) _clearDriveInput();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.dispose();
    _renderer?.dispose();
    _atlas?.dispose();
    _robot?.dispose();
    _house?.dispose();
    _tree?.dispose();
    _car?.dispose();
    _chassis?.dispose();
    _wheelLeft?.dispose();
    _wheelRight?.dispose();
    _helicopter?.dispose();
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
      final car = await SpriteStack.load(_kCarAsset, sliceCount: _kCarSlices);
      final chassis = await SpriteStack.load(
        _kChassisAsset,
        sliceCount: _kChassisSlices,
      );
      final wheelLeft = await SpriteStack.load(
        _kWheelLeftAsset,
        sliceCount: _kWheelSlices,
      );
      final wheelRight = await SpriteStack.load(
        _kWheelRightAsset,
        sliceCount: _kWheelSlices,
      );
      final helicopter = await SpriteStack.load(
        _kHelicopterAsset,
        sliceCount: _kHelicopterSlices,
        frameCount: _kHelicopterFrames,
      );
      // One animator, two clips on the same strip. The sheet holds a single
      // quarter-turn of the rotor in eight frames, so a shorter frame range
      // would jump back at the loop; `idle` and `full` differ in frame
      // duration instead.
      final rotor = SpriteStackAnimator(
        <String, SpriteStackClip>{
          'idle': SpriteStackClip(
            helicopter,
            frameDuration: _kRotorIdleFrame,
          ),
          'full': SpriteStackClip(
            helicopter,
            frameDuration: _kRotorFullFrame,
          ),
        },
        clip: _rotorClip,
      );
      final wheelFL = SpriteStackChild(
        name: 'wheelFL',
        stack: wheelLeft,
        socket: 'wheelFL',
      );
      final wheelFR = SpriteStackChild(
        name: 'wheelFR',
        stack: wheelRight,
        socket: 'wheelFR',
      );
      final carGroup = SpriteStackGroup(
        chassis,
        sockets: _kCarSockets,
        children: <SpriteStackChild>[wheelFL, wheelFR],
      );
      final stacks = <SpriteStack>[
        robot,
        house,
        tree,
        car,
        chassis,
        wheelLeft,
        wheelRight,
        helicopter,
      ];
      final atlas = await SpriteStackAtlas.pack(stacks);
      final footprints = SpriteStackFootprintAtlas.pack(
        stacks,
        groups: <SpriteStackGroup>[carGroup],
      );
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
        car.dispose();
        chassis.dispose();
        wheelLeft.dispose();
        wheelRight.dispose();
        helicopter.dispose();
        return;
      }
      setState(() {
        _robot = robot;
        _house = house;
        _tree = tree;
        _car = car;
        _chassis = chassis;
        _wheelLeft = wheelLeft;
        _wheelRight = wheelRight;
        _helicopter = helicopter;
        _rotor = rotor;
        _carGroup = carGroup;
        _wheelFL = wheelFL;
        _wheelFR = wheelFR;
        _atlas = atlas;
        _renderer = renderer;
        _diorama = _buildDiorama();
        _stress = _buildStressScene(_stressCount);
        _world = _buildWorld();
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
    // The helicopter hovers over the middle of the diorama on its own
    // `SpriteStackAnimator`: `scene.update(dt)` steps the clips and copies the
    // frame, and the GPU draws whichever frame the active clip is on.
    final helicopter = SpriteStackSceneObject(
      stack: _helicopter!,
      position: SpriteStackPoint(0, -20, 32),
      scale: 0.72,
      yaw: 0.5,
      animation: _rotor,
    );
    _helicopterObject = helicopter;
    objects.add(helicopter);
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

  /// A residential block: streets on a grid painted into the ground cells, one
  /// house per block, trees in the corners. Everything solid goes into
  /// [_driveCar]'s solids so the car can bump into it.
  SpriteStackScene _buildWorld() {
    final objects = <SpriteStackSceneObject>[];
    final random = math.Random(11);
    _driveCar.solids.clear();
    _buildWorldPatches();
    for (var i = -3; i < 3; i++) {
      for (var j = -3; j < 3; j++) {
        final cx = (i + 0.5) * _kBlockPitch;
        final cy = (j + 0.5) * _kBlockPitch;
        final houseScale = 1.2 + random.nextDouble() * 0.3;
        objects.add(
          SpriteStackSceneObject(
            stack: _house!,
            position: SpriteStackPoint(cx, cy, 0),
            scale: houseScale,
            yaw: random.nextInt(4) * math.pi / 2,
          ),
        );
        _driveCar.solids.add(
          Rect.fromCenter(
            center: Offset(cx, cy),
            width: 48 * houseScale * 0.8,
            height: 48 * houseScale * 0.8,
          ),
        );
        for (var k = 0; k < 3; k++) {
          final tx = cx + (k.isEven ? 1 : -1) * (62 + random.nextDouble() * 22);
          final ty = cy + (k == 0 ? 1 : -1) * (56 + random.nextDouble() * 26);
          final treeScale = 1.0 + random.nextDouble() * 0.4;
          objects.add(
            SpriteStackSceneObject(
              stack: _tree!,
              position: SpriteStackPoint(tx, ty, 0),
              scale: treeScale,
              motion: StackMotion(
                sway: 1.2,
                speed: 1.5,
                wave: 0.6,
                phase: random.nextDouble() * math.pi * 2,
              ),
            ),
          );
          _driveCar.solids.add(
            Rect.fromCenter(
              center: Offset(tx, ty),
              width: 10 * treeScale,
              height: 10 * treeScale,
            ),
          );
        }
      }
    }
    final car = SpriteStackSceneObject(
      stack: _car!,
      position:
          SpriteStackPoint(_driveCar.position.dx, _driveCar.position.dy, 0),
      yaw: _driveCar.yaw,
      scale: 1,
    );
    _worldCar = car;
    objects.add(car);
    return SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: _driveCar.yaw,
        pitch: 0.6,
        distance: 800,
        target: SpriteStackPoint(
          _driveCar.position.dx,
          _driveCar.position.dy,
          26,
        ),
      ),
      zoom: 1.0,
      sky: const SpriteStackSky(
        top: Color(0xFF1D3D63),
        horizon: _kWorldHorizon,
        bottom: _kWorldBottom,
      ),
      // The floor is painted with explicit patches (see [_buildWorldPatches]):
      // a cell grid would have to be tiny — 5-unit cells over this view is
      // tens of thousands of quads — while the neighbourhood is a few dozen.
      ground: const SpriteStackGround(
        extent: 2000,
        step: 0,
        cellSize: 0,
      ),
      objects: objects,
    );
  }

  /// The neighbourhood floor as world rectangles, in paint order: grass under
  /// everything, then the block lawns (alternating two tones), then the
  /// concrete sidewalks, then the asphalt streets on top.
  void _buildWorldPatches() {
    const reach = 900.0;
    const curb = _kRoadHalf + _kSidewalk;
    final patches = _worldPatches..clear();
    patches.add(
      const GpuGroundPatch(
        rect: Rect.fromLTRB(-2000, -2000, 2000, 2000),
        color: _kGrassB,
      ),
    );
    for (var i = -3; i < 3; i++) {
      for (var j = -3; j < 3; j++) {
        final cx = (i + 0.5) * _kBlockPitch;
        final cy = (j + 0.5) * _kBlockPitch;
        final inner = _kBlockPitch / 2 - curb;
        patches.add(
          GpuGroundPatch(
            rect: Rect.fromLTRB(cx - inner, cy - inner, cx + inner, cy + inner),
            color: (i + j).isEven ? _kGrassA : _kGrassB,
          ),
        );
      }
    }
    for (var k = -3; k <= 3; k++) {
      final line = k * _kBlockPitch;
      patches
        ..add(
          GpuGroundPatch(
            rect: Rect.fromLTRB(line - curb, -reach, line + curb, reach),
            color: _kConcrete,
          ),
        )
        ..add(
          GpuGroundPatch(
            rect: Rect.fromLTRB(-reach, line - curb, reach, line + curb),
            color: _kConcrete,
          ),
        );
    }
    for (var k = -3; k <= 3; k++) {
      final line = k * _kBlockPitch;
      patches
        ..add(
          GpuGroundPatch(
            rect: Rect.fromLTRB(
              line - _kRoadHalf,
              -reach,
              line + _kRoadHalf,
              reach,
            ),
            color: _kAsphalt,
          ),
        )
        ..add(
          GpuGroundPatch(
            rect: Rect.fromLTRB(
              -reach,
              line - _kRoadHalf,
              reach,
              line + _kRoadHalf,
            ),
            color: _kAsphalt,
          ),
        );
    }
  }

  /// Arcade car physics: throttle / brake, steering that needs speed, and a
  /// bump against the houses and trees. The handling itself lives in
  /// [DriveCar] so it can be tested headlessly.
  void _drive(double dt, {required double throttle, required double steer}) {
    _driveCar.step(dt, throttle: throttle, steer: steer);
  }

  /// Moves the car object and the chase camera to the car's pose.
  void _syncCar(double dt) {
    final car = _worldCar;
    if (car != null) {
      car.position = SpriteStackPoint(
        _driveCar.position.dx,
        _driveCar.position.dy,
        0,
      );
      car.yaw = _driveCar.yaw;
    }
    final world = _world;
    if (world != null) {
      final forward = _driveCar.forward;
      _follow.update(
        world.camera,
        subject: SpriteStackPoint(
          _driveCar.position.dx,
          _driveCar.position.dy,
          0,
        ),
        yaw: _driveCar.yaw,
        velocity: SpriteStackPoint(
          forward.dx * _driveCar.speed,
          forward.dy * _driveCar.speed,
          0,
        ),
        dt: dt,
      );
      world.update(dt);
    }
  }

  /// Puts the chase camera straight behind the car.
  void _snapCamera() {
    final world = _world;
    if (world == null) return;
    world.camera
      ..yaw = _driveCar.yaw
      ..target = SpriteStackPoint(
        _driveCar.position.dx,
        _driveCar.position.dy,
        26,
      );
  }

  /// Drops every held drive input.
  void _clearDriveInput() {
    _driveUp = false;
    _driveDown = false;
    _driveLeft = false;
    _driveRight = false;
  }

  /// The global keyboard handler.
  ///
  /// It reads the hardware keyboard instead of a focused `KeyboardListener`
  /// on purpose: Flutter's default shortcut for the arrow keys is
  /// `DirectionalFocusIntent`, which moves focus to the nearest control — the
  /// listener then never saw the key-up and the throttle stayed held (the car
  /// would not stop, and pressing down cancelled out against the stuck up).
  /// Returning `true` (handled) in the Drive mode keeps the arrows for the
  /// car; the other modes leave them to the framework.
  bool _onKey(KeyEvent event) {
    final down = event is KeyDownEvent || event is KeyRepeatEvent;
    final up = event is KeyUpEvent;
    if (!down && !up) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.keyW) {
      _driveUp = down;
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.keyS) {
      _driveDown = down;
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.keyA) {
      _driveLeft = down;
    } else if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.keyD) {
      _driveRight = down;
    } else {
      return false;
    }
    // Consume the key — the key-up included — only while driving, so the
    // framework does not steal the arrows for focus traversal; the other modes
    // leave them to the UI.
    return _mode == _DemoMode.drive;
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
        case _DemoMode.drive:
          _drive(
            dt,
            throttle: (_driveUp ? 1 : 0) - (_driveDown ? 1 : 0),
            steer: (_driveRight ? 1 : 0) - (_driveLeft ? 1 : 0),
          );
          _syncCar(dt);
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
        final group = _carGroup;
        final showGroup = _showGroup && group != null;
        _wheelFL?.yaw = _steer;
        _wheelFR?.yaw = _steer;
        image = renderer.render(
          width: _kTargetSide,
          height: _kTargetSide,
          clearColor: _kClearColor,
          draws: <GpuSpriteStackDraw>[
            _spriteDraw(_house!, const Offset(62, 214), yaw: _yaw, depth: 0),
            _spriteDraw(_tree!, const Offset(194, 210), yaw: -_yaw, depth: 0),
            if (showGroup)
              GpuSpriteStackDraw(
                group: group,
                position: const Offset(128, 224),
                yaw: _yaw,
                pitch: _pitch,
                scale: _scale,
                spacing: _spacing,
                sliceStep: _sliceStep,
                depth: 1,
                roll: _roll,
                rollPivot: 0.5,
              )
            else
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
      case _DemoMode.drive:
        final world = _world!;
        world.cutout = _cutout
            ? SpriteStackSceneCutout(
                subject: _worldCar,
                radius: 76,
                feather: 0.4,
                subjectHeight: 14,
              )
            : null;
        image = _renderScene(renderer, world, ground: _worldPatches);
    }
    setState(() => _frame = image);
  }

  ui.Image _renderScene(
    SpriteStackGpuRenderer renderer,
    SpriteStackScene scene, {
    List<GpuGroundPatch>? ground,
  }) {
    final stopwatch = Stopwatch()..start();
    final image = renderer.renderScene(
      scene: scene,
      width: _kTargetSide,
      height: _kTargetSide,
      clearColor: _kClearColor,
      ground: ground,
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
        case _DemoMode.drive:
          break;
      }
    });
    _renderOnce();
  }

  void _setMode(_DemoMode mode) {
    if (mode == _mode) return;
    _clearDriveInput();
    setState(() => _mode = mode);
    if (mode == _DemoMode.drive) {
      _syncCar(0);
      _snapCamera();
    }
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
          _steer = 0;
        case _DemoMode.scene:
          _sceneYaw = 0.6;
          _scenePitch = 0.55;
          _sceneZoom = 1.5;
          _roof = _kHouseSlices.toDouble();
          _rotorClip = 'idle';
          _rotor?.play('idle', restart: true);
          _helicopterObject?.frame = 0;
        case _DemoMode.stress:
          _stressYaw = 0.6;
          _stressPitch = 0.62;
          _stressZoom = 1.0;
        case _DemoMode.drive:
          _driveCar.reset();
          _clearDriveInput();
          _syncCar(0);
          _snapCamera();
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
            onPressed: () {
              if (_spinning) _clearDriveInput();
              setState(() => _spinning = !_spinning);
            },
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
                              onScaleStart: _mode == _DemoMode.drive
                                  ? null
                                  : _onScaleStart,
                              onScaleUpdate: _mode == _DemoMode.drive
                                  ? null
                                  : _onScaleUpdate,
                              // The package paints the frame (nearest
                              // filtering, no AA) and frees the image it
                              // replaces once that frame is done.
                              child: SpriteStackGpuFrame(image: _frame),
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
                    : _mode == _DemoMode.drive
                        ? 'arrows / WASD, or hold the buttons'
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
                  ButtonSegment<_DemoMode>(
                    value: _DemoMode.drive,
                    label: Text('Drive'),
                  ),
                ],
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  padding: WidgetStatePropertyAll<EdgeInsets>(
                    EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: <Widget>[
                FilterChip(
                  label: const Text('group car'),
                  selected: _showGroup,
                  onSelected: (value) => _update(() => _showGroup = value),
                ),
              ],
            ),
          ),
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
          if (_showGroup)
            _slider(
              label: 'steer',
              value: _steer,
              min: -0.6,
              max: 0.6,
              display: _steer.toStringAsFixed(2),
              onChanged: (value) => _update(() => _steer = value),
            ),
        ];
      case _DemoMode.scene:
        return <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: <Widget>[
                FilterChip(
                  label: Text('rotor: $_rotorClip'),
                  selected: _rotorClip == 'full',
                  onSelected: (value) => _update(() {
                    _rotorClip = _rotorClip == 'idle' ? 'full' : 'idle';
                    _rotor?.play(_rotorClip);
                    // `scene.update` copies the clip's frame on the next tick;
                    // show the switched clip's first frame right away.
                    final helicopter = _helicopterObject;
                    final rotor = _rotor;
                    if (helicopter != null && rotor != null) {
                      helicopter.frame = rotor.frame;
                    }
                  }),
                ),
              ],
            ),
          ),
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
      case _DemoMode.drive:
        return <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    _HoldButton(
                      icon: Icons.chevron_left,
                      label: 'steer left',
                      onChanged: (value) => _driveLeft = value,
                    ),
                    const SizedBox(width: 8),
                    _HoldButton(
                      icon: Icons.chevron_right,
                      label: 'steer right',
                      onChanged: (value) => _driveRight = value,
                    ),
                  ],
                ),
                Row(
                  children: <Widget>[
                    _HoldButton(
                      icon: Icons.keyboard_arrow_down,
                      label: 'brake / reverse',
                      onChanged: (value) => _driveDown = value,
                    ),
                    const SizedBox(width: 8),
                    _HoldButton(
                      icon: Icons.keyboard_arrow_up,
                      label: 'accelerate',
                      onChanged: (value) => _driveUp = value,
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: <Widget>[
                FilterChip(
                  label: const Text('cutout'),
                  selected: _cutout,
                  onSelected: (value) => _update(() => _cutout = value),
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
      case _DemoMode.drive:
        return '${(_driveCar.speed.abs() * 0.3).round()} km/h · '
            '${_cpuMs.toStringAsFixed(1)} ms · $fps fps\n${stats ?? ''}';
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

/// A press-and-hold button for the Drive mode: it reports `true` on pointer
/// down and `false` on up or cancel, so the ticker can read it as an input.
///
/// A raw [Listener] rather than a `GestureDetector` tap: the pointer events
/// arrive without waiting for the gesture arena (no 100 ms press deadline, no
/// scroll/scale recognizer stealing the release), so the throttle is released
/// the instant the finger lifts.
class _HoldButton extends StatelessWidget {
  const _HoldButton({
    required this.icon,
    required this.label,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => onChanged(true),
          onPointerUp: (_) => onChanged(false),
          onPointerCancel: (_) => onChanged(false),
          child: Container(
            width: 56,
            height: 46,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 26),
          ),
        ),
      ),
    );
  }
}
