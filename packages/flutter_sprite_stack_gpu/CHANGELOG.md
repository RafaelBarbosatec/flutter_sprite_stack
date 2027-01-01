## 0.21.0 — 2027-01-01

**Translucent scene shadows no longer flicker where they overlap.** Ground
shadows keep their depth test against the floor but stop writing depth, so one
shadow can neither reject another (coplanar quads interpolate depth through
different triangles, and rounding used to clip a corner of the second one) nor
hide a prop standing behind it. Flat `render()` draws keep writing depth, and
with it their explicit depth bands.

- Allow retries after initialization failures. Disposing a renderer now
  invalidates pending initialization and ground texture reads. Concurrent
  requests for the same ground image share one upload.
- Grow the four-target ring one frame at a time after a resize and release
  partially allocated textures if creation or upload fails.
- Reuse depth planes across equivalent projections. Clearing a slice batch
  resets the active scene depth even after an interrupted draw.

## 0.20.0

- **Web support:** render in WebGL2 browsers with the same scene and flat
  drawing APIs used on native platforms. Web frames are snapshots.
- **Migration:** requires Flutter 3.47.6+ and flutter_sprite_stack ^0.22.0.
  Native apps must enable Flutter GPU and Impeller. The diagnostic
  `shaderLibrary` getter now returns Scene Core's `ShaderLibrary`.
  Remove explicit Flutter SDK shader-library annotations or update the type.
- Enable GPU instancing, persistent geometry, shader projection for snapped
  slices and tighter outline and footprint bounds by default. Rebuild with
  `--dart-define=SPRITE_STACK_INSTANCING=false` for the expanded path.
- Resolve scene occlusion using per-slice depth planes. The expanded vertex
  layout now has 28 floats. Reuse unchanged scene geometry, share outline
  masks across disjoint instanced props and recycle stencil IDs in batches.
- Cache outline bounds with retained ranges and reuse depth planes at matching
  heights within a projection. Add continuous zoom, maximum frame time,
  over-budget frame counts and peak upload bytes to the Stress matrix.
- Keep full uploads for changed streams by default. Opt in to experimental
  partial writes with `--dart-define=SPRITE_STACK_PARTIAL=true`.
- Reuse frame uniforms and size new staging blocks for the incoming payload.
  Add `lastUploadBytes` and extend Stress with camera and effect measurements.
- Route the existing GPU renderer through Scene Core with the Flutter Scene
  host. Both backends return `ui.Image` synchronously after initialization.
- Compile target-specific shader bundles with the Scene build hook. The
  build selects assets for the consuming platform.
- Add a web example shell and browser GPU smoke coverage; release GPU textures
  and staging buffers through the backend when retired. Explicit nearest
  sampling preserves pixel-art edges on WebGL2 as on Impeller.
- **Vertex stream is 28 floats (112 bytes).** Every vertex carries a fourth
  vec4 — the affine inverse-camera-depth plane scene draws use for per-fragment
  depth (zero for flat draws, which keep their painter depth). The instanced
  record is 48 floats; stride by `kSpriteStackVertexFloats` / the internal
  `sliceInstanceFloats` instead of hard-coded counts.
