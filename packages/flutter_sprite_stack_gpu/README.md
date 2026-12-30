# flutter_sprite_stack_gpu

A cross-platform GPU renderer backed by [Scene Core](https://pub.dev/packages/scene_core)
for [`flutter_sprite_stack`](https://pub.dev/packages/flutter_sprite_stack).

The core package rasterises every slice on the CPU, pixel by pixel — perfect for
a handful of props or a software fallback, but O(props × pixels × slices) in Dart per
frame. This package is the other half of the split described in the
[strategy doc](https://github.com/RafaelBarbosatec/flutter_sprite_stack/blob/main/docs/strategy/core-and-gpu.md):
the 3D scene and the many-props path.

📖 **Documentation:** https://docs.page/RafaelBarbosatec/flutter_sprite_stack/guide/gpu

> **Status: public preview.** This migration uses Scene Core's GPU interface,
> with Flutter Scene providing the native Impeller host and the browser image
> bridge. The Web backend uses WebGL2. See the [migration baseline](validation/scene-core.md)
> and [slice instancing measurements](validation/instancing.md).

## Experimental slice instancing

The renderer reuses staging blocks and shares viewport, cutout and zero-shift
uniforms across passes. Enable compact slice records at build time with
`--dart-define=SPRITE_STACK_INSTANCING=true`. Omit the flag to use the
expanded stream. A full rebuild is required when switching paths.

```sh
cd example
flutter run --profile --enable-flutter-gpu --dart-define=SPRITE_STACK_INSTANCING=true
flutter run -d chrome --release --dart-define=SPRITE_STACK_INSTANCING=true
```

The instanced path uses a persistent six-vertex quad and 176 bytes per
body slice, outline or footprint. The expanded path uses 576 bytes per
quad. Both project on the CPU and preserve draw ordering. The public
`SliceQuadBatch.vertices` layout stays unchanged. Inspect
`renderer.lastUploadBytes` after a render to measure dynamic vertex and
uniform payload, excluding padding, textures and the static quad.
The experimental shader needs 12 vertex attributes. Verify it on target
devices before shipping. A build without the flag is the fallback.

## Persistent geometry and effect bounds

Two independent build flags enable the instanced renderer automatically.
Both are experimental and disabled by default.

- `--dart-define=SPRITE_STACK_PERSISTENT=true` keeps unchanged projected
  ranges in the CPU batch and promotes repeated streams to immutable GPU
  buffers. The shader projects ordinary snapped, unrolled slices from local
  bounds. Groups, rolled sprites and continuous sampling keep their explicit
  corners. A changing camera still requires CPU projection and re-upload.
- `--dart-define=SPRITE_STACK_TIGHT_EFFECTS=true` narrows the coverage
  margin on soft-grid outlines of single stacks and crops their shadows to
  each frame's nonzero footprint. Outlines still use four ordered directions.
  No quality level is selected automatically.

For the combined path on a physical Android device, run from the example:

```sh
flutter run --profile --enable-flutter-gpu \
  --dart-define=SPRITE_STACK_PERSISTENT=true \
  --dart-define=SPRITE_STACK_TIGHT_EFFECTS=true
```

Add `--dart-define=RUN_GPU_BENCH=true --dart-define=BENCH_MATRIX=true`
to include a moving-camera trial and separate outline/shadow trials.
See [measurements and cache limits](validation/persistent.md).

## What it does

- **One atlas texture, one vertex buffer for the props** per frame: every drawn
  cross-section of every stack becomes a screen-space quad
  (`x, y, u, v, depth, cut, shift`). The bodies go in one draw, the outline in
  four draws over the same stream (one per shift direction); the scene backdrop
  (sky + ground) is one more buffer and one more draw in the same pass, and a
  perspective ground texture one more.
- **Depth instead of sorting**: each slice's depth comes from its lift, and each
  stack gets a depth band from the painter order — slices, groups and neighbours
  occlude each other at slice granularity, with no per-pixel loop in Dart.
- **Nearest sampling**: the fragment shader discards transparent texels, so the
  stepped silhouette survives.
- **Core scenes on the GPU**: `renderScene` takes a core `SpriteStackScene` and
  paints its props with the scene's own camera, projection, culling and slice
  LOD — same numbers the CPU scene uses, so picking (`scene.objectAt`) keeps
  working.
- **Pixel-art finish**: 1 px ink outline (one quad per slice, shifted four ways
  by the vertex shader), ground
  shadow from a `SpriteStackFootprintAtlas`, `StackMotion`, `SliceCut`, `roll`,
  and the `SpriteStackSceneCutout` window — body, ink and shadow all respect
  them. The hole is the soft gradient, or the core's pixel Bayer dither when
  the cutout asks for `SpriteStackCutoutStyle.pixel`.
- **Groups**: a chassis with steering wheels, a turret, a rotor — merged into the
  parent's slice order with one outline and one union shadow.
- **Animation**: multi-frame strips and the core's `SpriteStackAnimator` clips
  need no GPU code — the scene feeds `object.frame` / `object.stack`.
- **`SpriteStackGpuFrame` widget**: paints the frame with nearest filtering and
  owns the `ui.Image` (swap, dispose after the old frame is painted, dispose the
  last on unmount).

## Requirements & enabling the GPU backend

The renderer uses Scene Core 0.25.0 and Flutter Scene 0.25.1, pinned together
because the low-level command and buffer API is internal. It does not create
a Flutter Scene 3D scene graph. The public rendering methods and synchronous
`ui.Image` return values stay the same. The diagnostic `shaderLibrary` getter
now returns Scene Core's `ShaderLibrary`, not the Flutter SDK type.

| requirement | what it means for you |
| --- | --- |
| **Flutter 3.47.6+** (stable) | The minimum required by the Flutter Scene host. |
| **Native** | Enable both Impeller and Flutter GPU. |
| **Web** (initial WebGL2 path) | A WebGL2-capable browser; no Impeller flag. |
| **Shader build** | The Scene build hook generates bundles for the consuming target in `flutter_scene_generated/`. No manual compilation. |

On Flutter 3.50.3, Impeller alone can still leave Flutter GPU disabled.
Use `flutter run --enable-impeller --enable-flutter-gpu` for development.
For packaged apps enable `io.flutter.embedding.android.EnableFlutterGPU`
in the Android application metadata or `FLTEnableFlutterGPU` in the Apple
Info.plist. To run the browser demo:

```sh
cd example
flutter run -d chrome
```

Web images are synchronous snapshots, unlike the native texture-backed
images; this is not a claim of zero-copy web presentation. Keep using
`SpriteStackGpuFrame` or dispose your own images when no longer needed.

## Install

```sh
flutter pub add flutter_sprite_stack_gpu
```

Or in `pubspec.yaml`:

```yaml
dependencies:
  flutter_sprite_stack_gpu: ^0.10.0
```

The core (`flutter_sprite_stack`) comes in transitively — import it as well for
`SpriteStack`, `SpriteStackScene`, the atlases and the scene object types.

## Agent skills (AI coding agents)

The package ships three **agent skills** in its `skills/` folder — instructions,
patterns and helper scripts that an AI coding agent (Claude Code, Cursor,
Codex, Copilot, Gemini CLI …) loads when you use this package. They follow the
open Agent Skills specification and are installed with the `package:skills` CLI:

```sh
# this package's skills (also works with `-s <skill>` for a single one)
dart run skills@ get -p flutter_sprite_stack_gpu

# or every skill from every dependency in your pubspec.yaml, non-interactive
dart run skills@ get --all
```

Running `dart run skills@ get` with no flags scans your dependencies and lets
you pick interactively. Skills are copied into `.agents/skills/`, where your
agent reads them; run the same command to update them later (it warns before
overwriting local edits). If you commit `.agents/skills/`, commit
`.config/dart_skills/` too — or add both to `.gitignore`.

| skill | use it for |
| --- | --- |
| `flutter-sprite-stack-gpu-runtime` | the renderer API: atlas + footprint masks, `render` / `renderScene`, `SpriteStackGpuFrame`, groups, animation, cutout, stats, and the device troubleshooting table |
| `flutter-sprite-stack-gpu-world` | building complex games and scenarios: data-driven worlds, ground patches, cameras, frame budgets, and `scripts/scene_budget.py` to plan/validate a scene before coding it |
| `flutter-sprite-stack-gpu-sprites` | authoring the art: 4-view sheet → carved slice strip, density tiers, frame atlases, groups/sockets, with `scripts/validate_stack.py` and `scripts/make_frame_atlas.py` |

The helper scripts are plain Python 3 standard library — no `pip install`
needed.

## Quick start

```dart
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';

final atlas = await SpriteStackAtlas.pack([car, tree, house]);
// Masks for the ground shadows (optional: omit it and no shadow is drawn).
final footprints = SpriteStackFootprintAtlas.pack([car, tree, house]);
final renderer = SpriteStackGpuRenderer(atlas: atlas, footprints: footprints);
// Loads the shader bundle and uploads the atlases; call once.
await renderer.initialize();

final image = renderer.render(
  width: 800,
  height: 600,
  clearColor: const ui.Color(0xFF101820),
  draws: [
    GpuSpriteStackDraw(stack: house, position: const ui.Offset(300, 380)),
    GpuSpriteStackDraw(
      stack: car,
      position: const ui.Offset(420, 420),
      yaw: 0.6,
      depth: 1,
    ),
  ],
);

// In a widget: hand the frame over. It paints the image with nearest
// filtering (one target pixel is one art pixel) and disposes the frame it
// replaces once that frame has been painted.
SpriteStackGpuFrame(image: image);
```

`initialize()` is asynchronous because `ShaderLibrary.fromAsset` is; after it
resolves, `render()` is synchronous so it can be called straight from a ticker
or painter. Each returned image is a fresh `ui.Image`; `SpriteStackGpuFrame`
owns the ones it is given (paint, swap, dispose after the old frame is drawn,
dispose the last on unmount), so nothing else needs to track them.

What is **not** allocated per frame is the render target: the colour and depth
textures come from a reusable ring of **four** per viewport size. The image a
frame returns wraps the target's texture (it is not a copy) and the raster
thread may still be reading it a few frames after the widget got it, so the
ring needs slack: with two targets a dragged overview (the whole town turning
between frames) flickered — every prop blinking, torn colour on some frames —
while the chase camera, whose frames barely change, looked fine. Four gives
three frames of slack and costs a few MB at art-sized targets. A steady frame
rate allocates the ring once; a resize retires it and builds a new one lazily
(one target per frame).

The frame's vertex streams are reused too: the quad batches live on the
renderer and are `clear()`ed each call (the growable float buffer stays), and
the upload goes through `GpuFrameUploads`, a small ring of host-visible device
buffers the renderer keeps for itself (it does its own bounds check and block
reuse, because `gpu.HostBuffer` in Flutter 3.41 lets an emplacement straddle
the end of its block). The command buffer is the one thing still created per
frame — `CommandBuffer.submit` throws on a second call and the API has no
reset.

The geometry half can be reused without the GPU:

```dart
final batch = SliceQuadBatch(atlas)
  ..addStack(car, position: const ui.Offset(120, 200), yaw: 0.4);
// batch.vertices: vertexCount * kSpriteStackVertexFloats floats (24)
// (r, g, b, a, x, y, u, v, depth, cut, shift, artX,
//  uvGradient[4], uvBounds[4], artGrid[4])
```

## Scene

A core `SpriteStackScene` paints on the GPU through the same renderer:

```dart
final scene = SpriteStackScene(
  camera: SpriteStackCamera.orbit(yaw: 0.6, pitch: 0.55, distance: 900),
  zoom: 1.5,
  objects: [
    SpriteStackSceneObject(stack: car, position: SpriteStackPoint(0, 0, 0)),
    SpriteStackSceneObject(stack: tree, position: SpriteStackPoint(90, 40, 0)),
  ],
);

final image = renderer.renderScene(
  scene: scene,
  width: 640,
  height: 360,
  clearColor: const ui.Color(0xFF1B2430),
);
print(renderer.lastSceneStats); // drawn, culled, behind, slices, LOD saving
```

`GpuSceneBatch` is the headless half: it projects `scene.objects` with
`scene.projectObject` (the core scene's own math), applies the scene's
thresholds (`minimumProjectedPixels`, `sliceLod`, `sliceLodPixels`,
`object.sliceStep`), sorts back to front by camera depth and hands each prop a
depth band. It returns the frame's stats and can be unit tested without a GPU.

Properties are anchored on their footprint centre
(`SpriteStackAnchor.footprintCentre`), like the CPU scene, and
`scene.objectAt(screen, size)` picks them because the projection is shared.

### Picking and dragging

The package has no gesture layer — that is ordinary Flutter around the frame —
but the scene's picking maths works on the GPU path because `renderScene`
projects with the same camera:

| you want | call |
| --- | --- |
| the prop under a pointer | `scene.objectAt(screen, size, padding: 2)` |
| the ground point under a pointer | `scene.groundPointAt(screen, size)` |
| where a prop is drawn (for a ring/overlay) | `scene.projectObject(object, size).bounds` |
| a ground cell as a quad (drop target) | `scene.projectPoint(...)` on its four corners |
| to keep a prop off another one | `scene.blocks(position, radius:, ignore:)` or your own grid |

`screen` is in **render-target pixels** — the `width` / `height` given to
`renderScene` — so scale the pointer by `targetSide / boxSide` when the frame
is stretched by `SpriteStackGpuFrame`. `objectAt` picks by the projected
bounds (transparent corners count), returns the nearest prop when two overlap,
and knows nothing about the renderer's culling: filter with
`scene.projectObject(object, size) != null` and your own visibility rule if the
scene culls pixels.

The example's **Place** mode is a working version of it: a 5×3 snap grid, a
prop picked with `objectAt`, dragged through `groundPointAt` → `position` →
`renderScene`, a cell ring projected with `projectPoint`, and a drop rejected
when the cell is occupied. The grid rules live in
`example/lib/place_board.dart` and are unit-tested headless.

The backdrop rides the same pass: `sky` (a two-stop gradient anchored to the
horizon, plus the colour below it), `background` when there is no sky, and
`ground` (cells and grid lines, clipped at the near plane and to the
viewport exactly like the core scene, using
`SpriteStackScene.projectPoint`). The counters land in
`renderer.lastSceneStats.groundCells` / `groundLines` / `sky`.

The outline is a second batch and a second pipeline in that same pass: every
drawn slice of a prop that wants one is written four more times (shifted by
`projection.scale` pixels in ±x and ±y) with the prop's `outlineColor`, in a
depth slot reserved under the body slices — so ink covers the props behind,
is covered by its own art, and the counters show up as
`renderer.lastSceneStats.outlined` / `inkQuads`.

The perspective ground texture (`SpriteStackGroundTextureMode.perspective`) is
drawn the way the core scene draws it: instead of cells, `GpuBackdropBatch`
builds a screen-space mesh of 48-pixel quads whose corners were ray-cast onto
the plane, each carrying the world coordinate of the point under it as its
texture coordinate (`GroundQuadBatch`, `kGpuGroundTextureDepth`). The texture
samples a GPU texture uploaded once with `await renderer.prepareGroundTexture(image)`
— without that upload `renderScene` throws, because a frame without its pixels
is a bug in the call order — and the quad count lands in
`renderer.lastSceneStats.groundTextured`. The floor's flat `fill` still sits
under the mesh, while `GpuGroundPatch`es and the grid lines stay above it. The
texture's `repeat` and `filterQuality` drive the sampler (`true` → repeat, else
a decal that discards outside the tile); there are no mipmaps in the upload, so
`FilterQuality.medium` is bilinear here.

```dart
final texture = SpriteStackGroundTexture.image(grassImage, tileSize: 64);
await renderer.prepareGroundTexture(grassImage); // once, when loading
scene.ground = SpriteStackGround(
  extent: 700,
  step: 0,
  cellSize: 64,
  fill: const Color(0xFF3B6A30),
  texture: texture,
  textureMode: SpriteStackGroundTextureMode.perspective,
);
```

## Groups

A `SpriteStackGroup` — a parent stack plus children with their own `offset`,
`elevation`, `yaw`, `scale` and `frame` — draws as one strip through the flat
path. Pack the group into the footprint atlas as well so its shadow is the
union of the casters:

```dart
final car = SpriteStackGroup(
  chassis,
  sockets: const {'wheelFL': SpriteStackSocket(offset: ui.Offset(-12, 18.5))},
  children: [
    SpriteStackChild(stack: wheelLeft, socket: 'wheelFL'),
    SpriteStackChild(stack: wheelRight, offset: const ui.Offset(12, 18.5)),
  ],
);
// Every stack of the group must be in the slice atlas; the group itself goes
// into the footprint atlas for its union shadow mask.
final atlas = await SpriteStackAtlas.pack([chassis, wheelLeft, wheelRight]);
final footprints = SpriteStackFootprintAtlas.pack(
  [chassis, wheelLeft, wheelRight],
  groups: [car],
);

car.child('wheelFL')?.yaw = steer; // steer a part, as in the core group

final image = renderer.render(
  width: 256,
  height: 256,
  draws: [GpuSpriteStackDraw(group: car, position: const ui.Offset(128, 220))],
);
```

`GpuSpriteStackDraw(group: ...)` uses `addGroup` / `addGroupInk` /
`addGroupFootprint`. For the headless path the same three calls exist on
`SliceQuadBatch`, with the same arguments as `addStack` / `addInk` /
`addFootprint` plus the group.

## Particles

A core `SpriteStackParticleSystem` set on `scene.particles` is drawn by
`renderScene` too — nothing extra to wire:

```dart
final sparks = SpriteStackParticleSystem(
  capacity: 256,
  gravity: const SpriteStackPoint(0, 0, -30),
  drag: 0.8,
);
scene.particles = sparks;

// Emit in your tick, then let the scene advance the pool with everything else.
sparks.emit(
  position: SpriteStackPoint(hero.x, hero.y, 2),
  count: 6, velocity: const SpriteStackPoint(0, 0, 20), scatter: 30,
  spread: 0.8, size: 2, endSize: 1,
  color: const Color(0xFFFFE08A), endColor: const Color(0xFFE0561F),
  life: 0.7, fadeOut: 0.6,
);
scene.update(dt);
```

The projection, the culling and the depth placement are the core painter's:

- **Pixel particles** become one solid quad each in a stream the renderer draws
  after the bodies. They are translucent, so they cannot ride the body stream
  (a prop drawn after one would be depth-rejected instead of showing through
  it); drawn last, the depth buffer alone hides the ones a prop stands in front
  of. One quad per particle — 500 sparks are 500 quads in one draw.
- **Stack particles** (`emit(stack: ..., frame: ...)`) are tiny props: their
  quads go into the body stream, in depth order between the props they sit
  between, with the camera's yaw plus the particle's spin and its fade-out as
  the core's slice dissolve (`SliceCut`) — no alpha fade, the pixel grid
  survives.
- Both kinds get a depth band just under the prop they are behind, so smoke
  behind a house is occluded by it, and `lastSceneStats.particles` counts them.

Caveat: the two kinds live in different pipelines, so they do not interleave
*with each other* — a pixel particle always blends over a stack particle at the
same depth. Props are unaffected.

## Animation

Multi-frame animation needs no GPU code of its own: `SpriteStackAtlas.pack`
packs every frame of every strip, the scene passes `object.frame` (advanced by
`scene.update(dt)` from `object.animation`), and the flat path takes
`GpuSpriteStackDraw.frame`.

A character with several clips — the core's `SpriteStackAnimator`, idle / run /
attack — works the same way. In a scene the animator is the prop's `animation`,
`scene.update(dt)` swaps `object.stack` to the active clip's strip and copies
`object.frame`; on the flat path you read `hero.stack` and `hero.frame`:

```dart
final rotor = SpriteStackAnimator({
  'idle': SpriteStackClip(heli, frameDuration: 0.26),
  'full': SpriteStackClip(heli, frameDuration: 0.055),
});

final helicopter = SpriteStackSceneObject(
  stack: heli,
  position: SpriteStackPoint(0, -20, 32),
  animation: rotor,
);
// Each tick: scene.update(dt) steps the clip and copies rotor.frame.
```

When the choice between clips is a decision rather than a line of code, the
core's **`SpriteStackStateMachine`** sits on top of the animator: declare the
states and the transitions between them, set parameters (`setParameter`) or
fire one-shot triggers (`trigger`), and let `scene.update(dt)` do the rest —
the machine is a `SpriteStackFramePlayer`, so it is assigned to `animation`
like the animator itself. The Village hero is driven this way
(`villageHeroMachine`: `idle` → `run` when `moving` is true, back when it is
false).

## Example

`example/` is an interactive demo on a 256×256 target. It loads the robot, the
house, the tree and the car from the core example (`assets/*_stack.png`), plus
the chassis and the two front tyres of the `group car`, and packs them into one
atlas with `SpriteStackAtlas.pack` (plus the footprint masks for the shadows).

The platform runners are **not checked in** — generate the ones you need once,
then run on a device (an emulator works too, as long as Impeller is on):

```sh
cd example
flutter create --platforms=macos,ios,android,linux .
flutter pub get
flutter run -d linux --profile --enable-impeller --enable-flutter-gpu
```

On the picture: **drag to turn or orbit, pinch to scale or zoom**; the app bar
has reset-view and play/pause, and a segmented button switches between six
modes (plus a **Village — full screen** button that opens the town page
described below):

- **Sprites** — the house, the robot and the tree on a flat background, with
  sliders for pitch, scale, slice spacing, `sliceStep` and `roll`. A `group
  car` chip swaps the robot for a `SpriteStackGroup` (the F1 chassis from the
  core example plus its two front tyres as children on sockets) and adds a
  `steer` slider for the wheels' own `yaw`.
- **Scene** — a diorama (houses at the back, trees in the middle, robots in
  front) with a helicopter hovering over it, on a checker floor under a
  gradient sky, with the outline and shadow switches, a `cutout` switch that
  follows the middle robot with a `SpriteStackSceneCutout`, a `roof` slider
  that drives a `SliceCut` over the houses, trees swaying with a `StackMotion`,
  and the frame stats. The helicopter is the core's `SpriteStackAnimator`: its
  sheet (`assets/helicopter_stack.png`, eight frames of one rotor quarter-turn)
  is played through two clips on the same strip, `idle` and `full`, and the
  `rotor` chip switches between them — `scene.update(dt)` steps the clip and
  the GPU draws `object.frame`. A hero from the core example's frame atlas
  (`assets/hero_frames.png`) runs along the front of the diorama with the two
  clips taken as frame ranges of one stack — `idle` on frames 0–3 and `run` on
  frames 4–11 — and a `hero: idle/run` chip switches it; it turns at the ends
  of its line and faces the camera when stopped.
  The masks come from a `SpriteStackFootprintAtlas` built next to the slice
  atlas, so the shadows are the core's footprint (union of every slice).
- **Drive** — a residential block you drive around: streets, sidewalks and
  lawns painted as ground patches (`GpuGroundPatch`), a house per block,
  trees in the corners
  and the car from the core example, with a chase camera
  (`SpriteStackFollowCamera`), a cutout that follows the car, and a bump
  against the houses and trees. Arrows / WASD on a keyboard, or the four hold
  buttons on screen.
- **Place** — the picking and drag-to-move recipe: a 5×3 snap grid on a tile
  floor (one ground cell per tile), trees, robots and small houses to arrange,
  and a row of fixed houses behind them. **Tap** a prop to select it, **drag**
  it to move it: the drop cell is projected with `scene.projectPoint` and turns
  green when free or red when another prop holds it (then the prop stays where
  it was), and dragging empty floor or pinching orbits and zooms the camera.
  The grid rules are `PlaceBoard` (`example/lib/place_board.dart`), tested
  headless by `example/test/place_board_test.dart`.
- **Field** — the perspective grass floor: a tileable 64×64 grass texture
  (`assets/grass_tile.png`) under the scene, one tile per 64 world units, over
  a sky whose horizon is on screen. The hero runs through it and a scatter of
  grass tufts (`assets/tuft_stack.png`, an eight-slice sprite stack) sways with
  `StackMotion`, each tuft's `phase` taken from its world position so the sway
  reads as a wind wave. The image is uploaded once with
  `renderer.prepareGroundTexture` before the first frame. Both assets come
  from `example/sprites/field/make_field.py`.
- **Village (full screen)** — a flat 510 × 510 diorama of a little town, opened
  from the home page and filling the whole window (its own route, loader,
  renderer and controls): five houses around a cobbled plaza and a cottage
  across the river, a river with two stone bridges, dirt roads, crop fields and
  scattered trees, rocks and grass tufts. The floor is painted as ground
  patches (`GpuGroundPatch`), the props are the example's sprite stacks
  (houses, trees, the boulder cluster `rock_stack.png` and the tufts) swaying
  with `StackMotion`, and the hero from the core example walks around it:
  arrows / WASD or the four hold buttons, with its own `idle` / `run` animator.
  A chip toggles the camera between `whole town` (the overview that fits the
  whole diorama) and `follow hero` (the `SpriteStackFollowCamera` chase
  camera, where up / down walk and left / right turn, as the car is driven in
  Drive). In the overview a horizontal drag turns the town: only the sideways
  axis is listened to (`villageDraggedYaw`), and the framing is refitted for
  each step, so the diorama keeps filling the window while it rotates; two
  fingers pinch to zoom (`villagePinchFactor`, 0.8×–4× of the fitted zoom),
  zooming into the point between the fingers (`villageTargetOnto`) instead of
  the middle of the town. The follow camera ignores both gestures because its
  yaw belongs to the hero. The overview framing is the core's
  `SpriteStackScene.fitCamera`: it pulls the camera far enough back
  (`400 × the bounds radius`) that the projection reads as the parallel,
  isometric one the town is laid out for. That matters because the core scales a
  prop by `zoom * distance / depth` and takes each prop's elevation from the
  eye, so a close camera gave the near houses a bigger scale and a steeper roof
  than the far ones — and, with the chase camera travelling, changing shapes as
  the hero walked past. The chase camera keeps its own far distance (60000) for
  the same reason. The render target
  follows the window's shape
  (`villageTargetSize`: shorter side 256 target pixels, longer side up to 512)
  and `fitVillageOverview` solves the zoom and pan for that size, so the same
  town frames a square, a portrait phone or a landscape window without
  stretching a pixel. Houses, trunks, rocks and the water are solids (the
  bridges are not), so the hero bumps into them and crosses the river on the
  bridges. The layout, walker and framing live in `example/lib/village.dart`
  and `example/lib/village_page.dart`, checked headlessly by
  `example/test/village_test.dart`; the boulder strip is generated by
  `example/sprites/rock/make_volume.py` in the core example.
  A **day clock** runs the sun around the town: `scene.shadowOffset` is set
  each tick from `villageShadowOffset(day)` (longest shadows at midnight, short
  at noon, sweeping side to side at dawn and dusk — the core's offset is an
  art-pixel translation of the footprint mask) and the page lays
  `villageLightTint(day)` over the finished frame, warm at dawn and dusk and
  cool at night. The tint is a widget over the `SpriteStackGpuFrame`; the
  renderer only sees the offset. One day takes `kVillageDaySeconds` (90 s).
- **Stress** — a crowd of 250–5000 props on an orbit camera, with chips for the
  outline pass, the shadow, the slice LOD and culling, and the frame counters:
  props drawn,
  culled, behind the camera and too small, slices drawn/total, ink quads, and
  the Dart time of the `renderScene` call (projection + vertex stream + submit;
  the GPU's own time is not visible from Dart). Turning the LOD and the culling
  off with a few thousand props is deliberately slow — it shows where the CPU
  half of the renderer hits its limit. The **bench** chip runs every preset for
  130 frames (10 warm-up + 120 timed) with a still camera straight through
  `renderScene` and prints one line per preset — mean `ms/frame`,
  p50/p95/p99 and the counters — so two builds can be compared without reading
  a live fps counter. No ticker, no `setState`, no compositing: the number is
  the renderer, not this example's UI.

`flutter test` inside the package only runs the geometry half (the
`SliceQuadBatch` / `GpuSceneBatch` / `GpuBackdropBatch` vertex streams and the
shader-source guard): native headless tests have no Impeller context. The browser
smoke app in the example exercises the actual WebGL2 renderer:

```sh
cd example
flutter run -d chrome -t lib/web_renderer_smoke.dart
```

It checks exact RGBA pixels, transparent cutouts, depth, target resizing,
retention of a previous snapshot, and scene rendering. A successful run prints
`GPU_SMOKE_OK`. A real browser app ensures the asset hook runs for the web target.
For headless validation (as in CI), with Python 3 and Chrome installed:

```sh
flutter build web --release --no-web-resources-cdn --target lib/web_renderer_smoke.dart --output=build/web_smoke
python3 tool/check_web_smoke.py build/web_smoke
```

Set `CHROME_EXECUTABLE` if Chrome or Chromium is not on your PATH.
The default check forces SwiftShader. For a desktop GPU check, substitute
a substring of your expected adapter name for Radeon:

```sh
python3 tool/check_web_smoke.py build/web_smoke --hardware Radeon
```

This opens Chrome with a temporary profile, checks the WebGL2 renderer
before loading Flutter and requires the same pixel assertions in all three
pixel art modes. A masked or unexpected renderer fails the check.

Pass `--dart-define=RUN_GPU_BENCH=true` to the example build or run command
to run Stress once on startup. Each preset logs the mean and nearest-rank
p50/p95/p99 wall times for 120 synchronous render calls after 10 warm-ups.
These timings exclude Flutter composition and may include GPU back-pressure.

## Troubleshooting

| what you see | what it means |
| --- | --- |
| `The GPU renderer failed to start:` + `Failed to append draw` / `Could not link pipeline program: Failed to compile fragment shader` | the shader bundle did not compile into the device's shader dialect — on a GLES device that is almost always GLSL ES 1.00 (no array constructors, no bitwise operators) in a shader. `test/shader_source_test.dart` guards the sources on CI. Also check the Impeller switch above. |
| the app fails to load the shader bundle (`...shaderbundle`) | the build hook did not run: use Flutter 3.47.6+ with asset hooks enabled, `flutter clean && flutter pub get`, then rebuild. |
| `flutter test` fails to initialize the renderer | expected for native VM tests: they have no Impeller context. Test geometry there, and use the browser smoke app or a native device for GPU rendering. |

## Not aligned with the core yet

Groups are drawn in both paths: the flat path (`render(draws: [...])` and
`SliceQuadBatch.addGroup`) and the scene path (`addGroup`, `addGroupInk`,
`addGroupFootprint`). The slice LOD (`sliceStep`) works in both modes, and so
do the outline, the ground shadow (it needs a `SpriteStackFootprintAtlas`),
`StackMotion`, `SliceCut`, `roll` and the cutout window. In scene mode the
perspective ground texture landed too (see above, `Field` mode in the example).
Particles (`scene.particles`, both pixel and stack kinds) are drawn in scene
mode too — see [Particles](#particles). See the [roadmap](ROADMAP.md) for pending device checks and later work.
