import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:material_ui/material_ui.dart';

import 'village.dart';

/// Assets the page loads. The slices of the stacks are the ones the other
/// example modes use; the boulder strip comes from
/// `example/sprites/rock/make_volume.py` in the core example.
const String _kHouseAsset = 'assets/house_stack.png';
const int _kHouseSlices = 29;
const String _kTreeAsset = 'assets/tree_stack.png';
const int _kTreeSlices = 43;
const String _kRockAsset = 'assets/rock_stack.png';
const int _kRockSlices = 15;
const String _kTuftAsset = 'assets/tuft_stack.png';
const int _kTuftSlices = 8;
const String _kHeroAsset = 'assets/hero_frames.png';
const int _kHeroSlices = 30;
const String _kLeafAsset = 'assets/leaf_stack.png';
const int _kLeafSlices = 3;
const int _kHeroFrames = 12;

/// Sky blue that also clears the target, so a frame with no sky yet matches
/// the gradient instead of flashing black.
const Color _kClearColor = Color(0xFF9CC4DE);

/// Where the plaza fire burns, on the inner yard of the square (the props are
/// all clear of it) — the origin of every ember and puff of smoke.
const SpriteStackPoint _kFire = SpriteStackPoint(-58, 26, 0);

/// The Village page: the town diorama fills the whole window, with the camera
/// toggle, the walk buttons and a back button floating over it.
///
/// It loads its own stacks, atlas and renderer (and disposes them on pop) so
/// the home demo does not pay for the town until this page is opened. The
/// window's shape decides the render target ([villageTargetSize]) and the
/// overview zoom ([fitVillageOverview]), so the diorama fills a square, a
/// portrait phone or a landscape window without stretching a pixel.
class VillagePage extends StatefulWidget {
  const VillagePage({super.key});

  @override
  State<VillagePage> createState() => _VillagePageState();
}

