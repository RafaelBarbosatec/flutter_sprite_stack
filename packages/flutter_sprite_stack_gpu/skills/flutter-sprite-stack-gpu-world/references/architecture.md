# Architecture of a GPU sprite-stack game

## Module layout

```
lib/
  game/
    simulation/            # pure Dart — no Flutter, no GPU types
      world_state.dart     # entities, rules, spawn tables
      physics.dart         # movement, collision against the core's boxes
      input_state.dart     # which keys/pointers are held (plain booleans)
    view/
      world_builder.dart   # world data → SpriteStackScene + objects + patches
      gpu_stage.dart       # StatefulWidget: renderer, atlas, ticker, frame
      hud.dart             # Stats footer while tuning (fps, stats, stopwatch)
    main.dart
test/
  simulation/              # flutter test / dart test — headless
```

The **simulation never imports** `flutter_sprite_stack_gpu`, `dart:ui` or
`package:flutter`. It is where the rules live, and the only part CI can verify
(`flutter test` has no Impeller context, but `SliceQuadBatch` / `GpuSceneBatch`
can still be exercised headless to assert vertex counts).

## Tick order

```dart
Duration? _last;
bool _pending = true;

void _requestRender() => _pending = true;

void _onTick(Duration elapsed) {
  final previous = _last ?? elapsed;
  _last = elapsed;
  final dt = ((elapsed - previous).inMicroseconds / 1e6)
      .clamp(0.0, 0.1).toDouble();

  if (!_paused && !_editing) {
    _simulation.step(dt, input: _input);
    _syncView();
    _scene.update(dt);
    _updateCamera(dt);
    _requestRender(); // For continuous motion. Skip if nothing changed.
  }
  if (!_pending) return;
  _pending = false;
  final watch = Stopwatch()..start();
  final image = _renderer.renderScene(
    scene: _scene,
    width: _kTarget,
    height: _kTarget,
    ground: _patches,                            // built once with the world
    clearColor: _kClear,
  );
  watch.stop();
  _cpuMs = _cpuMs * 0.8 + watch.elapsedMicroseconds / 1000 * 0.2;
  setState(() => _frame = image);                // 5. SpriteStackGpuFrame owns it
}
```

Gesture, editor and resize handlers apply changes and call `_requestRender()`.
Keep these handlers free of renderer calls. Accumulate drag deltas and derive
pinch zoom from the gesture's starting zoom times its cumulative scale.
Simulation may need several fixed steps or none. Consume pending redraws
once after those steps, including while paused or editing.

For an async adapter, leave the request pending while a render is in flight.
Clear it before starting work, release the busy flag in `finally`, and let the
next tick consume any newer request. Never immediately loop on completion.
A boot image can be rendered once before starting the ticker.

### Update dependencies

- `_syncView` before `_scene.update` so a freshly switched `animation` or
  `StackMotion` sees the new position immediately.
- The follow camera **after** the sync: `SpriteStackFollowCamera.update` takes
  the subject point and yaw it should chase.
- `scene.update(dt)` never moves anything: position, yaw, colliders and the
  camera stay yours.

`_syncView` copies only what changed:

```dart
carObject
  ..position = SpriteStackPoint(car.x, car.y, 0)
  ..yaw = car.heading;
```

## World data → scene

```dart
class WorldProp {
  const WorldProp(this.stack, this.x, this.y,
      {this.scale = 1, this.yaw = 0, this.sway = 0, this.phase = 0, this.solid = true});
  final String stack;        // key in the loaded stacks map
  final double x, y, scale, yaw, sway, phase;
  final bool solid;
}

SpriteStackScene buildScene(List<WorldProp> props, Map<String, SpriteStack> stacks) {
  final objects = <SpriteStackSceneObject>[];
  for (final p in props) {
    objects.add(SpriteStackSceneObject(
      stack: stacks[p.stack]!,
      position: SpriteStackPoint(p.x, p.y, 0),
      scale: p.scale,
      yaw: p.yaw,
      motion: p.sway == 0
          ? null
          : StackMotion(sway: p.sway, speed: 1.5, wave: 0.6, phase: p.phase),
    ));
  }
  return SpriteStackScene(
    camera: SpriteStackCamera.orbit(yaw: 0.6, pitch: 0.55, distance: 900),
    zoom: 1.5,
    sky: const SpriteStackSky(top: Color(0xFF08111C), horizon: Color(0xFF25405A), bottom: Color(0xFF0E1822)),
    ground: const SpriteStackGround(extent: 3000, step: 0, cellSize: 0),
    objects: objects,
  );
}
```

