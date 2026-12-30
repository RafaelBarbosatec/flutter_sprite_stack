---
name: flutter-sprite-stack-gpu-runtime
description: Use flutter_sprite_stack_gpu in Flutter — set up SpriteStackGpuRenderer, pack the slice atlas and footprint masks, draw the flat path or a core SpriteStackScene on Flutter GPU, show frames with SpriteStackGpuFrame, draw groups, animate with the core SpriteStackAnimator, cutouts, ground patches, outlines, shadows and slice LOD, and diagnose camera stutter, flicker during drag or pinch, and backend failures (Impeller, GLES shaders).
license: MIT
metadata:
  package: flutter_sprite_stack_gpu
  version: "0.20.0"
---

# Sprite-stack GPU runtime

`flutter_sprite_stack_gpu` draws sprite stacks with **Scene Core**: every
cross-section is a textured quad in one vertex buffer, occluded by depth
instead of a Dart raster loop. It renders the core's `SpriteStackScene` as it
is (same camera, projection, culling, LOD and picking) and adds a flat path and
a scene path.

It uses native Impeller or WebGL2 in supported browsers. WebGPU is outside the initial validation scope.

## Requirements — check these before writing code

| Requirement | Detail |
| --- | --- |
| Flutter **3.47.6+** (stable) | Scene Core and the Flutter Scene host are package dependencies. |
| **Native** | Enable Impeller and Flutter GPU. |
| **Web** | Use a WebGL2-capable browser. No Impeller switch is needed. |
| **Shaders** | The build hook generates target-specific bundles. |

Instancing, persistent geometry and tighter effect bounds are enabled by
default. Use `--dart-define=SPRITE_STACK_INSTANCING=false` for the expanded path.

If the app disables Impeller (`--no-enable-impeller`, `EnableImpeller=false` in
`AndroidManifest.xml`, `FLTEnableImpeller=false` in `Info.plist`), the renderer
throws on startup. Force it while debugging with `flutter run --enable-impeller --enable-flutter-gpu`.

Native VM `flutter test` has no Impeller context. The
CPU half (`SliceQuadBatch`, `GpuSceneBatch`, `GpuBackdropBatch`) is testable
headless — test geometry there, and GPU rendering in a browser or on a device.

## Interactive rendering

**Use one ticker per interactive view and submit at most once per display
frame.** Route both `render` and `renderScene` through that tick. Drag, pinch,
buttons, resize and editor callbacks update state and mark the view dirty.
Accumulate every input delta. One tick consumes the latest state after
simulation and camera updates. Skip clean frames and keep the previous image.

