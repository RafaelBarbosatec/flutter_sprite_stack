import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:material_ui/material_ui.dart';

import 'drive_car.dart';
import 'place_board.dart';
import 'village.dart';

/// Side of the GPU render target, in target pixels. One target pixel is one
/// sprite-stack art pixel, so the result is blown up with nearest filtering
/// and keeps the stepped silhouette.
const int _kTargetSide = 256;

const Color _kClearColor = Color(0xFF1B2430);

/// The render target's size, in target pixels: the canvas space the scene's
/// projection maths (`objectAt`, `groundPointAt`, `projectPoint`) works in.
final Size _kTargetSize = Size(
  _kTargetSide.toDouble(),
  _kTargetSide.toDouble(),
);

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

/// The hero that runs across the front of the Scene diorama. Its sheet holds
/// two clips as frame ranges of one strip (30 slices per frame): `idle` on
/// frames 0–3 and `run` on frames 4–11.
const String _kHeroAsset = 'assets/hero_frames.png';
const int _kHeroSlices = 30;
const int _kHeroFrames = 12;
const double _kHeroIdleFrame = 0.16;
const double _kHeroRunFrame = 0.07;

/// The hero's line across the diorama: depth, half-length and speed (world
/// units per second).
const double _kHeroY = -50;
const double _kHeroPath = 55;
const double _kHeroSpeed = 72;

/// The Field mode: a meadow floored by a tileable grass texture sampled
/// through the perspective ground texture, with swaying grass tufts (a small
/// sprite stack, eight slices of 16x16) and the hero running through it.
const String _kGrassTileAsset = 'assets/grass_tile.png';
const double _kGrassTileSize = 64;
const String _kTuftAsset = 'assets/tuft_stack.png';
const int _kTuftSlices = 8;

/// The boulder cluster the Village mode scatters along the river and the
/// fields. Built by `example/sprites/rock/make_volume.py` in the core example.
const String _kRockAsset = 'assets/rock_stack.png';
const int _kRockSlices = 15;

/// Field camera: shallow enough that the horizon sits inside the viewport and
/// the floor runs away to it.
const double _kFieldDistance = 480;
const double _kFieldYaw = 0.35;
const double _kFieldPitch = 0.2;
const double _kFieldZoom = 1.0;
const SpriteStackPoint _kFieldTarget = SpriteStackPoint(0, 45, 14);

/// The hero's line through the field: depth, half-length and speed.
const double _kFieldHeroY = -6;
const double _kFieldHeroPath = 62;
const double _kFieldHeroSpeed = 54;

/// Attach points on the chassis, in its art pixels from the centre of its
/// ground slice — the same numbers the tyres were cut from.
const Map<String, SpriteStackSocket> _kCarSockets = <String, SpriteStackSocket>{
  'wheelFL': SpriteStackSocket(offset: Offset(-12, 18.5)),
  'wheelFR': SpriteStackSocket(offset: Offset(12, 18.5)),
};

/// How far the front wheels turn in the Drive demo, at full lock, in radians.
const double _kDriveWheelSteer = 0.45;

/// Prop counts the stress scene offers.
const List<int> _kStressCounts = <int>[250, 500, 1000, 2000, 5000];

/// World distance between two props of the stress grid.
const double _kStressSpacing = 12;

/// Scale of each stress prop: small enough that a 256 px target holds
/// hundreds of them at once.
const double _kStressScale = 0.25;

enum _DemoMode { sprites, scene, stress, drive, place, field, village }

// The Place mode: a 5 x 3 snap grid of 40-unit cells, centred so its cell
// boundaries fall on the ground checker (`cellSize` below), plus the camera
// it starts with.
const double _kPlacePitch = 40;
const int _kPlaceColumns = 5;
const int _kPlaceRows = 3;
const SpriteStackPoint _kPlaceCentre = SpriteStackPoint(20, 20, 0);
const double _kPlaceYaw = 0.35;
const double _kPlacePitchAngle = 0.88;
const double _kPlaceZoom = 1.0;