Model props with a `StackMotion` phase when trees/grass should sway: the phase
(`random * 2π`) desynchronises them, otherwise the whole forest breathes in
unison.

Ground for a town: build `List<GpuGroundPatch>` once alongside the props —
grass base, lawns, sidewalks, asphalt, in that paint order (later patches cover
earlier ones). A cell grid is for dioramas only.

## The planning JSON

`scripts/scene_budget.py` reads the same numbers your code will use:

```json
{
  "canvas": {"width": 256, "height": 256},
  "camera": {"yaw": 0.6, "pitch": 0.55, "distance": 900, "zoom": 1.5},
  "scene": {"minimumProjectedPixels": 0.5, "sliceLod": true,
            "sliceLodPixels": 1.0, "drawOutlines": true, "drawShadows": true},
  "stacks": {
    "robot": {"slices": 24, "sliceWidth": 32, "sliceHeight": 32, "frames": 1},
    "house": {"slices": 29, "sliceWidth": 48, "sliceHeight": 48, "frames": 1},
    "tree":  {"slices": 43, "sliceWidth": 32, "sliceHeight": 32, "frames": 1},
    "heli":  {"slices": 24, "sliceWidth": 68, "sliceHeight": 76, "frames": 8}
  },
  "objects": [
    {"stack": "house", "position": [0, -78, 0], "scale": 1.05},
    {"stack": "tree",  "position": [-78, 0, 0], "scale": 0.95},
    {"stack": "heli",  "position": [0, -20, 32], "scale": 0.72},
    {"stack": "robot", "position": [78, 78, 0], "scale": 1.2}
  ],
  "atlas": {"padding": 1, "maxSide": 4096}
}
```

What to look for:

- **drawn / culled / behind / too small** — placed props that never show are
  wasted work or a sign the camera framing is off.
- **slicesDrawn/slicesTotal** — if LOD is skipping > 30–40% and the props look
  fine on device, that is healthy; if a hero prop is heavily decimated, set
  `object.sliceStep = 1`.
- **quads** — with ink, each drawn slice costs 5 quads (1 body + 4 ink) plus 1
  shadow per prop. 30 000–50 000 quads per frame is a sensible ceiling to aim
  for on a phone.
- **atlas estimate** — the script errors above `maxSide`; the footprint atlas
  packer throws above 4096 by default. Split assets across two atlases (two
  renderers) if you must, or cut frames.

## Tuning table

| Symptom on device | Knob | Effect |
| --- | --- | --- |
| too many props / low fps | `scene.minimumProjectedPixels` 0.5 → 1.5 | drops props < 1.5 px on both axes |
| lots of slices drawn | `scene.sliceLod` on, `sliceLodPixels` 1.0 → 1.5 | every nth slice skipped |
| hero prop blocky | `object.sliceStep = 1` | disables LOD for that prop only |
| outline too expensive | `scene.outlineMinimumPixels` up, or `object.outline = false` | skips ink on small props |
| too many quads under the player | `scene.cutout` radius down | cut props only inside the window |
| sawtooth edges | target too small or `SpriteStackGpuFrame.fit` stretched | render 256–384, `BoxFit.fill` in a square box |
| shadows missing | footprint atlas passed? stack packed? `scene.drawShadows`? | see runtime skill |
| prop wobbles when rotating | bad strip (per-slice crop) | re-author with `validate_stack.py --strict` |

## Testing headless

```dart
test('the world fits the atlas', () async {
  final stacks = await loadStacks();            // asset load in a test env
  final atlas = await SpriteStackAtlas.pack(stacks.values.toList());
  for (final s in stacks.values) {
    expect(atlas.contains(s), isTrue);
  }
  final batch = SliceQuadBatch(atlas);
  batch.addStack(stacks['house']!, position: const Offset(100, 200), yaw: 0.4);
  expect(batch.vertexCount, greaterThan(0));
});
```

`GpuSceneBatch.addScene(scene, size, batch)` gives `GpuSceneStats` — assert the
drawn/culled/slices numbers for your world data without a GPU. Keep those tests
in `test/`, next to the simulation tests; they run in CI.

## Checklist before calling a scenario "done"

- [ ] `scene_budget.py` clean (no errors; quads/atlas in budget).
- [ ] every asset passes `validate_stack.py --strict`.
- [ ] simulation unit tests pass; geometry tests pass headless.
- [ ] runs on a device with Impeller: no startup error, 60 fps target, stats
      footer sane, no image leak (watch memory over a minute).
- [ ] full camera orbit: no wobble, no culling pop of props that should be
      visible, cutout follows the player, shadows/outline as designed.
- [ ] pause/resume + app background → foreground: held inputs cleared, `dt`
      clamped, nothing teleports.