class _VillagePageState extends State<VillagePage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  SpriteStack? _house;
  SpriteStack? _tree;
  SpriteStack? _rock;
  SpriteStack? _tuft;
  SpriteStack? _hero;
  SpriteStack? _leaf;
  SpriteStackStateMachine? _heroAnimation;
  SpriteStackAtlas? _atlas;
  SpriteStackGpuRenderer? _renderer;
  SpriteStackScene? _scene;
  SpriteStackSceneObject? _heroObject;

  /// The town's one particle pool: embers and smoke off the plaza fire, dust
  /// under the hero's boots, leaves drifting down from the trees. One pool,
  /// so the scene depth-sorts them against the props like any other prop.
  SpriteStackParticleSystem? _particles;

  /// How much of a particle each emitter owes this frame (the `rate * dt`
  /// accumulator `emit` is driven by).
  double _emberCarry = 0;
  double _smokeCarry = 0;
  double _dustCarry = 0;
  double _leafCarry = 0;

  /// Where a leaf can fall from: the trees of [villageProps].
  final List<VillageProp> _trees = villageProps
      .where((prop) => prop.kind == VillagePropKind.tree)
      .toList(growable: false);

  /// Seeds the leaf scatter so the town looks the same every time the page is
  /// opened.
  final math.Random _leafRandom = math.Random(11);

  final VillageWalker _walker = VillageWalker(solids: villageSolids);
  final SpriteStackFollowCamera _followCamera = SpriteStackFollowCamera(
    positionRate: 5,
    yawRate: 4,
    lookAhead: 30,
    height: 20,
  );

  /// The fitted overview camera: [fitVillageOverview] (the core's
  /// `SpriteStackScene.fitCamera`) sets its yaw, pitch, distance and target;
  /// [_overviewZoom] adds the pinch on top. The scene's own camera is
  /// overwritten by the chase camera, so the overview is kept here.
  final SpriteStackCamera _overview = SpriteStackCamera.orbit(
    yaw: kVillageOverviewYaw,
    pitch: kVillageOverviewPitch,
  );

  /// Zoom the fit solved for the current target size and yaw.
  double _fitZoom = 1;

  /// User zoom on top of the fit: `1` frames the whole town, a pinch scales it
  /// inside [kVillageMinZoomFactor]..[kVillageMaxZoomFactor].
  double _zoomFactor = 1;

  /// Zoom the overview is drawn with: the fit times the pinch.
  double get _overviewZoom => _fitZoom * _zoomFactor;

  /// Yaw the overview camera is currently fitted to: [kVillageOverviewYaw]
  /// until the user drags the town sideways, which turns it around the town's
  /// centre with [villageDraggedYaw] and refits the framing.
  double _overviewYaw = kVillageOverviewYaw;

  final List<GpuGroundPatch> _ground = <GpuGroundPatch>[
    for (final patch in villagePatches)
      GpuGroundPatch(rect: patch.rect, color: patch.color),
  ];

  bool _follow = false;

  /// How the renderer snaps sampling to the art grid; cycle with the chip.
  GpuPixelArt _pixelArt = GpuPixelArt.soft;

  void _cyclePixelArt() {
    final next = switch (_pixelArt) {
      GpuPixelArt.soft => GpuPixelArt.grid,
      GpuPixelArt.grid => GpuPixelArt.off,
      GpuPixelArt.off => GpuPixelArt.soft,
    };
    setState(() => _pixelArt = next);
    _renderer?.pixelArt = next;
  }

  Size _targetSize = const Size(256, 256);

  /// Logical size of the frame the gestures arrive in (the render target keeps
  /// the same aspect, so a focal point maps across with [_targetPoint]).
  Size _box = Size.zero;

  /// Pointer count seen by the scale gesture, to notice a finger landing or
  /// lifting: the focal point jumps when it does, so that frame is absorbed.
  int _pointers = 1;
  bool _pinching = false;
  double _pinchBaseFactor = 1;
  double _pinchBaseScale = 1;
  Offset _pinchFocal = Offset.zero;
  SpriteStackPoint? _pinchAnchor;

  bool _up = false;
  bool _down = false;
  bool _left = false;
  bool _right = false;

  ui.Image? _frame;
  String? _error;
  Ticker? _ticker;
  Duration _lastTick = Duration.zero;
  double _fps = 0;

  /// Where the demo's day clock is, `0..1`: drives `scene.shadowOffset`
  /// ([villageShadowOffset]) and the tint the page lays over the frame
  /// ([villageLightTint]).
  double _day = 0.36;

  /// Smoothed Dart time of the `renderScene` call, in milliseconds.
  double _cpuMs = 0;

  @override
  void initState() {
    super.initState();
    // Read straight from the hardware keyboard: the FocusManager's default
    // shortcut for the arrow keys moves focus to the nearest control, so the
    // key-up would go elsewhere and the hero would keep walking.
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _clearInput();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.dispose();
    _renderer?.dispose();
    _atlas?.dispose();
    _house?.dispose();
    _tree?.dispose();
    _rock?.dispose();
    _tuft?.dispose();
    _hero?.dispose();
    _leaf?.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      final house = await SpriteStack.load(
        _kHouseAsset,
        sliceCount: _kHouseSlices,
      );
      final tree = await SpriteStack.load(
        _kTreeAsset,
        sliceCount: _kTreeSlices,
      );
      final rock = await SpriteStack.load(
        _kRockAsset,
        sliceCount: _kRockSlices,
      );
      final tuft = await SpriteStack.load(
        _kTuftAsset,
        sliceCount: _kTuftSlices,
      );
      final hero = await SpriteStack.load(
        _kHeroAsset,
        sliceCount: _kHeroSlices,
        frameCount: _kHeroFrames,
      );
      final leaf = await SpriteStack.load(
        _kLeafAsset,
        sliceCount: _kLeafSlices,
      );
      // One sheet, two clips as ranges of frames: idle on 0..3, run on 4..11,
      // switched by the `moving` parameter instead of calling `play`.
      final animation = villageHeroMachine(hero);
      final stacks = <SpriteStack>[house, tree, rock, tuft, hero, leaf];
      final atlas = await SpriteStackAtlas.pack(stacks);
      final footprints = SpriteStackFootprintAtlas.pack(stacks);
      final renderer = SpriteStackGpuRenderer(
        atlas: atlas,
        footprints: footprints,
        pixelArt: _pixelArt,
      );
      await renderer.initialize();
      if (!mounted) {
        renderer.dispose();
        atlas.dispose();
        for (final stack in stacks) {
          stack.dispose();
        }
        return;
      }
      setState(() {
        _house = house;
        _tree = tree;
        _rock = rock;
        _tuft = tuft;
        _hero = hero;
        _leaf = leaf;
        _heroAnimation = animation;
        _atlas = atlas;
        _renderer = renderer;
        _particles = _buildParticles();
        _scene = _buildScene();
        _fitOverview();
        _applyCamera();
      });
      _ticker = createTicker(_onTick)..start();
    } catch (error, stackTrace) {
      if (!mounted) return;
      setState(() => _error = '$error\n\n$stackTrace');
    }
  }

  /// The particle pool of the town: one system, with gravity down, so embers
  /// and smoke rise on their launch velocity and fade, dust kicks and settles
  /// and leaves flutter down off the trees.
  ///
  /// `emit` is called from [_emitParticles] `rate * dt` times a frame; the
  /// scene advances the whole pool in `update(dt)`.
  SpriteStackParticleSystem _buildParticles() => SpriteStackParticleSystem(
        capacity: 384,
        gravity: const SpriteStackPoint(0, 0, -12),
        drag: 0.9,
      );

  /// The town scene: every prop of [villageProps] on the flat floor of
  /// [villagePatches] (drawn as `GpuGroundPatch`es, so the scene's own grid is
  /// off and only its `extent` matters), plus the playable hero.
  SpriteStackScene _buildScene() {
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
      position: SpriteStackPoint(_walker.position.dx, _walker.position.dy, 0),
      scale: kVillageHeroScale,
      yaw: _walker.yaw,
      animation: _heroAnimation,
    );
    _heroObject = hero;
    objects.add(hero);
    return SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: kVillageOverviewYaw,
        pitch: kVillageOverviewPitch,
      ),
      zoom: 1,
      sky: const SpriteStackSky(
        top: Color(0xFF9CC4DE),
        horizon: Color(0xFFDCEAF1),
        bottom: Color(0xFFB9D2E2),
      ),
      ground: const SpriteStackGround(
        extent: kVillageHalf + 40,
        step: 0,
        cellSize: 0,
      ),
      objects: objects,
      particles: _particles,
    );
  }

  /// Frames the whole town for the current target size and [_overviewYaw] with
  /// [fitVillageOverview] (the core's `SpriteStackScene.fitCamera`) and keeps
  /// the result in [_overview]: the fit resolves the far, parallel-reading
  /// distance, the target pan and the zoom, and the chase camera is free to
  /// overwrite the scene's own camera later.
  void _fitOverview() {
    final scene = _scene;
    if (scene == null) return;
    _fitZoom = fitVillageOverview(scene, _targetSize, yaw: _overviewYaw);
    _overview
      ..yaw = scene.camera.yaw
      ..pitch = scene.camera.pitch
      ..distance = scene.camera.distance
      ..target = scene.camera.target;
  }

  /// The point [local] in the frame's logical pixels, in render-target pixels.
  Offset _targetPoint(Offset local) {
    if (_box.isEmpty) return local;
    return Offset(
      local.dx * _targetSize.width / _box.width,
      local.dy * _targetSize.height / _box.height,
    );
  }

  void _onScaleStart(ScaleStartDetails details) {
    _pointers = details.pointerCount;
    _pinching = false;
  }

  /// One gesture recognizer for both overview controls: one finger sideways
  /// turns the town ([villageDraggedYaw]), two fingers pinch to zoom
  /// ([villagePinchFactor]) into the spot between them ([villageTargetOnto]).
  ///
  /// Only the overview is controllable this way: with the chase camera on the
  /// yaw belongs to the hero's facing (the follow camera steers it) and the
  /// frame is the hero's. Nothing here reads the vertical axis, so a swipe up
  /// or down leaves the camera alone.
  void _onScaleUpdate(ScaleUpdateDetails details) {
    final scene = _scene;
    if (scene == null || _follow) return;
    if (details.pointerCount != _pointers) {
      // A finger landed or lifted: the focal point jumped, so absorb it.
      _pointers = details.pointerCount;
      _pinching = false;
      return;
    }
    if (details.pointerCount >= 2) {
      final focal = _targetPoint(details.localFocalPoint);
      if (!_pinching) {
        _pinching = true;
        _pinchBaseFactor = _zoomFactor;
        _pinchBaseScale = details.scale;
        _pinchFocal = focal;
        _pinchAnchor = scene.groundPointAt(focal, _targetSize);
        return;
      }
      setState(() {
        _zoomFactor = villagePinchFactor(
          _pinchBaseFactor,
          details.scale / _pinchBaseScale,
        );
      });
      _applyCamera();
      final anchor = _pinchAnchor;
      if (anchor != null) {
        // Zoom into the spot between the fingers, not the middle of the town:
        // nudge the target until that world point stays under them.
        for (var pass = 0; pass < 2; pass++) {
          _overview.target = villageTargetOnto(
            camera: _overview,
            zoom: _overviewZoom,
            world: anchor,
            screen: _pinchFocal,
            size: _targetSize,
          );
          _applyCamera();
        }
      }
      return;
    }
    // One finger: a sideways drag turns the town, refitting the framing so the
    // diorama keeps filling the window while it rotates.
    final dx = details.focalPointDelta.dx;
    if (dx == 0) return;
    setState(() {
      _overviewYaw = villageDraggedYaw(_overviewYaw, dx);
    });
    _fitOverview();
    _applyCamera();
  }

  /// Points the scene camera the way the follow toggle asks: the chase camera
  /// right behind the hero, or the fitted overview of the whole town. Snapping
  /// on the toggle keeps the switch instant in both directions.
  void _applyCamera() {
    final scene = _scene;
    if (scene == null) return;
    final camera = scene.camera;
    if (_follow) {
      final facing = SpriteStackFollowCamera.forwardOf(_walker.yaw);
      camera
        ..yaw = _walker.yaw
        ..pitch = kVillageFollowPitch
        ..distance = kVillageFollowDistance
        ..target = SpriteStackPoint(
          _walker.position.dx + facing.x * _followCamera.lookAhead,
          _walker.position.dy + facing.y * _followCamera.lookAhead,
          _followCamera.height,
        );
      scene.zoom = kVillageFollowZoom;
    } else {
      camera
        ..yaw = _overview.yaw
        ..pitch = _overview.pitch
        ..distance = _overview.distance
        ..target = _overview.target;
      scene.zoom = _overviewZoom;
    }
  }

  void _onTick(Duration elapsed) {
    final delta = (elapsed - _lastTick).inMicroseconds / 1000000;
    _lastTick = elapsed;
    if (delta > 0) {
      final instant = 1 / delta;
      _fps = _fps == 0 ? instant : _fps * 0.9 + instant * 0.1;
    }
    _step(delta.clamp(0.0, 0.1));
    _paintFrame();
  }

  /// Walks the hero with the held input, picks its `idle` / `run` clip and,
  /// with the follow toggle on, chases it with the chase camera.
  ///
  /// In the overview the arrows move the hero in the camera's frame (up is
  /// away from the eye, right is screen right), so it walks where the key
  /// points on screen. With the follow camera the view turns behind the hero,
  /// so left / right steer and up / down walk — the way the car in Drive is
  /// driven.
  void _step(double dt) {
    final scene = _scene;
    if (scene == null) return;
    if (_follow) {
      final forward = (_up ? 1.0 : 0.0) - (_down ? 1.0 : 0.0);
      final turn = (_right ? 1.0 : 0.0) - (_left ? 1.0 : 0.0);
      _walker.step(dt, forward: forward, turn: turn);
    } else {
      final x = (_right ? 1.0 : 0.0) - (_left ? 1.0 : 0.0);
      final y = (_up ? 1.0 : 0.0) - (_down ? 1.0 : 0.0);
      if (x == 0 && y == 0) {
        _walker.step(dt);
      } else {
        // Screen right and screen up (away from the eye) on the ground plane.
        final yaw = _overview.yaw;
        final right = Offset(math.cos(yaw), math.sin(yaw));
        final up = Offset(-math.sin(yaw), math.cos(yaw));
        _walker.step(dt, direction: right * x + up * y);
      }
    }
    _heroAnimation?.setParameter('moving', _walker.walking);
    _syncHero();
    if (_follow) {
      final facing = SpriteStackFollowCamera.forwardOf(_walker.yaw);
      _followCamera.update(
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
    _emitParticles(dt);
    // The day clock: the sun walks a circle and every prop's ground shadow
    // swings with it (the core's shadowOffset is an art-pixel translation).
    _day = (_day + dt / kVillageDaySeconds) % 1.0;
    scene.shadowOffset = villageShadowOffset(_day);
    // Steps the sway, the hero's clip and the particle pool, and copies the
    // hero's frame into the prop.
    scene.update(dt);
  }

  /// Feeds the particle pool for one frame: sparks and smoke off the plaza
  /// fire, a drag of dust while the hero walks, and a leaf now and then from
  /// a tree. Each emitter is `rate * dt` into an accumulator — the pattern
  /// the core system's docs show for a continuous emitter.
  void _emitParticles(double dt) {
    final particles = _particles;
    if (particles == null) return;

    _emberCarry += 12 * dt;
    while (_emberCarry >= 1) {
      _emberCarry -= 1;
      particles.emit(
        position: _kFire,
        velocity: const SpriteStackPoint(0, 0, 44),
        scatter: 12,
        spread: 0.5,
        radius: 2.5,
        life: 0.8,
        lifeJitter: 0.5,
        size: 1.6,
        endSize: 1,
        sizeJitter: 0.3,
        speedJitter: 0.6,
        color: const Color(0xFFFFE8A0),
        endColor: const Color(0xFFD8451A),
        fadeIn: 0.05,
        fadeOut: 0.6,
      );
    }

    _smokeCarry += 5 * dt;
    while (_smokeCarry >= 1) {
      _smokeCarry -= 1;
      particles.emit(
        position: _kFire,
        velocity: const SpriteStackPoint(0, 0, 15),
        scatter: 5,
        spread: 0.6,
        radius: 2,
        life: 2.2,
        lifeJitter: 0.3,
        size: 2.5,
        endSize: 6,
        sizeJitter: 0.3,
        color: const Color(0x99C6C0B6),
        endColor: const Color(0x00B0AAA0),
        fadeIn: 0.2,
        fadeOut: 0.6,
      );
    }

    if (_walker.walking) {
      _dustCarry += 9 * dt;
      while (_dustCarry >= 1) {
        _dustCarry -= 1;
        particles.emit(
          position: SpriteStackPoint(
            _walker.position.dx,
            _walker.position.dy,
            1,
          ),
          velocity: const SpriteStackPoint(0, 0, 7),
          scatter: 15,
          spread: 0.9,
          radius: 3,
          life: 0.55,
          lifeJitter: 0.4,
          size: 2,
          endSize: 3.4,
          sizeJitter: 0.3,
          color: const Color(0x99D8C39A),
          endColor: const Color(0x00C8B48C),
          fadeIn: 0.1,
          fadeOut: 0.5,
        );
      }
    }

    final leaf = _leaf;
    if (leaf != null) {
      _leafCarry += 1.1 * dt;
      while (_leafCarry >= 1 && _trees.isNotEmpty) {
        _leafCarry -= 1;
        final tree = _trees[_leafRandom.nextInt(_trees.length)];
        particles.emit(
          position: SpriteStackPoint(
            tree.position.dx + (_leafRandom.nextDouble() - 0.5) * 16,
            tree.position.dy + (_leafRandom.nextDouble() - 0.5) * 16,
            villagePropHeight(VillagePropKind.tree) * tree.scale * 0.85,
          ),
          velocity: SpriteStackPoint(
            6 + _leafRandom.nextDouble() * 10,
            -4 + _leafRandom.nextDouble() * 8,
            -6,
          ),
          scatter: 4,
          spread: 0.6,
          life: 5,
          lifeJitter: 0.3,
          size: 1.4,
          endSize: 1.2,
          sizeJitter: 0.2,
          spin: 2.4,
          spinJitter: 0.6,
          stack: leaf,
          fadeOut: 0.15,
        );
      }
    }
  }

  void _syncHero() {
    final hero = _heroObject;
    if (hero == null) return;
    hero
      ..position = SpriteStackPoint(_walker.position.dx, _walker.position.dy, 0)
      ..yaw = _walker.yaw;
  }

  /// Paints one frame — called by the ticker ([_onTick]) and nothing else.
  ///
  /// One `renderScene` per vsync is a hard rule: the renderer keeps a ring of
  /// two targets, so a second render in the same frame clears and redraws the
  /// target still on screen and the props flicker (they blinked while dragging
  /// the overview, which used to render from the gesture callback too; the
  /// chase camera never did and was fine). State changes from gestures, the
  /// camera chip and Reset are painted by the next tick.
  void _paintFrame() {
    final renderer = _renderer;
    final scene = _scene;
    if (renderer == null || scene == null || !mounted) return;
    scene.drawOutlines = true;
    scene.drawShadows = true;
    final stopwatch = Stopwatch()..start();
    final image = renderer.renderScene(
      scene: scene,
      width: _targetSize.width.toInt(),
      height: _targetSize.height.toInt(),
      clearColor: _kClearColor,
      ground: _ground,
    );
    stopwatch.stop();
    final ms = stopwatch.elapsedMicroseconds / 1000;
    _cpuMs = _cpuMs == 0 ? ms : _cpuMs * 0.8 + ms * 0.2;
    setState(() => _frame = image);
  }

  /// The global keyboard handler: arrows / WASD walk the hero. Every key it
  /// recognises — the key-up included — is consumed, so the framework does not
  /// steal the arrows for focus traversal.
  bool _onKey(KeyEvent event) {
    final down = event is KeyDownEvent || event is KeyRepeatEvent;
    final up = event is KeyUpEvent;
    if (!down && !up) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.keyW) {
      _up = down;
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.keyS) {
      _down = down;
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.keyA) {
      _left = down;
    } else if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.keyD) {
      _right = down;
    } else {
      return false;
    }
    return true;
  }

  void _clearInput() {
    _up = false;
    _down = false;
    _left = false;
    _right = false;
  }

  void _reset() {
    _walker.reset();
    _particles?.clear();
    _emberCarry = 0;
    _smokeCarry = 0;
    _dustCarry = 0;
    _leafCarry = 0;
    // The walker stops, so the next update's transition puts the hero back
    // in `idle`.
    _heroAnimation?.setParameter('moving', false);
    final hero = _heroObject;
    if (hero != null) {
      hero
        ..position =
            SpriteStackPoint(_walker.position.dx, _walker.position.dy, 0)
        ..yaw = _walker.yaw
        ..frame = 0;
    }
    setState(() {
      _follow = false;
      _overviewYaw = kVillageOverviewYaw;
      _zoomFactor = 1;
      _clearInput();
    });
    _fitOverview();
    _applyCamera();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return Scaffold(
      backgroundColor: _kClearColor,
      body: error != null ? _buildError(error) : _buildSceneView(),
    );
  }

  Widget _buildError(String error) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                _OverlayButton(
                  icon: Icons.arrow_back,
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 8),
                const Text(
                  'The GPU renderer failed to start:',
                  style: TextStyle(color: Color(0xFFFFFFFF)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: SingleChildScrollView(
                child: SelectableText(
                  error,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSceneView() {
    return LayoutBuilder(
      builder: (context, constraints) {
        _box = constraints.biggest;
        final next = villageTargetSize(constraints.biggest);
        if (next != _targetSize) {
          // The window changed shape (first layout, rotation, resize): solve
          // the framing for the new target and paint once the build is done.
          _targetSize = next;
          _fitOverview();
          _applyCamera();
        }
        final hint = _follow
            ? 'up / down: walk · left / right: turn'
            : 'arrows / WASD or the buttons walk · drag sideways turns · '
                'pinch to zoom';
        return GestureDetector(
          // One scale recognizer for both overview controls: one finger reads
          // only its sideways delta (so a vertical swipe leaves the camera
          // alone), two fingers pinch to zoom. Both are ignored in follow mode.
          behavior: HitTestBehavior.opaque,
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (_frame == null)
                const Center(child: CircularProgressIndicator())
              else
                Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    SpriteStackGpuFrame(image: _frame!),
                    // The day clock's light: a tint laid over the finished
                    // frame (the GPU renderer knows nothing about a sun — the
                    // sky is the app's, the shadow direction is the scene's).
                    IgnorePointer(
                      child: ColoredBox(color: villageLightTint(_day)),
                    ),
                  ],
                ),
              // Top bar: back, camera toggle and the frame numbers.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            _OverlayButton(
                              icon: Icons.arrow_back,
                              tooltip: 'Back',
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                            const SizedBox(width: 8),
                            FilterChip(
                              label: Text(
                                _follow
                                    ? 'camera: follow hero'
                                    : 'camera: whole town',
                              ),
                              selected: _follow,
                              onSelected: (value) {
                                setState(() {
                                  _follow = value;
                                  _clearInput();
                                });
                                _applyCamera();
                              },
                            ),
                            const SizedBox(width: 8),
                            FilterChip(
                              label: Text('pixels: ${_pixelArt.name}'),
                              selected: _pixelArt != GpuPixelArt.off,
                              onSelected: (_) => _cyclePixelArt(),
                            ),
                            const Spacer(),
                            _OverlayLabel(
                              '${_fps.toStringAsFixed(0)} fps · '
                              '${_cpuMs.toStringAsFixed(1)} ms',
                            ),
                            const SizedBox(width: 8),
                            _OverlayButton(
                              icon: Icons.refresh,
                              tooltip: 'Reset view',
                              onPressed: _reset,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Center(child: _OverlayLabel(hint)),
                      ],
                    ),
                  ),
                ),
              ),
              // Bottom: the walk buttons at the two corners.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            _HoldButton(
                              icon: Icons.chevron_left,
                              label: _follow ? 'turn left' : 'walk left',
                              onChanged: (value) => _left = value,
                            ),
                            const SizedBox(width: 10),
                            _HoldButton(
                              icon: Icons.chevron_right,
                              label: _follow ? 'turn right' : 'walk right',
                              onChanged: (value) => _right = value,
                            ),
                          ],
                        ),
                        Row(
                          children: <Widget>[
                            _HoldButton(
                              icon: Icons.keyboard_arrow_down,
                              label: _follow ? 'walk back' : 'walk down',
                              onChanged: (value) => _down = value,
                            ),
                            const SizedBox(width: 10),
                            _HoldButton(
                              icon: Icons.keyboard_arrow_up,
                              label: _follow ? 'walk forward' : 'walk up',
                              onChanged: (value) => _up = value,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A round, translucent icon button for the overlays over the frame.
class _OverlayButton extends StatelessWidget {
  const _OverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x88000000),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        icon: Icon(icon, color: const Color(0xFFFFFFFF)),
        onPressed: onPressed,
      ),
    );
  }
}

