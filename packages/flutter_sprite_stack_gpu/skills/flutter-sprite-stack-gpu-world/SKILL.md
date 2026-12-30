---
name: flutter-sprite-stack-gpu-world
description: Build complex games and scenarios with flutter_sprite_stack_gpu — data-driven worlds, ground patches, chase/orbit cameras, gesture scheduling, collision, cutout, entity/view separation, frame budgets, scene planning with the scene_budget.py script and the on-device validation checklist. Use when asked for a game, level, city, diorama or a large scene on the GPU sprite-stack renderer.
license: MIT
metadata:
  package: flutter_sprite_stack_gpu
  version: "0.20.0"
---

# Building worlds and games on the GPU renderer

The GPU renderer draws a `SpriteStackScene`: props with camera, ground, sky,
culling and slice LOD. A game around it is three things kept apart:

1. **The simulation** — plain Dart: positions, movement, physics, rules, AI,
   input state. No Flutter widgets, no GPU types; unit-testable headless.
2. **The world data** — where the props are, what they are, how the ground is
   painted. Built **once** (or when the level changes), not every tick.
3. **The view** — `SpriteStackScene` + `SpriteStackSceneObject`s whose fields
   are copied from the simulation each tick, rendered with `renderScene`.

Keep the simulation testable: it is the only part CI can run (`flutter test` has
no GPU context). The view is verified on a device.

## Workflow

1. **Plan the scene before writing it.** Describe the camera, the stacks
   (`slices`, `sliceWidth`, `sliceHeight`, `frames`) and the props in a JSON and
   run the budget script:

   ```bash
   python3 scripts/scene_budget.py scene.json
   ```

   It reports drawn / culled / behind / too small props, slices before and after
   LOD, total quads, atlas estimates, and errors like a stack missing from the
   atlas or an atlas over 4096 px. Iterate on the JSON until the numbers look
   sane (see `references/architecture.md` for the sample file and the budgets).

2. **Author the assets** with the `flutter-sprite-stack-gpu-sprites` skill and
   validate every strip with its `validate_stack.py` (for example
   `python3 validate_stack.py assets/house_stack.png --slices 29`).

3. **Build the world data** as const tables/generators (block layout, prop
   lists, `GpuGroundPatch` list, `StackMotion` phases, sockets). One function
   that turns the data into `SpriteStackSceneObject`s and patches, called once.

4. **Write the simulation loop** in plain Dart; step it with a fixed or
   clamped `dt` (the example clamps to 0.1 s so a stalled frame cannot
   teleport the car).

5. **Sync and render** in the ticker, in this order:

   ```dart
   input → simulate(dt) → copy entity state into scene objects → scene.update(dt)
   → camera (follow/orbit) → renderScene → setState(() => frame = image)
   ```

   `scene.update(dt)` advances `StackMotion` and `object.animation`; do not
   also advance `object.time` yourself. The camera update goes **after** the
   sync when the follow camera reads the subject's new position/yaw.

6. **Validate on a device** (there is no other way to see the frame):
   `flutter run -d <device>` with Impeller on, check fps and stats, then tune
   LOD / thresholds (see the checklists below).

## World patterns that scale

- **Data-driven props.** A `WorldProp` record (stack id, position, scale, yaw,
  motion phase, collider size) → build objects in a loop. Adding a town is
  editing a list, not writing code.
- **Ground: patches, not cells.** A cell grid costs one quad per cell: fine
  for a small checker diorama, fatal for a neighbourhood. Streets, sidewalks
  and lawns are a few dozen `GpuGroundPatch` rectangles over a ground with
  `step: 0, cellSize: 0`. Build the patch list once.
- **A textured floor is a perspective texture, not a grid of cells.** Set
  `ground.texture = SpriteStackGroundTexture.image(image, tileSize: ...)` with
  `textureMode: SpriteStackGroundTextureMode.perspective`, and upload the image
  once: `await renderer.prepareGroundTexture(image)` before the first frame
  (`renderScene` throws otherwise). One tile every `tileSize` world units;
  keep `cellSize: 0` (or any value — the mode ignores cells, it is the fill and
  the patches that still matter) and scatter small sprite-stack props (grass
  tufts) on top with a `StackMotion` whose `phase` comes from the world
  position so the wind travels instead of moving everything in lockstep.
- **Reuse one scene, move objects.** Do not rebuild `SpriteStackScene` every
  frame: keep the objects and change `position`, `yaw`, `frame`, `scale`.
  Rebuild only when the level changes.
- **Spatial buckets for logic.** Keep simulation entities in a grid keyed by
  block/chunk if you need collisions or culling beyond what the renderer
  does (the renderer only culls off-screen / behind camera / sub-pixel).
- **Camera as a state machine.** Orbit (diorama), chase (`SpriteStackFollowCamera`
  on the core, rates + `lookAhead`), cinematic (lerp between poses). Drive the
  core `SpriteStackCamera` fields — `yaw`, `pitch`, `distance`, `target`.
- **Cutout follows the hero.** `scene.cutout = SpriteStackSceneCutout(subject:,
  radius:, feather:)` set on the scene object that represents the player; switch
  `subject` when the controlled entity changes, set `null` for a free view.