For camera controls, pause handling or an async backend wrapper, follow
[the ticker recipe](references/recipes.md#1-a-ticker-driven-widget-that-owns-everything).
A busy flag alone can allow multiple sequential submissions within one vsync.

## Golden path

```dart
import 'dart:ui' as ui;
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';

// 1. Load the stacks (core) — every strip that will ever be drawn.
final house = await SpriteStack.load('assets/house_stack.png', sliceCount: 29);
final tree  = await SpriteStack.load('assets/tree_stack.png',  sliceCount: 43);
final car   = await SpriteStack.load('assets/car_stack.png',   sliceCount: 15);

// 2. Pack the atlas (all stacks, frames included) and the shadow masks.
final atlas = await SpriteStackAtlas.pack([house, tree, car]);
final footprints = SpriteStackFootprintAtlas.pack([house, tree, car]);

// 3. Build the renderer once and initialise it once.
final renderer = SpriteStackGpuRenderer(atlas: atlas, footprints: footprints);
await renderer.initialize(); // async: loads the shader bundle and uploads textures

// 4. In the ticker, submit the latest state once to a small target.
final image = renderer.renderScene(
  scene: scene,
  width: 256,               // target px = art px: 1:1, no blur
  height: 256,
  clearColor: const ui.Color(0xFF1B2430),
);

// 5. Show it. SpriteStackGpuFrame paints with nearest filtering and owns the
//    ui.Image (disposes the previous frame after it is painted, the last on
//    unmount).
SpriteStackGpuFrame(image: image);
```

State machine that most bugs come from:

- **Create the renderer, atlas and stacks once** (in `State.initState`), not in
  `build`/`paint`. Dispose them in `State.dispose`.
- **`initialize()` exactly once** (await it; calling it again returns the same
  future). `render`/`renderScene` **throw** if called before it resolves —
  start the ticker after the await. Keep rendering out of `build` and `paint`.
- **Every frame is a new `ui.Image`.** Hand it to `SpriteStackGpuFrame` and drop
  your reference, or dispose the old one yourself after it was painted.

## Pick the path

| Situation | Use |
| --- | --- |
| 2D prop list, custom paint order, no world camera | `renderer.render(draws: [GpuSpriteStackDraw(...)])` |
| camera, sky, ground grid, culling, LOD, picking — the core's scene model | `renderer.renderScene(scene: SpriteStackScene(...))` |
| very many props | scene path + `sliceLod`, `minimumProjectedPixels`, `sliceStep` |
| geometry only / headless tests / own submission | `SliceQuadBatch`, `GpuSceneBatch`, `GpuBackdropBatch` + `SolidQuadBatch` |
| multi-part prop (chassis + steering wheels) | `SpriteStackSceneObject(stack: parent, group: group)` in `renderScene`, or `GpuSpriteStackDraw(group: ...)` on the flat path |
| flat floor without a cell grid (streets, lawns) | `renderScene(ground: [GpuGroundPatch(rect:, color:)])` |
| a textured floor (grass, asphalt, tiled map) | `ground.texture` + `textureMode: perspective`, then `await renderer.prepareGroundTexture(image)` once before the first frame |
| cut-away around the player | `scene.cutout = SpriteStackSceneCutout(subject:, radius:, feather:)` |
| see stats per frame | `renderer.lastSceneStats` |

## Rules that prevent most bugs

1. **Render small.** One target pixel is one art pixel: render at 128–512 px and
   upscale with `SpriteStackGpuFrame` (nearest). Rendering at device resolution
   blurs the stepped silhouette and wastes fill rate.
2. **All stacks in the atlas.** Every `SpriteStack` you draw — every frame of
   every animation, every child of a `SpriteStackGroup`, `SpriteStackAnimator`
   clips — must be in the list passed to `SpriteStackAtlas.pack`. The renderer
   throws `ArgumentError` for a stack that is not packed.
3. **Shadows need the footprint atlas.** Pass `footprints:` to the renderer and
   include every stack (`SpriteStackFootprintAtlas.pack(stacks)`) — for groups
   pass `groups: [car]` too and the group will get one union mask. Without the
   footprint atlas there is no shadow at all (not even from `shadow: true`).
4. **`scene.update(dt)` owns time.** Call it once per tick before
   `renderScene`: it advances `StackMotion` sway and every `object.animation`
   (copying `object.frame` / `object.stack`). If you also advance
   `object.time` by hand, motion runs at double speed. Do not call it for an
   object whose `time`/`frame` you drive yourself.
5. **`GpuSpriteStackDraw` takes the same knobs as the core render**: `yaw`,
   `pitch`, `scale`, `spacing`, `sliceStep`, `frame`, `roll`, `rollPivot`,
   `motion` + `time`, `cut`, `outline`/`outlineColor`, `shadow`/`shadowColor`,
   plus `depth` (painter slot, higher = nearer). The scene applies these per
   object from the core `SpriteStackSceneObject` fields.
6. **Depth is a band per prop**: the scene sorts props back to front by camera
   depth and gives each one a depth band (bodies + ink slot + shadow slot), so
   you do not sort anything. In `render`, `draws` order only breaks depth ties.
   Particles ride the same order: the pool is projected and placed between the
   props by `addScene`.
7. **The frame is yours to show, not to mutate.** Do not draw on the returned
   `ui.Image`; it is a one-frame snapshot.
8. **Cutout is geometric**: `SpriteStackSceneCutout` cuts props **nearer than
   the subject** whose projected bounds touch the window; the subject itself is
   never cut. Radius is in target pixels — scale it with the zoom you use.

## Features available on both paths

`yaw`/`pitch`/`scale`/`spacing`, `sliceStep` / scene `sliceLod` +
`sliceLodPixels`, culling (`minimumProjectedPixels`), 1 px outline (a second
pipeline, one quad per slice drawn four times — a shift direction per draw —
so `inkQuads` is one per drawn slice), ground shadow from the footprint
atlas, `StackMotion`, `SliceCut`, `roll` / `rollPivot`, the cutout window.

Groups (`SpriteStackGroup`) draw on both paths: a scene prop carries the group
in `SpriteStackSceneObject(group: ...)` with its parent in `stack` (one depth
band, one outline ring, one union shadow, group bounds for culling/picking).

Particles (`SpriteStackParticleSystem` on `scene.particles`) draw in scene mode
too: pixel particles as one solid quad each in a stream after the bodies, stack
particles as tiny props in the body stream with the slice dissolve, both
depth-tested against props. `lastSceneStats.particles` counts them. The two
kinds do not interleave with *each other* (different pipelines).

## Diagnose the failure

| What you see | What it means |
| --- | --- |
| `The GPU renderer failed to start:` + `Failed to append draw` / `Could not link pipeline program: Failed to compile fragment shader` | shader bundle failed to compile for the device dialect — on a GLES device that means GLSL ES 1.00: no array constructors, no bitwise operators. `test/shader_source_test.dart` guards the sources. Also check Impeller is on. |
| `The GPU renderer failed to start:` + missing `...shaderbundle` asset | the build hook did not run — Flutter 3.47.6+ with asset hooks (default on stable); `flutter clean && flutter pub get` and rebuild. |
| `ArgumentError` about a stack not in the atlas | the stack (or a child/frame of it) was not passed to `SpriteStackAtlas.pack`. |
| stutter, flicker or black flashes during rotation or zoom | Count actual submissions per vsync, including calls hidden in wrappers. Check image lifetime and test on the affected device with the default full uploads. `SPRITE_STACK_PARTIAL=true` is experimental. |
| nothing drawn but no error | props behind the camera / outside the canvas (`lastSceneStats.behindCamera`, `.culled`), below `minimumProjectedPixels`, or `clearColor`/sky the same colour. |
| test fails to initialise the renderer | expected headless — there is no Impeller context; test geometry only. |

## Performance (what matters in this renderer)

- Cost per prop ≈ **quads = drawn slices** (plus ×4 for the outline, +1 shadow).
  Slice count is the LOD knob: `sliceStep: n` draws every n-th slice;
  `scene.sliceLod = true` does it automatically from `sliceLodPixels` and the
  prop's projected scale.
- Culling: `minimumProjectedPixels` (default 0.5) drops props smaller than that
  on both axes; props off-canvas or behind the near plane are skipped.
- Atlas size: one `SpriteStackAtlas` texture; keep it ≤ 4096 px a side and
  watch memory (frames × slices × slice area × 4 bytes).
- The Dart-side cost is `renderScene` (projection + vertex stream + submit).
  Measure it with a `Stopwatch` around the call, as `example/` does.

## More

- `references/api.md` — every public class, constructor and field.
- `references/recipes.md` — copy-paste recipes: diorama, follow camera over
  ground patches, groups, animation clips, cutout, stats exploration.
- The `flutter-sprite-stack-gpu-world` skill — architecture and budgets for a
  full game/scenario.
- The `flutter-sprite-stack-gpu-sprites` skill — authoring and validating the
  strips.
