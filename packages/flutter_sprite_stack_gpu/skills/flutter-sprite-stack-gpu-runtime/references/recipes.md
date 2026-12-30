# Recipes — flutter_sprite_stack_gpu

Every recipe assumes the requirements in `SKILL.md` (Flutter 3.47.6+, Impeller and Flutter GPU
on native or WebGL2 on web) and the golden path: one renderer, one atlas, `initialize()`
awaited, render from a ticker into a small target, show with
`SpriteStackGpuFrame`.

## 1. A ticker-driven widget that owns everything

```dart
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';

class GpuStage extends StatefulWidget {
  const GpuStage({super.key, this.paused = false});
  final bool paused;
  @override
  State<GpuStage> createState() => _GpuStageState();
}

class _GpuStageState extends State<GpuStage>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  SpriteStack? _house, _tree, _car;
  SpriteStackAtlas? _atlas;
  SpriteStackGpuRenderer? _renderer;
  SpriteStackScene? _scene;
  ui.Image? _frame;
  Duration? _last;
  bool _dirty = true;
  int _pointers = 0;
  double _previousScale = 1;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _boot();
  }

  Future<void> _boot() async {
    final house = await SpriteStack.load('assets/house_stack.png', sliceCount: 29);
    final tree = await SpriteStack.load('assets/tree_stack.png', sliceCount: 43);
    final car = await SpriteStack.load('assets/car_stack.png', sliceCount: 15);
    final atlas = await SpriteStackAtlas.pack([house, tree, car]);
    final footprints = SpriteStackFootprintAtlas.pack([house, tree, car]);
    final renderer = SpriteStackGpuRenderer(atlas: atlas, footprints: footprints);
    await renderer.initialize();
    if (!mounted) {
      renderer.dispose();
      atlas.dispose();
      house.dispose();
      tree.dispose();
      car.dispose();
      return;
    }
    setState(() {
      _house = house;
      _tree = tree;
      _car = car;
      _atlas = atlas;
      _renderer = renderer;
      _scene = _buildScene();
    });
    _ticker.start();
  }

  SpriteStackScene _buildScene() => SpriteStackScene(
        camera: SpriteStackCamera.orbit(yaw: 0.6, pitch: 0.55, distance: 900),
        zoom: 1.5,
        sky: const SpriteStackSky(
          top: Color(0xFF08111C),
          horizon: Color(0xFF25405A),
          bottom: Color(0xFF0E1822),
        ),
        ground: const SpriteStackGround(
          extent: 900, step: 100, cellSize: 100,
          checker: [Color(0xFF1A2836), Color(0xFF1F3040)],
        ),
        objects: [
          SpriteStackSceneObject(stack: _house!, position: SpriteStackPoint(0, -80, 0)),
          SpriteStackSceneObject(stack: _tree!, position: SpriteStackPoint(90, 0, 0),
              motion: const StackMotion(sway: 1.2, speed: 1.5)),
          SpriteStackSceneObject(stack: _car!, position: SpriteStackPoint(0, 80, 0)),
        ],
      );

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final scene = _scene;
    final previous = _previousScale;
    _previousScale = details.scale;
    if (_pointers != details.pointerCount) {
      _pointers = details.pointerCount;
      return; // Rebase when a finger joins or leaves.
    }
    if (scene == null) return;
    if (_pointers == 1) {
      scene.camera.yaw -= details.focalPointDelta.dx * 0.008;
    } else if (_pointers >= 2 && previous > 0) {
      // Flutter reports cumulative scale. Apply only this event's ratio.
      scene.zoom = (scene.zoom * details.scale / previous)
          .clamp(0.5, 3.0).toDouble();
    }
    _dirty = true;
  }

  void _onTick(Duration elapsed) {
    final previous = _last ?? elapsed;
    _last = elapsed;
    final scene = _scene, renderer = _renderer;
    if (scene == null || renderer == null) return;
    if (!widget.paused) {
      final dt = (elapsed - previous).inMicroseconds / 1e6;
      scene.update(dt.clamp(0.0, 0.1).toDouble());
      _dirty = true; // This example has a continuously swaying tree.
    }
    if (!_dirty) return; // Paused games can still redraw camera edits.
    _dirty = false;
    final image = renderer.renderScene(
      scene: scene, width: 256, height: 256, clearColor: const ui.Color(0xFF0E1822));
    setState(() => _frame = image);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _renderer?.dispose();
    _atlas?.dispose();
    _house?.dispose();
    _tree?.dispose();
    _car?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
        child: AspectRatio(
          aspectRatio: 1,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: (details) {
              _pointers = details.pointerCount;
              _previousScale = 1;
            },
            onScaleUpdate: _onScaleUpdate,
            child: SpriteStackGpuFrame(image: _frame),
          ),
        ),
      );
}
```

