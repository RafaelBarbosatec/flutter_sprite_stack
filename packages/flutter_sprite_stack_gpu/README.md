# flutter_sprite_stack_gpu

A [Flutter GPU](https://github.com/flutter/flutter/blob/main/docs/engine/impeller/Flutter-GPU.md) (`flutter_gpu`)
renderer for [`flutter_sprite_stack`](https://github.com/RafaelBarbosatec/flutter_sprite_stack).
It lives in the `packages/` folder of the core repository and depends on the
published core (`^0.11.0`).

The core package rasterises every slice on the CPU, pixel by pixel — perfect for a
handful of props and for the web, but O(props × pixels × slices) in Dart per
frame. This package is the other half of the split described in
[the strategy doc](../../docs/strategy/core-and-gpu.md): the 3D scene and the
many-props path.

> **Status: 0.8.1 — groups, on the published core (`^0.11.0`).** `flutter_gpu` is an early preview (Impeller
> only, no web, unstable API), so this package is 0.x too. The CPU geometry half
> is unit tested headless; the GPU half compiles against the Flutter 3.47+
> `flutter_gpu` API but has **not been measured on a device in CI** — run it on
> a device and tell us what the frame time looks like.

## What it does

- **One atlas texture** for the whole set (`SpriteStackAtlas.pack` from the core).
- **One vertex buffer, one draw call for the props** per frame: every drawn
  cross-section of every stack becomes a screen-space quad (`x, y, u, v,
  depth`). The scene backdrop (sky + ground) is one more buffer and one more
  draw (`x, y, depth, r, g, b, a`) in the same pass.
- **Depth instead of sorting**: each slice's depth comes from its lift, and
  each stack gets a depth band from the painter order, so a chassis and its
  steering wheels or two neighbouring props occlude each other at slice
  granularity — no per-pixel loop in Dart.
- **Nearest sampling**: the fragment shader discards transparent texels, the
  sampler uses nearest filtering, so slices stay crisp.
- **Core scenes on the GPU**: `renderScene` takes a `SpriteStackScene` and
  paints its props with the scene's own camera, projection, culling and slice
  LOD — same numbers the CPU scene would use, so a scene looks the same in both
  renderers and picking keeps working through `SpriteStackScene.objectAt`.
- **Outline**: `object.outline` / `scene.drawOutlines` / `outlineColor` /
  `outlineMinimumPixels` work like the core scene's. The ring is the core
  rasteriser's four-connected one: every slice is emitted four more times,
  shifted one art pixel along the screen axes and painted in ink under the
  body, in a pass of its own.
- **Scene backdrop**: the scene's `sky` gradient (or flat `background`) and its
  `ground` grid — painted cells from `colorAt` / mosaic `texture` / `checker`
  / `fill`, the depth `fadeColor`, `followCamera`, and the grid `step` lines —
  are emitted by `GpuBackdropBatch` into a `SolidQuadBatch` (flat-coloured
  quads, second pipeline) and painted in the same render pass, under every
  prop.
- **Ground patches**: `renderScene(ground: [...])` paints extra floor
  rectangles (a `GpuGroundPatch` is a world `Rect` + flat colour) over the
  cells and under the grid lines, in list order. Cheaper than cells for a
  large area: a neighbourhood of streets is a few dozen quads at any camera
  distance, where a cell grid would need tens of thousands of tiny cells.
- **Ground shadow**: the stack's footprint (the union of every slice's alpha)
  as one flat, masked quad under the prop, offset (+2, +3) art pixels from the
  ground slice centre like the core rasteriser. `scene.drawShadows`,
  `object.shadow`, `object.shadowColor` and `scene.shadowMinimumPixels` work
  like the core scene's; the masks come from
  `SpriteStackFootprintAtlas.pack([...])` (one RGBA texture, coverage in the
  alpha channel, which the ink pipeline already reads).
- **Outline and shadow in the flat path too**: `GpuSpriteStackDraw.outline` /
  `outlineColor` and `shadow` / `shadowColor` (both on by default, like
  `SpriteStack.render`) apply to `render()` as well as to `renderScene`.
- **`SpriteStackGpuFrame` widget**: paints the frame a renderer returns with
  nearest filtering (no bilinear blur on the stepped silhouette) and owns the
  `ui.Image`: the frame it replaces is disposed after the frame that painted
  it, the last one when it unmounts. Every app needs that swap/free dance; it
  lives in the package instead of in the example.
- **Cutout window**: `scene.cutout` (`SpriteStackSceneCutout`) works like the
  core scene's — a prop nearer than the subject whose projected bounds touch the
  window is flagged in its vertices, and the slice and ink shaders punch the
  disc (mode `hole`, with `feather`) or fade the prop (mode `fade`) out of the
  body, the outline and the shadow. The pixels discarded by the punch show what
  the painter already drew behind the prop, which is exactly what the CPU's
  `saveLayer` + `dstOut` leaves visible.
- **Per-prop draw effects**, on both paths: `StackMotion` (the sway / lean that
  bends a tall stack slice by slice, with the same quadratic falloff and the
  same rounded art-pixel offset as the CPU), `SliceCut` (a cutaway roof: the
  slices above the cut are skipped and the boundary slice is dissolved on a
  4×4 Bayer dither in the body shader — its visibility travels in the tint's
  alpha), and `roll` / `rollPivot` (a screen-space tilt of the finished sprite
  about a pivot up the body, applied to the body, the ink and the shadow
  together).
- **Groups** (`SpriteStackGroup`): a parent stack plus children with their own
  `offset`, `elevation`, `yaw`, `scale` and `frame` — a chassis with steering
  wheels, a turret, a rotor. `SliceQuadBatch.addGroup` merges every child's
  slices into the parent's height order and depth band (the core's
  `renderComposite`: ties keep the parent first, then the children in list
  order), `addGroupInk` draws one outline around the union, and
  `addGroupFootprint` draws one shadow quad from a union mask the footprint
  atlas packs for the group (`SpriteStackFootprintAtlas.pack([...], groups:
  [...])`) — no darker overlap between the casters. On the flat path, pass
  `GpuSpriteStackDraw(group: car, ...)` instead of `stack:`; `SliceCut`,
  `StackMotion`, `sliceStep` and `frame` apply to the parent only, as in the
  core group. The scene path has no groups (a core `SpriteStackSceneObject`
  takes one stack), so groups draw through `render(draws: [...])` and
  `SliceQuadBatch`.