- **Scene depth is geometric.** `GpuSceneBatch` now maps each slice's plane to
  camera depth (shader-interpolated) instead of painter bands, so intersecting
  props resolve per pixel in the depth buffer; particles use the same mapping.
  Ground shadows carry the plane of the height they lie on (`z = 0` for a
  ground-anchored shadow, the prop's height when it travels with the prop), so
  they cover and are covered like the core's shadow entry; retained scene
  footprints are cached with that plane in their key.

## 0.19.0

- **Needs `flutter_sprite_stack` 0.22.0.** The dependency moves from `^0.21.0`
  to `^0.22.0`: the batch now calls the core's `sortSpriteStackDepth`.
- **Pixel-art grid in the shader, with three levels.** `GpuPixelArt` chooses how
  far `SliceQuadBatch` and `SpriteStackGpuRenderer` snap sampling to the core's
  art grid, and can be changed at runtime on the renderer:
  - `soft` (the **default**) — snaps to **half an art pixel**: blocks are twice
    as fine as the core's, so silhouettes read smoother while the texture stays
    nearest-sampled and pixel-crisp. The middle ground between the old
    continuous render and the core's exact grid.
  - `grid` — snaps to whole art pixels, the exact blocks the software
    rasteriser draws (full parity).
  - `off` — continuous sampling, the pre-0.19 GPU look.

  In the snapped modes each slice is enlarged to cover its snapped sample and
  `slice.frag` / `ink.frag` quantise `v_screen` to the shared art grid before
  sampling (keeping `v_uv` as the continuous mapping), discarding samples that
  fall outside the slice's UV bounds so neighbouring atlas slices cannot bleed
  in.
- **Vertex stream is 24 floats (96 bytes).** The per-vertex layout grew from
  `(color, position, uv, depth, cut, shift)` (11 floats, 44 bytes) to
  `(color, position, uv, layer[depth, cut, shift, artX], uvGradient[4],
  uvBounds[4], artGrid[x, y, cell, artY])`; `kSpriteStackVertexFloats` is still
  the constant to stride by, and `slice.vert` declares the six vec4-aligned
  inputs in this order. Code that read `batch.vertices` with a hard-coded 11
  needs the constant.
- **Depth order matches the core.** `GpuSceneBatch.addScene` runs
  `sortSpriteStackDepth` on its drawables before assigning depth bands, so a
  long wall whose centre is behind a small prop now covers it on the GPU too.
- Tests: `test/pixel_grid_test.dart` (grid origin, cell size, UV mapping at four
  pitches, `pixelSnap: false` leaves the grid off) and
  `test/wall_depth_test.dart` (wall over counter drawn in the core's order).

## 0.18.0

- **Needs `flutter_sprite_stack` 0.21.0.** The dependency moves from `^0.20.0`
  to `^0.21.0`: `shadowHeightFalloff` is now `shadowHeightSpread`, and the
  ground shadow widens with height instead of shrinking.
- **The ground shadow follows the core's spread rule.** The quad scale comes
  from `projectGroundShadow` (so `f = 1 + z * spread` is already in it) and
  `shadowColor`'s alpha is divided by the same `f` — the shadow gets larger
  and lighter as the prop climbs. Nothing else in `_emitGroundShadow` changed:
  same depth band at the ground point, same cutout exemption.
- `test/gpu_scene_batch_test.dart`: the spread test now asserts the quad is
  **wider** (it used to assert narrower) with alpha `1 / 1.6` at z = 60,
  `spread = 0.01`.

## 0.17.0

- **Needs `flutter_sprite_stack` 0.20.0.** The dependency moves from `^0.19.0`
  to `^0.20.0`: `shadow` is now a `SpriteStackShadowMode` (`none` / `cast` /
  `only`) in the core, and a `0.x` caret does not cross the minor.
- **Shadows that stay on the ground.** A prop whose `shadowAnchor` is
  `SpriteStackShadowAnchor.ground` with `position.z != 0` gets its shadow as
  its own entry, sorted and banded by the depth of the **ground** point — so a
  nearer prop still covers it however high the body flies — while the body is
  emitted without a shadow. The quad is `projectGroundShadow`'s: the ground
  point, the ground pitch (it does not flatten with the body), the scale with
  `shadowHeightFalloff` folded in and `shadowColor`'s alpha reduced by the same
  factor. The cutout window does not cut it, as in the core.
- **`shadow: only` in the GPU too.** `GpuSpriteStackDraw.shadow` and
  `SpriteStackSceneObject.shadow` take `SpriteStackShadowMode`; `only` emits
  the shadow quad and drops the slices and the ink (an invisible caster),
  `none` drops the shadow and keeps the body — the same three states as the
  core's `render`.
- New `SpriteStackShadowMode` tests in `test/gpu_scene_batch_test.dart`: the
  ground shadow of a lifted prop lands at the ground point and sorts by it,
  its alpha and scale follow the falloff, and `shadow: only` / `none` emit the
  right streams.

## 0.16.0

- **Needs `flutter_sprite_stack` 0.19.0.** The dependency moves from `^0.18.0`
  to `^0.19.0` so `SpriteStackCutoutStyle` is reachable.
- **The cutout hole is the core's pixel Bayer dither too.** `Cutout` gains
  `style` (0 soft, 1 pixel) and `cell`; `slice.frag` and `ink.frag` decide the
  cell that owns the fragment whole — cut when `1 - keep` beats the Bayer
  threshold at `round(gl_FragCoord / cell)`, the same rule as the core's
  `bayerAllows` — and the packed centre snaps to the cell like the CPU painter,
  so body, ink and shadow expose the same cells on both renderers.
- `cutoutUniform` (`lib/src/cutout_uniform.dart`) is the single packer for the
  block; tests cover the soft path, the pixel flags and cell, the fade and the
  neutral case, and check that both shaders declare the 8 floats the packer
  writes.

## 0.15.1

- **Needs `flutter_sprite_stack` 0.18.0.** The dependency moves from `^0.17.0`
  to `^0.18.0`: for a `0.x` package a caret does not cross the minor, so the
  procedural stacks (`SpriteStackPlan`, `SpriteStackMaterial`,
  `SpriteStack.extrude` / `.box` / `.cylinder`) would otherwise be out of
  reach here.
- **Extruded stacks render unchanged:** they are ordinary stacks, and the
  geometry path only reads `rgbaPixels` / `footprintMaskFor()`, which
  `SpriteStack.fromPixels` fills. Tests: an extruded box and an extruded L are
  packed into the slice atlas and the footprint atlas and drawn by
  `GpuSceneBatch` with their outline and shadow quads.
- Carries the 0.15.0 shallow-pitch fix, which never reached pub.dev.

## 0.15.0

- **Shallow pitch is drawn on the art-row grid, like the CPU rasteriser.**
  Near pitch 0 every slice used to be drawn at its own opaque box's height — a
  couple of art pixels, fractional — and sampled with the raw `squashFor`
  (0.08). The bands landed between pixel centres from slice to slice: one row
  vanished and its neighbour doubled, which read as "you can see the slices"
  stripes, while `SpriteStack.render` showed a clean flat sprite. Below
  `squash < 0.3` (pitch < ~17°) `SliceQuadBatch` now matches the CPU:
  - the squash floor is 0.1, the value the software rasteriser samples with
    (`invSquash = 1 / max(squash, 0.1)`);
  - the band is the full slice height instead of the opaque box, so every
    slice carries the same band;
  - the band sits half an art row down, so the pixel centre samples the row
    the CPU samples.
  At pitch 0 each slice keeps exactly one art row and the front view matches
  the CPU's. The same rule applies to groups and to the ink stream.
- Tests: the shallow-pitch band on the art-row grid, with spacing 1 and 2.

## 0.14.0

- Core dependency is `flutter_sprite_stack: ^0.17.0` (no library code changed):
  the core now ships the animation state machine (`SpriteStackStateMachine`),
  clip frame events, `speed` / `reverse` on the animator, and collision layers.
  All of it is additive — a `SpriteStackStateMachine` is a
  `SpriteStackFramePlayer`, so `object.animation = machine` works exactly like
  assigning the animator and `scene.update(dt)` drives it; the GPU draws
  `machine.frame` with no renderer change.
- **Example — Village**: the hero's `idle` / `run` is a core state machine
  (`villageHeroMachine` in `example/lib/village.dart`) instead of `play()` by
  hand. The page sets the `moving` parameter from the walker and the transition
  table picks the clip; reset sets `moving` to `false`. The tests walk the
  machine through frames 0..3 (idle) and 4..11 (run) as the parameter flips.

## 0.13.0

- **Shadow direction on the GPU: `shadowOffset`.** The core's
  `scene.shadowOffset` and `object.shadowOffset` (art pixels, default
  `(+2, +3)`) now reach the GPU scene path: `GpuSceneBatch.addScene` reads the
  prop's offset, falling back to the scene's, and hands it to
  `SliceQuadBatch.addFootprint` / `addGroupFootprint`, which take a new
  `shadowOffset` argument (default unchanged). `GpuSpriteStackDraw` carries
  the same field for the headless `render` / `renderScene` draws. The offset
  translates the footprint mask by `shadowOffset * scale` screen pixels — it
  is a direction and a length in art pixels, not a projected shadow.
- **Village demo: a day clock.** `villageShadowOffset(day)` swings the sun
  around the town (shadows longest at midnight, short at noon, side to side at
  dawn and dusk) and `villageLightTint(day)` lays a warm dawn / dusk and a
  cool night tint over the frame — the sky is the app's, the shadow direction
  is the scene's. One full day takes `kVillageDaySeconds` (90 s).
- Tests: `addFootprint` / `addGroupFootprint` with a custom offset and scale,
  the scene offset and the prop override in `GpuSceneBatch`, and the day clock
  maths in the example.

## 0.12.1

- **Fix: props flickering again while dragging the overview on a phone.**
  The image a frame hands out wraps the render target's texture, so a target
  must not be redrawn while the raster thread is still reading it. The ring
  had two targets — about the pipeline latency of a phone — so the reuse
  landed on the frame still being composited: every prop blinked and some
  frames showed torn colour across the screen while the town turned, while
  the chase camera (whose frames barely change) looked perfect. The ring is
  now four targets (`_kTargetRing`), three frames of slack for the raster
  thread; the vertex upload ring was already four.
- Docs / skills: the ring, why it is four, and the rule that one
  `renderScene` per vsync is still required.

## 0.12.0

- **Particles in `renderScene`.** A core `SpriteStackParticleSystem` on
  `scene.particles` is now drawn by the GPU scene path — `GpuSceneBatch.addScene`
  projects the pool with the core painter's camera maths and places each
  particle in the same painter order as the props:
  - **Pixel particles** become one solid quad each (the core's snapped
    square, colour and alpha straight through) in a `SolidQuadBatch` stream
    (`addScene(..., particles: ...)`) the renderer draws after the bodies; the
    depth test hides the ones a prop stands in front of.
  - **Stack particles** (`emit(stack:, frame:)`) are tiny props written into the
    body stream, in depth order between the props they sit between, with the
    camera yaw plus the particle's spin and the fade-out as the core's
    `SliceCut` dissolve.
  - `GpuSceneStats.particles` counts them; the two kinds are depth-tested
    against every prop, but not interleaved *with each other* (different
    pipelines — a pixel particle always blends over a stack particle at the
    same depth).
- Core dependency is `flutter_sprite_stack: ^0.15.0`: the particle snapshot now
  carries `fadeIn`/`fadeOut`, which the GPU needs to reproduce the dissolve.
- **Example — Village**: the plaza fire (embers + smoke), dust under the
  hero's boots while walking, and leaves drifting off the trees as stack
  particles from `example/sprites/leaf/make_leaf.py` — one pool shared by the
  three.
- Docs / skills: Particles section in the README, the runtime skill's feature
  list, and the world skill's recipe.

## 0.11.0

- Core dependency is `flutter_sprite_stack: ^0.13.0` (no library code changed):
  every scene the GPU renders now has `SpriteStackScene.fitCamera`, the diorama
  overview camera — it solves a far, parallel-reading distance, the target pan
  and the zoom for any target shape.
- **Example — Village**: the overview is framed by `fitVillageOverview`, a thin
  wrapper over `scene.fitCamera` (the local pan/zoom loop is gone), so the
  houses keep one shape across the town. **Pinch to zoom** in the overview:
  two fingers scale the fitted zoom between 0.8× and 4× and keep the world point
  under the fingers in place (`villageTargetOnto`); the chase camera ignores
  pinch and drag.
- **Example — one `renderScene` per frame.** The Village page and the home demo
  rendered from their gesture callbacks as well as from the ticker, so a drag
  put two frames into one vsync and, with the renderer's two-target ring, the
  target still on screen was cleared and redrawn underneath: props flickered
  while dragging the overview (the chase camera never rendered from a gesture,
  which is why it was fine). Gesture, chip and button handlers now only change
  state; the ticker paints. `renderScene`'s docs say it too.

## 0.10.0

- **Groups in `renderScene`.** A core `SpriteStackSceneObject` with a
  `SpriteStackGroup` (`SpriteStackSceneObject(stack: parent, group: group)`) is
  now drawn by the GPU scene path: `addGroup`, `addGroupInk` and
  `addGroupFootprint` merge the parent and its visible children into the prop's
  depth band, with one outline ring and one union shadow. `lastSceneStats`
  counts the children's slices (`slicesTotal`, `slicesDrawn`, `inkQuads`) and
  the projected group bounds decide culling, `objectAt` picking and the cutout
  window.
  - The shadow needs the group in the footprint atlas
    (`SpriteStackFootprintAtlas.pack(..., groups: [group])`); without it the
    prop simply draws no shadow, as for a stack.
  - The flat path (`GpuSpriteStackDraw(group: ...)`) is unchanged.
- **Example — Drive**: the car is now the chassis group with two steering
  wheels (`_carGroup`), so the wedge's front wheels visibly turn with the
  controls while the body follows the physics.
- Docs / skills: "groups are flat path only" replaced with the scene usage;
  core dependency is `flutter_sprite_stack: ^0.12.0`.

## 0.9.9

- **Fix: the frame upload no longer runs off the end of a `HostBuffer` block.**
  `flutter_gpu`'s `HostBuffer` (Flutter 3.41 and earlier, fixed upstream in
  flutter/engine#198120) only moves to the next device-buffer block when the
  *start* of an emplacement passes the end of the current one — it never checks
  that the payload fits. Since 0.9.8 the ink stream is a quarter of its old
  size, so a Stress frame of 250+ props no longer trips the "oversized"
  one-block-per-stream path and the streams start sharing a block; the moment
  they add up past it, `emplace` throws
  `Failed to write range (...) to HostBuffer-managed DeviceBuffer` and the
  frame dies. The renderer now stages the frame through `GpuFrameUploads`
  (`lib/src/frame_uploads.dart`): its own ring of host-visible device buffers
  with the bounds check done on the payload, every emplacement aligned to the
  engine's uniform alignment, and one reused block list per ring slot. Same
  4-deep ring idea as `HostBuffer`, no per-frame allocation after warm-up, and
  it works on both the old and the fixed SDK.
- README: vertex layout updated to 11 floats (the `shift` attribute from
  0.9.8) and the frame upload described as `GpuFrameUploads`.
- Roadmap: host-buffer item notes the swap.

## 0.9.8

- **The outline pass emits one quad per slice instead of four.** The ink stream
  used to carry four shifted copies of every slice (the four-connected ring,
  ±1 art pixel on the screen axes) — 78% of all quads in the Stress bench. The
  stream now holds one quad per slice with the shift in a new `shift` vertex
  attribute (11 floats per vertex, `kSpriteStackVertexFloats` is 11) and the
  renderer draws it four times, once per direction, through a new `InkShift`
  uniform the vertex shader multiplies by the attribute. Same ring, same depth,
  a quarter of the vertex work; the GPU does the same fragments in four draws.
  - `SliceQuadBatch.addInk` / `addGroupInk` emit one quad per slice; the
    `shift` argument becomes the vertex attribute.
  - `GpuSceneStats.inkQuads` now counts the quads in the stream (one per inked
    slice) — the pass paints each four times.
  - Body and shadow vertices carry `shift = 0`; `slice.vert` binds `InkShift`
    to `(0, 0)` for those draws.

## 0.9.7

- **Example: `bench` chip in the Stress controls.** Runs every preset for 130
  frames (10 warm-up + 120 timed) with a still camera straight through
  `renderScene` and prints one line per preset — `ms/frame`, the fps
  equivalent and the frame's drawn / culled / slices / ink counters — so two
  builds can be compared without reading a live fps counter. No ticker, no
  `setState`, no compositing: the number is the renderer, not the example UI.
- Roadmap: benchmark harness checked, first device numbers recorded (MacBook
  Pro 75/74 fps at 1000/5000 props; Redmi Note 14 25/23 fps).

## 0.9.6

- **The frame's vertex streams are reused.** The quad batches (body, ink,
  shadows, backdrop, perspective floor) now live on the renderer and are
  cleared with `clear()` on each `render()` / `renderScene()`, so the growable
  float buffer is grown once instead of re-allocating every frame; and the
  upload goes into a single `HostBuffer` kept across frames, reset at the start
  of each submit (its own ring of four frames of device buffers). Before, every
  frame created a new host buffer — four 1 MB device buffers — plus the batch
  objects.
- The command buffer stays per frame: `CommandBuffer.submit()` throws on a
  second call and the API has no reset. Noted in the class docs and the
  roadmap.
- Roadmap: item 3's host-buffer box and item 2's batch-reuse box checked;
  tests assert `clear()` keeps the backing buffer.

## 0.9.5

- Declared Android, iOS and desktop platform support explicitly (Flutter GPU is
  not available on the web), so package analysis can recognize the supported
  native targets.

## 0.9.4

- **Fix: a perspective ground texture no longer tints the props.** Each draw
  block now starts from a clean binding state (`RenderPass.clearBindings()`)
  and re-binds the vertex buffer, uniforms and texture it needs. `flutter_gpu`
  keeps every texture binding a pass was handed — keyed by the shader's own
  binding, in an unordered map — and re-posts all of them on every draw, so
  two fragment shaders with a `tex` at the same descriptor slot collide and the
  map's iteration order picks the winner. Adding the ground shader put a second
  `tex` at slot 0: the body pass could then sample the grass image instead of
  the atlas, and the props came out as flat green silhouettes with only the ink
  outline showing. Scenes without a textured floor were unaffected because ink
  and body bound the same atlas at that slot.

## 0.9.3

- **Perspective ground texture in scene mode.** A `ground` whose `textureMode`
  is `SpriteStackGroundTextureMode.perspective` now draws on the GPU the way
  the CPU scene draws it: instead of cells, a screen-space mesh of 48 px quads
  whose corners are ray-cast onto the plane, each carrying the world point
  under it as its texture coordinate (`GpuBackdropBatch.addBackdrop(floor:)` +
  the new `GroundQuadBatch`, `shaders/ground.vert` / `ground.frag`). The
  flat `fill` still paints under the mesh; `GpuGroundPatch`es and the grid
  lines stay above it (depths: `kGpuGroundDepth` < `kGpuGroundTextureDepth` <
  `kGpuGroundPatchDepth` < `kGpuGroundLineDepth`). Scenes without an image, or
  in the mosaic mode, keep the cells as before.
- **`SpriteStackGpuRenderer.prepareGroundTexture(image)`** uploads the decoded
  `ui.Image` to a GPU texture once (cached by the image's identity,
  straight-alpha pixels); `hasGroundTexture(image)` reports it. `renderScene`
  throws with an actionable message when a perspective floor's image was never
  uploaded. The sampler follows the texture: `repeat` (tile vs decal) and
  `filterQuality` (nearest vs bilinear — the upload has no mipmaps, so
  `medium` is bilinear).
- **Stats**: `GpuBackdropStats.textured` and `GpuSceneStats.groundTextured`
  count the floor mesh quads.
- **Example: Field mode** — a grass field: a tileable 64×64 grass tile
  (`assets/grass_tile.png`) sampled by the perspective floor, 48 grass tufts
  (`assets/tuft_stack.png`, an eight-slice sprite stack) swaying with
  `StackMotion` (phase from the world position, so the wind travels) and the
  hero running through it, with the horizon on screen. Both assets come from
  `example/sprites/field/make_field.py`. The mode selector scrolls
  horizontally now that there are six modes.
- Docs: README and the GPU guide gained a "Textured ground" section; the
  runtime/world skills cover the upload; the GPU roadmap checks the item off.

## 0.9.2

- **Reusable render targets.** `SpriteStackGpuRenderer` no longer creates a
  colour texture and a depth texture on every frame: it keeps a ring of two
  target pairs per viewport size and cycles them, so a steady frame rate
  allocates no textures at all — a viewport change retires the ring and fills a
  new one lazily (one target per frame). Two targets rather than one, so the
  frame being drawn never writes the texture whose `ui.Image` the framework may
  still be compositing from. The returned `ui.Image` is still caller-owned and
  still needs disposing; what changed is what sits behind it. Still allocated
  per frame: the command buffer, the vertex host buffer and the `ui.Image`
  handle itself.
- Docs: the README and the GPU guide explain the target ring under "showing
  the frame".