Keep the ticker running when simulation pauses but camera or editor input
is still allowed. For a static scene mark it dirty only on visible changes.
The frame widget owns each image it receives. With a custom `RawImage`,
dispose the replaced image after the frame and the last image on unmount.

### Async adapters and validation

If a backend wraps the synchronous GPU call in a Future, guard the ticker
with `if (!_dirty || _rendering) return;`. Set `_rendering = true` and clear
`_dirty` before awaiting. Dispose a late image if the view has closed.
Reset `_rendering` in `finally`. Leave any new dirty request for the next
tick. An immediate `do/while` retry can redraw several times in one frame.

To check the integration, count renderer calls by Flutter frame timestamp.
Send several drag updates between ticks and verify one submission with the
sum of the deltas. Repeat with pinch, a paused simulation and a resize.
Verify a clean paused tick submits nothing. On the target device, rotate
and zoom out and back. Watch for flicker and compare matching poses with
animation frozen. Readback alone can miss a transient compositor glitch.

## 2. Flat path with depth slots (no camera)

```dart
final image = renderer.render(
  width: 256,
  height: 256,
  clearColor: const ui.Color(0xFF1B2430),
  draws: [
    GpuSpriteStackDraw(stack: house, position: const ui.Offset(62, 214), yaw: yaw, depth: 0),
    GpuSpriteStackDraw(stack: tree,  position: const ui.Offset(194, 210), yaw: -yaw, depth: 0),
    GpuSpriteStackDraw(stack: robot, position: const ui.Offset(128, 224), yaw: yaw, depth: 1),
  ],
);
```

`depth` is the painter slot: the prop with the larger `depth` is drawn on top.
`SpriteStackGroup` works here and in a scene (`SpriteStackSceneObject(group: ...)`):

```dart
GpuSpriteStackDraw(
  group: car,                                  // chassis + steering wheels
  position: const ui.Offset(128, 224),
  yaw: yaw, pitch: pitch, scale: scale, depth: 1,
  // SliceCut / StackMotion / sliceStep / frame apply to the parent only.
),
```

## 3. Follow camera over a world of ground patches

The core `SpriteStackFollowCamera` moves a core `SpriteStackCamera`; the GPU
only draws. A residential block: streets/sidewalks/lawns as `GpuGroundPatch`
(a few dozen quads at any distance — cheaper than 5-unit ground cells), houses
per block, trees in the corners, the car as the subject.

```dart
final ground = <GpuGroundPatch>[
  const GpuGroundPatch(rect: Rect.fromLTRB(-2000, -2000, 2000, 2000), color: grass),
  for (final block in blocks)
    GpuGroundPatch(rect: lawnRect(block), color: lawn),
  for (final k in streetLines) ...[
    GpuGroundPatch(rect: sidewalkRect(k), color: concrete),
    GpuGroundPatch(rect: asphaltRect(k), color: asphalt),
  ],
];

final image = renderer.renderScene(
  scene: world,
  width: 256,
  height: 256,
  ground: ground,
  clearColor: const ui.Color(0xFF1B2430),
);
```

- Scene ground grid off (`SpriteStackGround(extent: 2000, step: 0, cellSize: 0)`)
  when patches paint every square.