/// Small white text with a dark drop shadow: readable over the light sky and
/// the grass without a panel behind it.
class _OverlayLabel extends StatelessWidget {
  const _OverlayLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: Color(0xFFFFFFFF),
        fontSize: 12,
        fontWeight: FontWeight.w600,
        shadows: <Shadow>[
          Shadow(color: Color(0xCC000000), blurRadius: 4),
        ],
      ),
    );
  }
}

/// A press-and-hold button for walking: it reports `true` on pointer down and
/// `false` on up or cancel, so the ticker can read it as an input.
///
/// A raw [Listener] rather than a `GestureDetector` tap: the pointer events
/// arrive without waiting for the gesture arena, so the hero stops the instant
/// the finger lifts.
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
    return Semantics(
      button: true,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        // Claims sideways drags so a press that slides off the button does not
        // leak to the page's drag-to-turn gesture underneath.
        child: GestureDetector(
          onHorizontalDragStart: (_) {},
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) => onChanged(true),
            onPointerUp: (_) => onChanged(false),
            onPointerCancel: (_) => onChanged(false),
            child: Container(
              width: 62,
              height: 62,
              decoration: const BoxDecoration(
                color: Color(0x88000000),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 32, color: const Color(0xFFFFFFFF)),
            ),
          ),
        ),
      ),
    );
  }
}