- **Interaction is Flutter + scene picking.** Gestures are ordinary Flutter
  (`GestureDetector` around `SpriteStackGpuFrame`); the picking is the core
  scene's and matches the GPU pixels because the projection is shared:
  `scene.objectAt(pointer, size, padding:)` → prop under the finger (bounds,
  nearest wins), `scene.groundPointAt(pointer, size)` → the ground point to
  move it to, `scene.projectObject(object, size).bounds` and
  `scene.projectPoint(...)` → overlay ring and drop-cell quad. Pointer
  coordinates are **render-target pixels**: scale by `targetSide / boxSide`,
  and remember the frame fills the box (`BoxFit.fill`) — with `contain`/`cover`
  subtract the letterbox. For a "place furniture" game keep the snap/occupancy
  rules in a plain Dart class (the example's `PlaceBoard`) and unit-test them:
  tap selects, drag commits only to a free cell, a rejected drop leaves the prop
  where it was. `objectAt` ignores culling, so check your own visibility rule
  (or keep `minimumProjectedPixels` low in build/move modes).
- **Particles for the cheap motion.** One core `SpriteStackParticleSystem` on
  `scene.particles` draws on the GPU path with no extra code: pixel particles
  (colour + size, no atlas) for sparks, smoke, dust, rain; stack particles
  (`emit(stack:, frame:)`, the stack in the atlas) for leaves, petals, puffs —
  they dissolve by slices instead of fading. Drive continuous emitters with a
  `rate * dt` accumulator per effect (`_emberCarry += 12 * dt; while (>= 1)`),
  emit into one pool and let `scene.update(dt)` advance it. Raise `gravity`
  /`drag` per pool, not per particle: with gravity down, embers rise on launch
  velocity and fade while leaves fall. Budget ~1 quad/particle for the pixel
  kind and `sliceCount` quads for a stack kind.
- **Groups for articulated props.** A car's steering wheels, a turret, a
  windmill rotor are `SpriteStackGroup`s, drawn by both paths: the flat path
  (`render(draws:)` with `GpuSpriteStackDraw(group: ...)`) and the scene path
  (`SpriteStackSceneObject(stack: parent, group: group)` → `addGroup`,
  `addGroupInk`, `addGroupFootprint`). The scene path merges the children into
  the prop's depth band with one outline and one union shadow; the shadow
  needs the group in `SpriteStackFootprintAtlas.pack(groups: [group])`, and
  the collision volume is still the parent alone unless you pass an explicit
  `SpriteStackCollider.size`.
- **A walkable diorama** (the example's Village page): keep the layout as data
  (`VillagePatch` rects for the floor, `VillageProp` positions for the stacks),
  the walker as a plain class and the camera as a constant table. Two control
  schemes are worth having: screen-relative walking with an overview orbit
  camera (arrows move in the camera's frame: right = `(cos yaw, sin yaw)`,
  up = `(-sin yaw, cos yaw)`) and forward/turn with a chase camera
  (`SpriteStackFollowCamera`, the `Drive` recipe). Snap the camera on the
  toggle instead of letting the follow rates swing it across the town. For a
  full-screen page pick the render target from the window's aspect ratio
  (shorter side fixed, longer side up to 2×) and solve the overview zoom and
  pan with the scene's own `projectPoint` over the terrain corners and prop
  tops — the projection is linear in `zoom` about the screen centre, so one
  bounds measurement gives the fit for any target shape. A horizontal drag can
  turn the overview and a two-finger pinch can zoom it: one `onScaleStart` /
  `onScaleUpdate` pair covers both (`details.pointerCount >= 2` → pinch,
  otherwise read `focalPointDelta.dx`), which avoids the `GestureDetector`
  assertion that forbids a horizontal drag and a scale on the same widget. Ignore
  the vertical axis so a swipe up or down leaves the camera alone, refit after
  every rotation step, absorb the frame where `pointerCount` changes (the focal
  point jumps), and keep the world point under the fingers in place while
  zooming (solve the target pan: moving the target by `delta` moves the image
  by `-delta * zoom * distance / depth`, and iterate once — the projection is
  not quite affine). Give the hold buttons their own
  `GestureDetector(onHorizontalDragStart: ...)` so a press that slides off a
  button does not leak to the page gesture. Guard both controls with
  `!follow` — with the chase camera the yaw is the hero's.
- **Framing a whole scene is `SpriteStackScene.fitCamera`.** Don't hand-roll the
  diorama fit: `fitCamera(points, size, yaw:, pitch:)` sets the camera's yaw,
  pitch, distance and target and returns (and sets) `scene.zoom`. It solves a
  far distance from the bounds (400 × their radius) on purpose — see the next
  bullet — and works for any target aspect ratio. Re-run it whenever the target
  size changes or the user turns the scene; it costs a handful of projections.
- **A diorama needs a parallel projection, and distance is what buys it.** The
  core scales a prop by `zoom * distance / depth` and takes its elevation from
  the eye (`atan2(height, horizontalDistance)`). With a short camera distance
  and a scene this wide, the near houses come out 10–15% bigger and with a
  steeper roof than the far ones — identical props look crooked against the
  grid — and with a travelling chase camera every house creeps through those
  shapes as the subject walks past (measured on the Village: 1.7–2.0× scale and
  26–34° of elevation spread across the six houses at distance 520). The fix is
  free: pull the eye far away. At distance 60000 the spread is under 0.5% and
  the town reads as the isometric projection it is laid out for. The scale at
  the subject is `zoom` whatever the distance (`zoom * distance / depth` with
  `depth ≈ distance`), so the framing does not change — for the overview the
  fit solves the zoom, and for the chase camera zoom 1 keeps the hero the same
  size. Assert it in a test: max/min `focal / depth` and max−min elevation
  across the props, from `camera.basis`.

## Budgets (starting points, measure on device)

| Quantity | Comfortable | Notes |
| --- | --- | --- |
| props drawn per frame | ≤ 150–300 | quads = slices drawn each |
| slices drawn per frame | ≤ 8 000–15 000 | `lastSceneStats.slicesDrawn` |
| quads per frame (with ink) | ≤ 40 000–70 000 | ink is ×4 every slice |
| atlas side | ≤ 2048 (≤ 4096) | one texture, `SpriteStackAtlas.pack` |
| target side | 128–384 | art pixels; `SpriteStackGpuFrame` scales |
| frames per strip | 2–8 | memory × frames; animate only what changes |

If the scene is over budget: raise `minimumProjectedPixels` (drop specks), keep
`scene.sliceLod = true` (`sliceLodPixels` 1.0), lower the outline
`outlineMinimumPixels`, cut frames, or split the world into chunks and show one.

## Rules

1. **The editor/renderer path is not the game loop.** No game logic inside
   `build`, `paint` or the painter; one ticker drives simulation + render.
2. **Own the resources once**: stacks, atlas, footprint atlas, renderer are
   created in `initState` and disposed in `dispose`. Never in `build`.
3. **Hand every frame to `SpriteStackGpuFrame`** (it owns `ui.Image`) or
   dispose the previous image yourself; leaking images kills a long-running
   game fast.
4. **Clamp `dt`** (e.g. `dt.clamp(0, 0.1)`) in the ticker; the first tick's
   `elapsed` is large and a resume from background can skip seconds.
5. **Stats on screen while developing**: `renderer.lastSceneStats` + a
   `Stopwatch` around `renderScene` in a small footer. `drawn / culled /
   slicesDrawn / slicesTotal / inkQuads` tell you which knob to turn.
6. **Every stack in the atlas** incl. animation frames and group children;
   footprint atlas for shadows (groups passed via `groups:`).
7. **Backend requirements.** Use Impeller natively and WebGL2 in the browser.
   The core Canvas renderer remains an option for browsers without WebGL2.
8. **Submit at most once per display frame per view.** Accumulate gestures,
   button actions and viewport changes, then mark the view dirty. Only the
   ticker calls the renderer after initialization. Pause simulation without
   blocking camera and editor redraws. See [tick order](references/architecture.md#tick-order)
   for the pending flag and async backend rules. Repeated draws can recycle
   native textures still on screen. Check scheduling and image lifetime
   before considering changes to the renderer's target ring.

## Validate before calling it done

- `flutter analyze` clean; simulation classes have unit tests (`flutter test`
  runs them headless — geometry batches too: `SliceQuadBatch` / `GpuSceneBatch`
  give vertex counts to assert on).
- `scene_budget.py` on the planned scene: no errors, slices/quads in budget.
- `validate_stack.py --strict` on every asset (no gaps, no pivot drift, hard
  alpha, slice 0 not empty). A clip that bounces or jumps keeps headroom: its
  low frames leave top slices empty, which `--strict` flags — validate those
  without it and note the reason.
- If the game is interactive: the picking/placement rules have headless tests
  (which cell a pointer maps to, blocked drops), and the drag was tried on a
  device — `objectAt` is bounds-based, so check that the tap target feels right
  with `pickPadding` and that the overlay ring lands on the art.
- On device, with the on-screen stats: fps holds (60 on the example's Drive
  mode), `drawn` ≈ what you placed, `slicesDrawn < slicesTotal` when LOD is on,
  no startup error, rotation/orbit smooth, cutout follows the player, shadows
  present (footprint atlas passed), outline on.
- Count submissions during rapid drag and pinch on the target device.
  Multiple events and simulation steps in one frame must produce at most
  one draw of the latest view. Test paused input and idle frames too.
- Rotate the camera through a full turn: no prop wobbles (that is a bad stack),
  no shimmer in the silhouette (render target is art-sized and the widget uses
  nearest filtering).

## More

- `references/architecture.md` — module layout, tick order in code, world data
  schema, the sample `scene.json`, tuning table, testing headless.
- The `flutter-sprite-stack-gpu-runtime` skill — renderer/API recipes and the
  device troubleshooting table.
- The `flutter-sprite-stack-gpu-sprites` skill — authoring and validating the
  strips.
- `scripts/scene_budget.py` — the planning/validation tool.