- Each tick: move the car object (`position`, `yaw`), then

```dart
follow.update(
  world.camera,
  subject: SpriteStackPoint(car.x, car.y, 0),
  yaw: car.heading,
  velocity: SpriteStackPoint(forward.dx * speed, forward.dy * speed, 0),
  dt: dt,
);
world.update(dt);          // sway + animation, after moving props
```

- Collision stays in the core: `SpriteStackCollider` on the prop +
  `SpriteStackScene.move` / `blocks`, `SpriteStackCollisionBody.resolveCapsule`
  for a capsule sweep.

## 4. Cutout window that follows the player

```dart
scene.cutout = SpriteStackSceneCutout(subject: playerObject, radius: 76, feather: 0.4);
```

Props **nearer than the subject** whose projected bounds touch the window lose
the disc (body, ink and shadow); the subject is never cut. Radius is in target
pixels — use the same value your camera zoom expects (a 256 px target at
`zoom: 1.5` used 70–76 in the example). Set `scene.cutout = null` to turn it
off. Houses and trees behind the player stay solid — that is what lets the
player be seen.

## 5. Groups: chassis with steering wheels

```dart
const sockets = {
  'wheelFL': SpriteStackSocket(offset: Offset(-12, 18.5)),
  'wheelFR': SpriteStackSocket(offset: Offset(12, 18.5)),
};
final car = SpriteStackGroup(chassis, sockets: sockets, children: [
  SpriteStackChild(name: 'wheelFL', stack: wheelLeft, socket: 'wheelFL'),
  SpriteStackChild(name: 'wheelFR', stack: wheelRight, socket: 'wheelFR'),
]);

// All casters in the slice atlas; the group in the footprint atlas for the
// union shadow.
final atlas = await SpriteStackAtlas.pack([chassis, wheelLeft, wheelRight]);
final footprints = SpriteStackFootprintAtlas.pack(
  [chassis, wheelLeft, wheelRight], groups: [car]);

car.child('wheelFL')?.yaw = steer;
car.child('wheelFR')?.yaw = steer;
```

Children have their own `offset`/`elevation`/`yaw`/`scale`/`frame`; the parent
keeps `SliceCut`, `StackMotion`, `sliceStep` and `frame`. One outline ring and
one shadow quad for the whole group.

## 6. Animation and clip switching

```dart
// One strip, two clips at different speeds (core types).
final rotor = SpriteStackAnimator({
  'idle': SpriteStackClip(heli, frameDuration: 0.26),
  'full': SpriteStackClip(heli, frameDuration: 0.055),
});
final helicopter = SpriteStackSceneObject(
  stack: heli, position: SpriteStackPoint(0, -20, 32), animation: rotor);

// Later:
rotor.play('full');
heliObject.frame = rotor.frame;   // show the new clip's first frame at once
```

`scene.update(dt)` steps the player and copies `frame` (and `stack`, when the
clip uses another strip). The atlas must include **every strip** the clips use
(`rotor.stacks` is the list). Flat path: `GpuSpriteStackDraw(stack: rotor.stack,
frame: rotor.frame, ...)`.

## 7. Reading the stats while tuning

```dart
final s = renderer.lastSceneStats;
// drawn / culled / behindCamera / tooSmall
// slicesDrawn / slicesTotal   -> LOD saving
// outlined, inkQuads          -> outline cost (1 quad per drawn slice; drawn 4x)
// shadowed, cutouts
// groundCells, groundPatches, groundLines, sky
```

Cheap tuning loop on a device:
1. Start from the numbers the example prints in Stress mode (250–5000 props).
2. Turn `scene.sliceLod = false` and watch `slicesDrawn` jump — that is the LOD
   working; keep `sliceLodPixels` at 1.0 unless the props are tiny.
3. Raise `minimumProjectedPixels` (0.5 → 1.5) if small props still cost time.
4. Measure the Dart side with a `Stopwatch` around `renderScene` — it excludes
   the GPU's own execution (you cannot see that from Dart).