## Usage

```dart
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

The geometry half can be reused without the GPU:

```dart
final batch = SliceQuadBatch(atlas)
  ..addStack(car, position: const ui.Offset(120, 200), yaw: 0.4);
// batch.vertices: vertexCount * 10 floats (r, g, b, a, x, y, u, v, depth, cut)
```

### Groups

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

### Scene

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

Not drawn yet in scene mode: the perspective ground texture
(`SpriteStackGroundTextureMode.perspective`) — cells still take the texture's
mosaic colours. The CPU scene remains the reference for that pass.

## Requirements

- Flutter **3.47+** (`flutter_gpu` as an SDK package, current async API) with Impeller
  enabled — Android, iOS, macOS, Windows or Linux; **not web**.
- Shaders are compiled by a native-assets build hook
  (`hook/build.dart` + `flutter_gpu_shaders`), producing
  `build/shaderbundles/sprite_stack.shaderbundle`, listed under `flutter.assets`.
- Shader sources must stay **GLSL ES 1.00-friendly**: on a GLES device
  Impeller recompiles the bundle to GLSL ES 1.00 at runtime, which has no array
  constructors and no bitwise operators (`const int[16] = int[16](…)` compiles
  fine for the host and for Metal, but kills the pipeline on GLES with
  `Failed to append draw`). `test/shader_source_test.dart` guards this.

## Example

`example/` is an interactive demo on a 256×256 target. It loads four stacks —
robot (`assets/robot_stack.png`), house (`assets/house_stack.png`), tree
(`assets/tree_stack.png`) and the car from the core example
(`assets/car_stack.png`) — and packs them into one atlas with
`SpriteStackAtlas.pack` (plus the footprint masks for the shadows). On the
picture: **drag to turn or orbit, pinch to scale or zoom**; the app bar has
reset-view and play/pause, and a segmented button switches between four modes:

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
  the GPU draws `object.frame`.
  The masks come from a `SpriteStackFootprintAtlas` built next to the slice
  atlas, so the shadows are the core's footprint (union of every slice).
- **Drive** — a residential block you drive around: streets, sidewalks and
  lawns painted as ground patches (`GpuGroundPatch`), a house per block,
  trees in the corners
  and the car from the core example, with a chase camera
  (`SpriteStackFollowCamera`), a cutout that follows the car, and a bump
  against the houses and trees. Arrows / WASD on a keyboard, or the four hold
  buttons on screen.
- **Stress** — a crowd of 250–5000 props on an orbit camera, with chips for the
  outline pass, the shadow, the slice LOD and culling, and the frame counters:
  props drawn,
  culled, behind the camera and too small, slices drawn/total, ink quads, and
  the Dart time of the `renderScene` call (projection + vertex stream + submit;
  the GPU's own time is not visible from Dart). Turning the LOD and the culling
  off with a few thousand props is deliberately slow — it shows where the CPU
  half of the renderer hits its limit.

The platform runners are not checked in; generate the ones you need once and
run on a device:

```sh
cd example
flutter create --platforms=macos,ios,android .
flutter run -d macos   # or an iOS/Android device
```

## Not aligned with the core yet

Groups are drawn by the flat path (`render(draws: [...])` and
`SliceQuadBatch.addGroup`); the scene path has none because a core
`SpriteStackSceneObject` takes a single stack (note its `stack` is mutable since
the core animator landed, but the scene still draws one strip per prop at a
time). Multi-frame animation works on both paths: `SpriteStackAtlas.pack` packs
every frame, `renderScene` passes `object.frame` (advanced by `scene.update(dt)`
from `object.animation`) and the flat path takes `GpuSpriteStackDraw.frame`. A
character with several clips — the core's `SpriteStackAnimator`, idle / run /
attack — needs no GPU code either: in a scene `scene.update(dt)` swaps
`object.stack` to the active clip's strip and the renderer reads it, and on the
flat path you pass `hero.stack` and `hero.frame`. The slice LOD (`sliceStep`)
works in both modes, and so do the outline, the ground shadow (it needs a
`SpriteStackFootprintAtlas`), `StackMotion`, `SliceCut`, `roll` and the cutout
window. In scene mode the perspective ground texture is still missing too.
That pass is the next milestone, together with a device benchmark of the stress
scene.