/// Props that start on the Place board: `(column, row, kind)`. The kind is the
/// `userData` name of the object, and only props carrying one can be dragged.
const List<(int, int, String)> _kPlaceLayout = <(int, int, String)>[
  (0, 0, 'tree'),
  (4, 0, 'tree'),
  (0, 2, 'tree'),
  (4, 2, 'tree'),
  (1, 1, 'robot'),
  (3, 1, 'robot'),
  (2, 0, 'house'),
  (2, 2, 'house'),
];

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
  SpriteStack? _hero;
  SpriteStackAnimator? _heroAnimation;
  SpriteStackSceneObject? _heroObject;
  String _heroClip = 'run';
  double _heroDirection = 1;
  SpriteStackGroup? _carGroup;
  SpriteStackChild? _wheelFL;
  SpriteStackChild? _wheelFR;
  SpriteStackAtlas? _atlas;
  SpriteStackGpuRenderer? _renderer;
  SpriteStackScene? _diorama;
  SpriteStackScene? _stress;
  SpriteStackScene? _world;
  SpriteStackSceneObject? _worldCar;

  /// Last steering input of the Drive controls, mirrored on the front wheels.
  double _driveSteer = 0;
  SpriteStackScene? _place;
  PlaceBoard? _placeBoard;

  // Field mode: the grass tuft stack, the decoded grass image (and the ground
  // texture built on it), the scene and its hero.
  SpriteStack? _tuft;
  SpriteStack? _rock;
  ui.Image? _grassImage;
  SpriteStackGroundTexture? _grassTexture;
  SpriteStackScene? _field;
  SpriteStackAnimator? _fieldHeroAnimation;
  SpriteStackSceneObject? _fieldHero;
  double _fieldHeroDirection = 1;
  double _fieldYaw = _kFieldYaw;
  double _fieldPitch = _kFieldPitch;
  double _fieldZoom = _kFieldZoom;

  // Village mode: the town scene and its walking hero. The layout lives in
  // `village.dart`; here the walker moves the hero and the camera toggles
  // between a far overview of the whole diorama and the chase camera.
  SpriteStackScene? _village;
  SpriteStackSceneObject? _villageHero;
  SpriteStackAnimator? _villageHeroAnimation;
  final VillageWalker _walker = VillageWalker(solids: villageSolids);
  final SpriteStackFollowCamera _villageFollowCamera = SpriteStackFollowCamera(
    positionRate: 5,
    yawRate: 4,
    lookAhead: 30,
    height: 20,
  );
  final List<GpuGroundPatch> _villageGround = <GpuGroundPatch>[
    for (final patch in villagePatches)
      GpuGroundPatch(rect: patch.rect, color: patch.color),
  ];
  bool _villageFollow = false;
  double _villageYaw = kVillageOverviewYaw;
  double _villagePitch = kVillageOverviewPitch;
  double _villageZoom = kVillageOverviewZoom;
  bool _walkUp = false;
  bool _walkDown = false;
  bool _walkLeft = false;
  bool _walkRight = false;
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

  // Place mode: the orbit camera, what the last tap selected, the prop being
  // dragged and the cell it would drop on.
  double _placeYaw = _kPlaceYaw;
  double _placePitch = _kPlacePitchAngle;
  double _placeZoom = _kPlaceZoom;
  SpriteStackSceneObject? _placeSelected;
  SpriteStackSceneObject? _placeDragging;
  SpriteStackPoint? _placeTarget;
  bool _placeTargetFree = true;

  /// World offset between the grabbed ground point and the prop's position,
  /// so a drag keeps the prop under the same spot of the art instead of
  /// snapping its centre to the finger.
  Offset _placeGrab = Offset.zero;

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

  /// True while the bench runs, so the button cannot start a second run on the
  /// same renderer.
  bool _benching = false;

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
    if (state != AppLifecycleState.resumed) _clearInput();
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
    _hero?.dispose();
    _tuft?.dispose();
    _grassImage?.dispose();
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
      final heroStack = await SpriteStack.load(
        _kHeroAsset,
        sliceCount: _kHeroSlices,
        frameCount: _kHeroFrames,
      );
      final tuft = await SpriteStack.load(
        _kTuftAsset,
        sliceCount: _kTuftSlices,
      );
      final rock = await SpriteStack.load(
        _kRockAsset,
        sliceCount: _kRockSlices,
      );
      // The grass floor is a decoded image: the perspective mode samples the
      // image itself (the mosaic mode would read its bytes on the CPU), so the
      // renderer uploads it once with `prepareGroundTexture` below.
      final grassData = await rootBundle.load(_kGrassTileAsset);
      final grassCodec = await ui.instantiateImageCodec(
        grassData.buffer.asUint8List(),
      );
      final grassImage = (await grassCodec.getNextFrame()).image;
      final grassTexture = SpriteStackGroundTexture.image(
        grassImage,
        tileSize: _kGrassTileSize,
        filterQuality: ui.FilterQuality.low,
      );
      // One sheet, two clips: the frames are ranges of the same strip, so the
      // animator only swaps the frame it reports — `scene.update` copies it
      // into the prop and the GPU draws whichever frame is current.
      final heroAnimation = SpriteStackAnimator(<String, SpriteStackClip>{
        'idle': SpriteStackClip(
          heroStack,
          firstFrame: 0,
          frameCount: 4,
          frameDuration: _kHeroIdleFrame,
        ),
        'run': SpriteStackClip(
          heroStack,
          firstFrame: 4,
          frameCount: 8,
          frameDuration: _kHeroRunFrame,
        ),
      }, clip: _heroClip);
      // A second animator over the same clip configurations, so the Field
      // mode's hero keeps its own clock.
      final fieldHeroAnimation = SpriteStackAnimator(<String, SpriteStackClip>{
        'run': SpriteStackClip(
          heroStack,
          firstFrame: 4,
          frameCount: 8,
          frameDuration: _kHeroRunFrame,
        ),
      }, clip: 'run');
      // The Village hero walks at its own pace and stands still when let go,
      // so it gets its own animator over the same two clips.
      final villageHeroAnimation =
          SpriteStackAnimator(<String, SpriteStackClip>{
        'idle': SpriteStackClip(
          heroStack,
          firstFrame: 0,
          frameCount: 4,
          frameDuration: _kHeroIdleFrame,
        ),
        'run': SpriteStackClip(
          heroStack,
          firstFrame: 4,
          frameCount: 8,
          frameDuration: _kHeroRunFrame,
        ),
      }, clip: 'idle');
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
        heroStack,
        tuft,
        rock,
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
      // The perspective ground samples a GPU texture: the upload reads the
      // image asynchronously and must finish before the first field frame.
      await renderer.prepareGroundTexture(grassImage);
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
        heroStack.dispose();
        tuft.dispose();
        rock.dispose();
        grassImage.dispose();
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
        _hero = heroStack;
        _heroAnimation = heroAnimation;
        _tuft = tuft;
        _rock = rock;
        _grassImage = grassImage;
        _grassTexture = grassTexture;
        _fieldHeroAnimation = fieldHeroAnimation;
        _villageHeroAnimation = villageHeroAnimation;
        _carGroup = carGroup;
        _wheelFL = wheelFL;
        _wheelFR = wheelFR;
        _atlas = atlas;
        _renderer = renderer;
        _diorama = _buildDiorama();
        _stress = _buildStressScene(_stressCount);
        _world = _buildWorld();
        _place = _buildPlaceScene();
        _field = _buildField();
        _village = _buildVillage();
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
    // The hero runs along a line in front of the diorama on its animator:
    // `scene.update(dt)` steps the active clip and copies the frame into the
    // object, and the GPU draws that frame from the same atlas.
    final hero = SpriteStackSceneObject(
      stack: _hero!,
      position: const SpriteStackPoint(-_kHeroPath, _kHeroY, 0),
      scale: 0.85,
      yaw: -math.pi / 2,
      animation: _heroAnimation,
    );
    _heroObject = hero;
    objects.add(hero);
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

  /// A meadow: a tileable grass floor drawn by the perspective ground texture,
  /// grass tufts swaying with the wind, a house and two trees for depth, and
  /// the hero running across the front.
  ///
  /// The tufts are tiny sprite stacks (eight slices of 16x16) placed by a fixed
  /// seed; their `StackMotion.phase` comes from the world position, so the sway
  /// reads as a wind wave crossing the field instead of every tuft moving in
  /// lockstep. The floor is the piece that needs GPU support: the core scene
  /// decides the projection, `GpuBackdropBatch` builds the screen-space mesh
  /// and the renderer samples the grass image, one tile (64 world units) per
  /// repeat.
  SpriteStackScene _buildField() {
    final objects = <SpriteStackSceneObject>[];
    final tuft = _tuft!;
    final random = math.Random(11);
    for (var i = 0; i < 48; i++) {
      final x = -150 + random.nextDouble() * 300;
      final y = 5 + random.nextDouble() * 210;
      objects.add(
        SpriteStackSceneObject(
          stack: tuft,
          position: SpriteStackPoint(x, y, 0),
          scale: 0.85 + random.nextDouble() * 0.5,
          motion: StackMotion(
            sway: 1.7,
            speed: 1.8,
            wave: 0.9,
            phase: x * 0.05 + y * 0.02,
          ),
        ),
      );
    }
    final house = _house;
    if (house != null) {
      objects.add(
        SpriteStackSceneObject(
          stack: house,
          position: const SpriteStackPoint(8, 250, 0),
          scale: 1.2,
        ),
      );
    }
    final tree = _tree;
    if (tree != null) {
      for (final (x, y) in const <(double, double)>[
        (-105.0, 165.0),
        (95.0, 185.0),
      ]) {
        objects.add(
          SpriteStackSceneObject(
            stack: tree,
            position: SpriteStackPoint(x, y, 0),
            scale: 1.25,
            motion: StackMotion(
              sway: 1.1,
              speed: 1.4,
              wave: 0.5,
              phase: x * 0.05 + y * 0.02,
            ),
          ),
        );
      }
    }
    final hero = SpriteStackSceneObject(
      stack: _hero!,
      position: const SpriteStackPoint(-_kFieldHeroPath, _kFieldHeroY, 0),
      scale: 1.15,
      yaw: -math.pi / 2,
      animation: _fieldHeroAnimation,
    );
    _fieldHero = hero;
    objects.add(hero);
    return SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: _fieldYaw,
        pitch: _fieldPitch,
        distance: _kFieldDistance,
        target: _kFieldTarget,
      ),
      zoom: _fieldZoom,
      sky: const SpriteStackSky(
        top: Color(0xFF5C9FD8),
        horizon: Color(0xFFCFE7F0),
        bottom: Color(0xFF6F9C55),
      ),
      ground: SpriteStackGround(
        extent: 700,
        step: 0,
        cellSize: 64,
        fill: const Color(0xFF3B6A30),
        texture: _grassTexture!,
        textureMode: SpriteStackGroundTextureMode.perspective,
      ),
      objects: objects,
    );
  }

  /// The Village mode: a diorama of a little town — houses around a plaza, a
  /// river with two bridges, dirt roads, crop fields and trees — painted with
  /// the ground patches of `village.dart` and the example's stacks, with the
  /// playable hero standing on the plaza.
  ///
  /// The floor is all [GpuGroundPatch]es (see [_villageGround]), so the scene's
  /// own ground grid is off (`step: 0`, `cellSize: 0`) and only provides the
  /// `extent` the patches are emitted inside.
  SpriteStackScene _buildVillage() {
    final objects = <SpriteStackSceneObject>[];
    for (final prop in villageProps) {
      final stack = switch (prop.kind) {
        VillagePropKind.house => _house!,
        VillagePropKind.tree => _tree!,
        VillagePropKind.rock => _rock!,
        VillagePropKind.tuft => _tuft!,
      };
      objects.add(
        SpriteStackSceneObject(
          stack: stack,
          position: SpriteStackPoint(prop.position.dx, prop.position.dy, 0),
          scale: prop.scale,
          yaw: prop.yaw,
          motion: prop.kind == VillagePropKind.house ||
                  prop.kind == VillagePropKind.rock
              ? null
              : StackMotion(
                  sway: prop.kind == VillagePropKind.tree ? 1.0 : 1.2,
                  speed: 1.5,
                  wave: 0.6,
                  // Tied to the world position so the wind reads as a wave
                  // crossing the town instead of every prop moving in sync.
                  phase: prop.position.dx * 0.05 + prop.position.dy * 0.02,
                ),
        ),
      );
    }
    final hero = SpriteStackSceneObject(
      stack: _hero!,
      position: SpriteStackPoint(
        _walker.position.dx,
        _walker.position.dy,
        0,
      ),
      scale: kVillageHeroScale,
      yaw: _walker.yaw,
      animation: _villageHeroAnimation,
    );
    _villageHero = hero;
    objects.add(hero);
    return SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: _villageYaw,
        pitch: _villagePitch,
        distance: kVillageOverviewDistance,
        target: kVillageTarget,
      ),
      zoom: _villageZoom,
      sky: const SpriteStackSky(
        top: Color(0xFF9CC4DE),
        horizon: Color(0xFFDCEAF1),
        bottom: Color(0xFFB9D2E2),
      ),
      ground: const SpriteStackGround(extent: 240, step: 0, cellSize: 0),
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
    // The car is a group: the chassis plus two wheels that steer on their own.
    // A scene prop takes the group in `group` and its parent stack in `stack`.
    final car = SpriteStackSceneObject(
      stack: _chassis!,
      group: _carGroup,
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

  /// The Place board: a warm checker floor cut into a 5 x 3 snap grid (one
  /// ground tile per cell), a row of houses behind it as fixed scenery, and
  /// eight props to move around.
  ///
  /// Every draggable prop carries its kind in `userData`; the fixed houses on
  /// the back have `userData == null`, which is how the gesture layer tells
  /// "pick this up" from "drag the camera". The grid and the rules live in
  /// [PlaceBoard] so they can be tested without a device.
  SpriteStackScene _buildPlaceScene() {
    final board = PlaceBoard(
      pitch: _kPlacePitch,
      columns: _kPlaceColumns,
      rows: _kPlaceRows,
      center: _kPlaceCentre,
    );
    _placeBoard = board;
    final objects = <SpriteStackSceneObject>[];
    for (var i = 0; i < 4; i++) {
      objects.add(
        SpriteStackSceneObject(
          stack: _house!,
          position: SpriteStackPoint(-115.0 + i * 75.0, 150, 0),
          scale: 0.8,
          yaw: i * 0.1,
        ),
      );
    }
    for (final (col, row, kind) in _kPlaceLayout) {
      final stack = switch (kind) {
        'tree' => _tree!,
        'robot' => _robot!,
        _ => _house!,
      };
      objects.add(
        SpriteStackSceneObject(
          stack: stack,
          position: board.cellCentre(col, row),
          scale: kind == 'house' ? 0.75 : 0.9,
          userData: kind,
          motion: kind == 'tree'
              ? StackMotion(
                  sway: 1.2,
                  speed: 1.5,
                  wave: 0.6,
                  phase: col * 0.6 + row * 0.9,
                )
              : null,
        ),
      );
    }
    _placeSelected = null;
    _placeDragging = null;
    _placeTarget = null;
    _placeTargetFree = true;
    return SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: _placeYaw,
        pitch: _placePitch,
        distance: 900,
        target: _kPlaceCentre,
      ),
      zoom: _placeZoom,
      sky: const SpriteStackSky(
        top: Color(0xFF241711),
        horizon: Color(0xFF4B3222),
        bottom: Color(0xFF1B1310),
      ),
      ground: const SpriteStackGround(
        extent: 440,
        step: _kPlacePitch,
        cellSize: _kPlacePitch,
        checker: <Color>[Color(0xFF4C3626), Color(0xFF573D2B)],
        color: Color(0x14000000),
        axisColor: Color(0x33FFFFFF),
        fadeColor: Color(0xFF1B1310),
        fadeDistance: 440,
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
    _driveSteer = steer;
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
    final wheelSteer = _driveSteer * _kDriveWheelSteer;
    _wheelFL?.yaw = wheelSteer;
    _wheelFR?.yaw = wheelSteer;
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

  /// Runs the hero back and forth across the front of the diorama, switching
  /// its clip and turning it to face the way it travels.
  void _moveHero(double dt) {
    final hero = _heroObject;
    final animation = _heroAnimation;
    if (hero == null || animation == null) return;
    if (_heroClip != 'run') {
      animation.play('idle');
      // The art faces +y at yaw 0: stand facing the camera while stopped.
      hero.yaw = math.pi + _sceneYaw;
      return;
    }
    animation.play('run');
    var x = hero.position.x + _heroDirection * _kHeroSpeed * dt;
    if (x.abs() > _kHeroPath) {
      x = x.sign * _kHeroPath;
      _heroDirection = -_heroDirection;
    }
    hero
      ..position = SpriteStackPoint(x, _kHeroY, 0)
      // A quarter turn makes the +y-facing art face +-x.
      ..yaw = _heroDirection > 0 ? -math.pi / 2 : math.pi / 2;
  }

  /// The Field mode hero: always running, bouncing between the two ends of
  /// its line. The animator plays `run`, its only clip.
  void _moveFieldHero(double dt) {
    final hero = _fieldHero;
    final animation = _fieldHeroAnimation;
    if (hero == null || animation == null) return;
    animation.play('run');
    var x = hero.position.x + _fieldHeroDirection * _kFieldHeroSpeed * dt;
    if (x.abs() > _kFieldHeroPath) {
      x = x.sign * _kFieldHeroPath;
      _fieldHeroDirection = -_fieldHeroDirection;
    }
    hero
      ..position = SpriteStackPoint(x, _kFieldHeroY, 0)
      ..yaw = _fieldHeroDirection > 0 ? -math.pi / 2 : math.pi / 2;
  }

  /// Advances the Village mode: walks the hero with the held input, picks its
  /// `idle` / `run` clip and, with the follow toggle on, chases it with the
  /// chase camera.
  ///
  /// In the overview camera the arrows move the hero in the camera's frame (up
  /// is away from the eye, right is screen right), so it walks where the key
  /// points on screen. With the follow camera the view turns behind the hero,
  /// so left / right steer and up / down walk — the way the car in Drive is
  /// driven.
  void _stepVillage(double dt) {
    final scene = _village;
    final hero = _villageHero;
    if (scene == null || hero == null) return;
    if (_villageFollow) {
      final forward = (_walkUp ? 1.0 : 0.0) - (_walkDown ? 1.0 : 0.0);
      final turn = (_walkRight ? 1.0 : 0.0) - (_walkLeft ? 1.0 : 0.0);
      _walker.step(dt, forward: forward, turn: turn);
    } else {
      final x = (_walkRight ? 1.0 : 0.0) - (_walkLeft ? 1.0 : 0.0);
      final y = (_walkUp ? 1.0 : 0.0) - (_walkDown ? 1.0 : 0.0);
      if (x == 0 && y == 0) {
        _walker.step(dt);
      } else {
        // Screen right and screen up (away from the eye) on the ground plane.
        final right = Offset(math.cos(_villageYaw), math.sin(_villageYaw));
        final up = Offset(-math.sin(_villageYaw), math.cos(_villageYaw));
        _walker.step(dt, direction: right * x + up * y);
      }
    }
    _villageHeroAnimation?.play(_walker.walking ? 'run' : 'idle');
    _syncVillageHero();
    if (_villageFollow) {
      final facing = SpriteStackFollowCamera.forwardOf(_walker.yaw);
      _villageFollowCamera.update(
        scene.camera,
        subject: SpriteStackPoint(_walker.position.dx, _walker.position.dy, 0),
        yaw: _walker.yaw,
        velocity: _walker.walking
            ? SpriteStackPoint(
                facing.x * VillageWalker.speed,
                facing.y * VillageWalker.speed,
                0,
              )
            : null,
        dt: dt,
      );
    }
    // Steps the sway and the hero's clip and copies its frame into the prop.
    scene.update(dt);
  }

  /// Moves the hero prop to the walker's pose.
  void _syncVillageHero() {
    final hero = _villageHero;
    if (hero == null) return;
    hero
      ..position = SpriteStackPoint(
        _walker.position.dx,
        _walker.position.dy,
        0,
      )
      ..yaw = _walker.yaw;
  }

  /// Points the Village camera the way the follow toggle asks: the chase camera
  /// right behind the hero, or the overview framing of the whole town.
  ///
  /// Snapping the camera on the toggle (instead of letting the rates swing it
  /// across the map) keeps the switch instant in both directions.
  void _applyVillageCamera() {
    final scene = _village;
    if (scene == null) return;
    final camera = scene.camera;
    if (_villageFollow) {
      final facing = SpriteStackFollowCamera.forwardOf(_walker.yaw);
      camera
        ..yaw = _walker.yaw
        ..pitch = kVillageFollowPitch
        ..distance = kVillageFollowDistance
        ..target = SpriteStackPoint(
          _walker.position.dx + facing.x * _villageFollowCamera.lookAhead,
          _walker.position.dy + facing.y * _villageFollowCamera.lookAhead,
          _villageFollowCamera.height,
        );
      scene.zoom = kVillageFollowZoom;
    } else {
      camera
        ..yaw = _villageYaw
        ..pitch = _villagePitch
        ..distance = kVillageOverviewDistance
        ..target = kVillageTarget;
      scene.zoom = _villageZoom;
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

  /// Drops every held input: the Drive throttle / steering and the Village
  /// walking keys.
  void _clearInput() {
    _driveUp = false;
    _driveDown = false;
    _driveLeft = false;
    _driveRight = false;
    _walkUp = false;
    _walkDown = false;
    _walkLeft = false;
    _walkRight = false;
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
      _walkUp = down;
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.keyS) {
      _driveDown = down;
      _walkDown = down;
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.keyA) {
      _driveLeft = down;
      _walkLeft = down;
    } else if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.keyD) {
      _driveRight = down;
      _walkRight = down;
    } else {
      return false;
    }
    // Consume the key — the key-up included — only while a mode reads it
    // (Drive and Village), so the framework does not steal the arrows for
    // focus traversal; the other modes leave them to the UI.
    return _mode == _DemoMode.drive || _mode == _DemoMode.village;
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
          _moveHero(dt);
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
        case _DemoMode.place:
          // No auto-orbit here: a slow spin would fight the finger that is
          // placing a prop. The trees keep swaying through `update`.
          _place?.update(dt);
        case _DemoMode.field:
          // A slow orbit shows the perspective floor shifting under the props;
          // the tufts and the hero advance through `update`.
          _fieldYaw += delta * 0.16;
          _moveFieldHero(dt);
          _field?.update(dt);
        case _DemoMode.village:
          _stepVillage(dt);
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
      case _DemoMode.place:
        final scene = _place!;
        scene.camera
          ..yaw = _placeYaw
          ..pitch = _placePitch;
        scene.zoom = _placeZoom;
        scene.drawOutlines = _outlines;
        scene.drawShadows = _shadows;
        image = _renderScene(renderer, scene);
      case _DemoMode.field:
        final scene = _field!;
        scene.camera
          ..yaw = _fieldYaw
          ..pitch = _fieldPitch;
        scene.zoom = _fieldZoom;
        scene.drawOutlines = _outlines;
        scene.drawShadows = _shadows;
        image = _renderScene(renderer, scene);
      case _DemoMode.village:
        final scene = _village!;
        scene.drawOutlines = _outlines;
        scene.drawShadows = _shadows;
        image = _renderScene(renderer, scene, ground: _villageGround);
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

  /// The roadmap's benchmark harness: runs every Stress preset for a fixed
  /// number of frames with a still camera and prints one line per preset, so
  /// two builds can be compared without reading a live fps counter.
  ///
  /// The number is wall-clock time per `renderScene` call on the UI thread.
  /// The submit is synchronous, so it is the Dart cost of a frame plus any
  /// back-pressure from the GPU — no ticker, no `setState`, no widget rebuild,
  /// no compositing. That is the renderer, not the example's UI.
  Future<void> _runBench() async {
    final renderer = _renderer;
    if (renderer == null || _benching) return;
    setState(() => _benching = true);
    const frames = 120;
    const warmup = 10;
    final handles = <ui.Image>[];
    final lines = <String>[
      'bench · ${_kTargetSide}x$_kTargetSide · outline $_outlines · '
          'shadow $_shadows · slice LOD $_sliceLod · culling $_culling',
    ];
    for (final count in _kStressCounts) {
      final scene = _buildStressScene(count);
      scene.camera
        ..yaw = _stressYaw
        ..pitch = _stressPitch;
      scene.zoom = _stressZoom;
      scene.drawOutlines = _outlines;
      scene.drawShadows = _shadows;
      scene.sliceLod = _sliceLod;
      scene.minimumProjectedPixels = _culling ? 0.5 : 0;
      for (var i = 0; i < warmup; i++) {
        handles.add(
          renderer.renderScene(
            scene: scene,
            width: _kTargetSide,
            height: _kTargetSide,
            clearColor: _kClearColor,
          ),
        );
      }
      final stopwatch = Stopwatch()..start();
      for (var i = 0; i < frames; i++) {
        handles.add(
          renderer.renderScene(
            scene: scene,
            width: _kTargetSide,
            height: _kTargetSide,
            clearColor: _kClearColor,
          ),
        );
      }
      stopwatch.stop();
      final ms = stopwatch.elapsedMicroseconds / frames / 1000;
      final stats = renderer.lastSceneStats;
      lines.add(
        'bench stress $count: ${ms.toStringAsFixed(2)} ms/frame '
        '(${ms > 0 ? (1000 / ms).round() : 0} fps) · '
        'drawn ${stats.drawn} · culled ${stats.culled} · '
        'slices ${stats.slicesDrawn}/${stats.slicesTotal} · '
        'ink ${stats.inkQuads} quads',
      );
      // Let the UI breathe between presets so a long run does not freeze the
      // screen; the timed loop itself stays synchronous.
      await Future<void>.delayed(Duration.zero);
    }
    for (final handle in handles) {
      handle.dispose();
    }
    debugPrint(lines.join('\n'));
    if (mounted) setState(() => _benching = false);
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

  void _onScaleStart(ScaleStartDetails details, Size box) {
    _pinchScale = _scale;
    _pinchZoom = switch (_mode) {
      _DemoMode.stress => _stressZoom,
      _DemoMode.place => _placeZoom,
      _DemoMode.field => _fieldZoom,
      _DemoMode.village => _villageZoom,
      _ => _sceneZoom,
    };
    // The Village walk is driven by the ticker, not by the auto-orbit the
    // pause button stops, so a drag that only orbits the camera must not
    // freeze the hero mid-step.
    if (_spinning && _mode != _DemoMode.village) {
      setState(() => _spinning = false);
    }
    if (_mode == _DemoMode.place) {
      // A second finger turns the gesture into orbit / zoom: never pick a prop
      // with it, or a pinch starting on a table would drag the table along.
      if (details.pointerCount > 1) {
        _endPlaceDrag();
      } else {
        _beginPlaceDrag(details.localFocalPoint, box);
      }
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails details, Size box) {
    if (_mode == _DemoMode.place) {
      if (_placeDragging != null) {
        _dragPlaceObject(details.localFocalPoint, box);
      } else {
        _orbitPlace(details.focalPointDelta, details.scale);
      }
      return;
    }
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
        case _DemoMode.place:
        case _DemoMode.drive:
          break;
        case _DemoMode.field:
          _fieldYaw += dx * 0.01;
          _fieldPitch = (_fieldPitch + dy * 0.004)
              .clamp(0.06, SpriteStackCamera.maxPitch)
              .toDouble();
          _fieldZoom = (_pinchZoom * details.scale).clamp(0.4, 4.0).toDouble();
        case _DemoMode.village:
          // The chase camera owns the view while following; the overview keeps
          // the whole town framed but can still be orbited and zoomed a little.
          if (_villageFollow) break;
          _villageYaw += dx * 0.01;
          _villagePitch = (_villagePitch + dy * 0.004)
              .clamp(0.3, SpriteStackCamera.maxPitch)
              .toDouble();
          _villageZoom =
              (_pinchZoom * details.scale).clamp(0.3, 1.0).toDouble();
      }
    });
    _renderOnce();
  }

  /// Maps a pointer position in the frame's box to the render target's pixels.
  ///
  /// The frame fills the box (`BoxFit.fill`), so it is a plain scale; the
  /// scene's projection (`objectAt`, `groundPointAt`, `projectPoint`) works in
  /// target pixels, never in the widget's.
  Offset _toScenePixels(Offset local, Size box) =>
      box.isEmpty ? local : local * (_kTargetSide / box.width);

  /// Picks the prop under [local] and starts a drag when there is one.
  ///
  /// A miss clears the selection, so the next move orbits the camera; a hit on
  /// the fixed houses (`userData == null`) does the same. The grab offset
  /// keeps the prop under the point of the art that was touched.
  void _beginPlaceDrag(Offset local, Size box) {
    final scene = _place;
    final board = _placeBoard;
    if (scene == null || board == null) return;
    final screen = _toScenePixels(local, box);
    final hit = scene.objectAt(screen, _kTargetSize, padding: 2);
    final selected = hit != null && hit.userData is String ? hit : null;
    final ground =
        selected == null ? null : scene.groundPointAt(screen, _kTargetSize);
    setState(() {
      _placeSelected = selected;
      _placeDragging = null;
      _placeTarget = null;
      if (selected != null && ground != null) {
        _placeDragging = selected;
        _placeGrab = Offset(
          selected.position.x - ground.x,
          selected.position.y - ground.y,
        );
        _placeTarget = board.snap(selected.position);
        _placeTargetFree = true;
      }
    });
  }

  /// Snaps the dragged prop to the cell under the finger and commits it when
  /// that cell is free — the same query the drop overlay reads.
  void _dragPlaceObject(Offset local, Size box) {
    final scene = _place;
    final board = _placeBoard;
    final object = _placeDragging;
    if (scene == null || board == null || object == null) return;
    final ground =
        scene.groundPointAt(_toScenePixels(local, box), _kTargetSize);
    if (ground == null) return;
    final target = board.snap(
      SpriteStackPoint(ground.x + _placeGrab.dx, ground.y + _placeGrab.dy, 0),
    );
    final free = board.isFree(target, <SpriteStackPoint>[
      for (final other in scene.objects)
        if (!identical(other, object)) other.position,
    ]);
    setState(() {
      _placeTarget = target;
      _placeTargetFree = free;
      // An occupied cell rejects the drop: the prop stays where it was, so
      // the red cell reads as "not here" instead of the art jumping around.
      if (free) object.position = target;
    });
    _renderOnce();
  }

  void _orbitPlace(Offset delta, double scale) {
    setState(() {
      _placeYaw += delta.dx * 0.01;
      _placePitch = (_placePitch + delta.dy * 0.004)
          .clamp(0.25, SpriteStackCamera.maxPitch)
          .toDouble();
      _placeZoom = (_pinchZoom * scale).clamp(0.5, 2.0).toDouble();
    });
    _renderOnce();
  }

  /// Ends a drag, keeping the selection: the prop stays picked so the ring
  /// marks what a second drag would move.
  void _endPlaceDrag() {
    if (_placeDragging == null && _placeTarget == null) return;
    setState(() {
      _placeDragging = null;
      _placeTarget = null;
    });
  }

  void _setMode(_DemoMode mode) {
    if (mode == _mode) return;
    _clearInput();
    if (_mode == _DemoMode.place) _endPlaceDrag();
    setState(() => _mode = mode);
    if (mode == _DemoMode.drive) {
      _syncCar(0);
      _snapCamera();
    }
    if (mode == _DemoMode.village) {
      _applyVillageCamera();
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
          _heroClip = 'run';
          _heroDirection = 1;
          _heroObject
            ?..position = const SpriteStackPoint(-_kHeroPath, _kHeroY, 0)
            ..yaw = -math.pi / 2;
        case _DemoMode.stress:
          _stressYaw = 0.6;
          _stressPitch = 0.62;
          _stressZoom = 1.0;
        case _DemoMode.drive:
          _driveCar.reset();
          _clearInput();
          _syncCar(0);
          _snapCamera();
        case _DemoMode.place:
          _placeYaw = _kPlaceYaw;
          _placePitch = _kPlacePitchAngle;
          _placeZoom = _kPlaceZoom;
          _place = _buildPlaceScene();
        case _DemoMode.field:
          _fieldYaw = _kFieldYaw;
          _fieldPitch = _kFieldPitch;
          _fieldZoom = _kFieldZoom;
          _fieldHeroDirection = 1;
          _fieldHero?.position =
              const SpriteStackPoint(-_kFieldHeroPath, _kFieldHeroY, 0);
        case _DemoMode.village:
          _walker.reset();
          _villageFollow = false;
          _villageYaw = kVillageOverviewYaw;
          _villagePitch = kVillageOverviewPitch;
          _villageZoom = kVillageOverviewZoom;
          _syncVillageHero();
          _villageHeroAnimation?.play('idle', restart: true);
          _applyVillageCamera();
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
              if (_spinning) _clearInput();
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
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final box = constraints.biggest;
                              return MouseRegion(
                                cursor: _mode == _DemoMode.place
                                    ? SystemMouseCursors.click
                                    : SystemMouseCursors.grab,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onScaleStart: _mode == _DemoMode.drive ||
                                          (_mode == _DemoMode.village &&
                                              _villageFollow)
                                      ? null
                                      : (details) =>
                                          _onScaleStart(details, box),
                                  onScaleUpdate: _mode == _DemoMode.drive ||
                                          (_mode == _DemoMode.village &&
                                              _villageFollow)
                                      ? null
                                      : (details) =>
                                          _onScaleUpdate(details, box),
                                  onScaleEnd: _mode == _DemoMode.place
                                      ? (_) => _endPlaceDrag()
                                      : null,
                                  // The package paints the frame (nearest
                                  // filtering, no AA) and frees the image it
                                  // replaces once that frame is done.
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: <Widget>[
                                      SpriteStackGpuFrame(image: _frame),
                                      if (_mode == _DemoMode.place &&
                                          _place != null &&
                                          _placeBoard != null)
                                        IgnorePointer(
                                          child: CustomPaint(
                                            painter: _PlaceOverlayPainter(
                                              scene: _place!,
                                              board: _placeBoard!,
                                              selected: _placeSelected,
                                              dragging: _placeDragging,
                                              target: _placeTarget,
                                              targetFree: _placeTargetFree,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                switch (_mode) {
                  _DemoMode.sprites => 'drag: turn · pinch: scale',
                  _DemoMode.drive => 'arrows / WASD, or hold the buttons',
                  _DemoMode.place =>
                    'tap: select · drag: move · drag empty: orbit · pinch: zoom',
                  _DemoMode.village => _villageFollow
                      ? 'up / down: walk · left / right: turn'
                      : 'arrows / WASD, or hold the buttons · drag: orbit · pinch: zoom',
                  _ => 'drag: orbit · pinch: zoom',
                },
                style: Theme.of(context).textTheme.labelSmall,
                textAlign: TextAlign.center,
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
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
                  ButtonSegment<_DemoMode>(
                    value: _DemoMode.place,
                    label: Text('Place'),
                  ),
                  ButtonSegment<_DemoMode>(
                    value: _DemoMode.field,
                    label: Text('Field'),
                  ),
                  ButtonSegment<_DemoMode>(
                    value: _DemoMode.village,
                    label: Text('Village'),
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
                FilterChip(
                  label: Text('hero: $_heroClip'),
                  selected: _heroClip == 'run',
                  onSelected: (value) => _update(() {
                    _heroClip = _heroClip == 'idle' ? 'run' : 'idle';
                    _heroAnimation?.play(_heroClip);
                    // Both clips share one strip, so only the frame changes —
                    // show the new clip's first frame before the next tick.
                    final hero = _heroObject;
                    final animation = _heroAnimation;
                    if (hero != null && animation != null) {
                      hero.frame = animation.frame;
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
                ActionChip(
                  avatar: const Icon(Icons.speed, size: 18),
                  label: Text(_benching ? 'benching…' : 'bench'),
                  onPressed: _benching ? null : _runBench,
                ),
              ],
            ),
          ),
        ];
      case _DemoMode.place:
        return <Widget>[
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
              ],
            ),
          ),
        ];
      case _DemoMode.field:
        return <Widget>[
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
              ],
            ),
          ),
        ];
      case _DemoMode.village:
        return <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: <Widget>[
                FilterChip(
                  label: Text(
                    _villageFollow
                        ? 'camera: follow hero'
                        : 'camera: whole town',
                  ),
                  selected: _villageFollow,
                  onSelected: (value) => _update(() {
                    _villageFollow = value;
                    _clearInput();
                    _applyVillageCamera();
                  }),
                ),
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
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    _HoldButton(
                      icon: Icons.chevron_left,
                      label: _villageFollow ? 'turn left' : 'walk left',
                      onChanged: (value) => _walkLeft = value,
                    ),
                    const SizedBox(width: 8),
                    _HoldButton(
                      icon: Icons.chevron_right,
                      label: _villageFollow ? 'turn right' : 'walk right',
                      onChanged: (value) => _walkRight = value,
                    ),
                  ],
                ),
                Row(
                  children: <Widget>[
                    _HoldButton(
                      icon: Icons.keyboard_arrow_down,
                      label: _villageFollow ? 'walk back' : 'walk down',
                      onChanged: (value) => _walkDown = value,
                    ),
                    const SizedBox(width: 8),
                    _HoldButton(
                      icon: Icons.keyboard_arrow_up,
                      label: _villageFollow ? 'walk forward' : 'walk up',
                      onChanged: (value) => _walkUp = value,
                    ),
                  ],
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
      case _DemoMode.place:
        final kind = _placeSelected?.userData;
        final name = kind is String ? kind : 'none';
        final blocked = _placeDragging != null && !_placeTargetFree;
        return 'selected: $name${blocked ? ' · blocked' : ''} · '
            '${_cpuMs.toStringAsFixed(1)} ms · $fps fps\n${stats ?? ''}';
      case _DemoMode.field:
        return 'grass floor · ${stats ?? ''} · '
            '${_cpuMs.toStringAsFixed(1)} ms · $fps fps';
      case _DemoMode.village:
        return '${_villageFollow ? 'follow' : 'overview'} camera · '
            '${stats ?? ''} · ${_cpuMs.toStringAsFixed(1)} ms · $fps fps';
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

/// Draws the Place demo's selection ring and drop cell over the GPU frame.
///
/// Both shapes come from the scene's own projection (`projectObject` and
/// `projectPoint`) in render-target pixels, then scaled to the widget's box —
/// the same maths `scene.objectAt` and `scene.groundPointAt` use, so the
/// highlight lands exactly where the picker says it will.
class _PlaceOverlayPainter extends CustomPainter {
  _PlaceOverlayPainter({
    required this.scene,
    required this.board,
    required this.selected,
    required this.dragging,
    required this.target,
    required this.targetFree,
  });

  final SpriteStackScene scene;
  final PlaceBoard board;
  final SpriteStackSceneObject? selected;
  final SpriteStackSceneObject? dragging;
  final SpriteStackPoint? target;
  final bool targetFree;

  static const Color _selectionFill = Color(0x224FC3F7);
  static const Color _selectionStroke = Color(0xFF4FC3F7);
  static const Color _freeFill = Color(0x407BE495);
  static const Color _freeStroke = Color(0xFF7BE495);
  static const Color _blockedFill = Color(0x40FF6B6B);
  static const Color _blockedStroke = Color(0xFFFF6B6B);

  @override
  void paint(Canvas canvas, Size size) {
    // The box is square (AspectRatio(1)) and the frame fills it, so one scale
    // maps render-target pixels to the widget.
    final pixelsPerTarget = size.width / _kTargetSide;

    final selection = selected;
    if (selection != null) {
      final projection = scene.projectObject(selection, _kTargetSize);
      if (projection != null) {
        final bounds = projection.bounds;
        final rect = Rect.fromLTRB(
          bounds.left * pixelsPerTarget,
          bounds.top * pixelsPerTarget,
          bounds.right * pixelsPerTarget,
          bounds.bottom * pixelsPerTarget,
        );
        canvas.drawRect(rect, Paint()..color = _selectionFill);
        canvas.drawRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = _selectionStroke,
        );
      }
    }

    final drop = target;
    if (dragging == null || drop == null) return;
    final index = board.indexAt(drop);
    if (index == null) return;
    final (col, row) = board.cellOf(index);
    final cell = board.cellRect(col, row, inset: 3);
    final path = Path();
    var started = false;
    for (final corner in <Offset>[
      Offset(cell.left, cell.top),
      Offset(cell.right, cell.top),
      Offset(cell.right, cell.bottom),
      Offset(cell.left, cell.bottom),
    ]) {
      final projected = scene.projectPoint(
        SpriteStackPoint(corner.dx, corner.dy, 0),
        _kTargetSize,
      );
      if (projected == null) continue;
      final point = projected * pixelsPerTarget;
      if (started) {
        path.lineTo(point.dx, point.dy);
      } else {
        path.moveTo(point.dx, point.dy);
        started = true;
      }
    }
    if (!started) return;
    path.close();
    canvas.drawPath(
      path,
      Paint()..color = targetFree ? _freeFill : _blockedFill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = targetFree ? _freeStroke : _blockedStroke,
    );
  }

  // The scene moves under the painter every frame (trees sway, the camera
  // orbits, a drag changes the target), so repainting is the common case.
  @override
  bool shouldRepaint(covariant _PlaceOverlayPainter oldDelegate) => true;
}
