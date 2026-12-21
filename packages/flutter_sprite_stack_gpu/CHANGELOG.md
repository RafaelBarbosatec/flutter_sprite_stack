## 0.9.1

- Declared Android, iOS and desktop platform support explicitly (Flutter GPU is
  not available on the web), so package analysis can recognize the supported
  native targets.
- The shader build hook now registers its output as a required Flutter
  DataAsset instead of referencing a generated file that does not exist during
  static package analysis; the minimum Flutter version is now 3.47.6 for this
  asset-bundling support.
- `example/`: the Scene diorama now has an animated **hero** running along its
  front. Its sheet (`assets/hero_frames.png`, 30 slices of 24×24, 12 frames)
  holds both clips as frame ranges of one stack — `idle` on frames 0–3 and
  `run` on frames 4–11 — played by a `SpriteStackAnimator` assigned to
  `object.animation`, with a `hero: idle/run` chip; the hero turns around at
  the ends of its line and faces the camera when stopped.
- `example/`: new **Place** mode — tap to select, drag to move props on a 5×3
  snap grid, with a projected drop cell that turns green (free) or red (taken,
  the prop stays put) and orbit/zoom on the empty floor. The grid, clamp and
  occupancy rules are `example/lib/place_board.dart`
  (`PlaceBoard`), unit-tested headless by `example/test/place_board_test.dart`.
- README + docs: a "Picking and dragging" section — `scene.objectAt`,
  `groundPointAt`, `projectObject`, `projectPoint` and `scene.blocks` — and the
  pointer-to-target-pixel mapping the example uses.
- `flutter-sprite-stack-gpu-world` skill: the interaction pattern (picking,
  drag-to-place, snap/occupancy rules kept testable) and an interactive check
  in the done list.

## 0.9.0

First public preview, published next to the core (`flutter_sprite_stack` 0.11.0).

- `example/`: the Scene diorama now has a helicopter playing through the
  core's `SpriteStackAnimator`. Its sheet is one rotor quarter-turn in eight
  frames, played by two clips on the same strip — `idle` (0.26 s per frame) and
  `full` (0.055 s) — with a `rotor` chip to switch. `scene.update(dt)` steps
  the clip, copies `object.frame` and the GPU draws it, so no renderer code was
  needed; the strip goes into the same slice atlas and footprint masks.
  (The frame range is the whole eight frames for both clips: the sheet is a
  single quarter-turn cycle, so a shorter range would jump back at the loop.)
- Docs: new [GPU Renderer](https://docs.page/RafaelBarbosatec/flutter_sprite_stack/guide/gpu)
  page on the docs site, linked from the sidebar, the introduction,
  installation and limitations pages.
- README: rewritten around getting it running — requirements and how to enable
  Flutter GPU (Flutter 3.47+, Impeller, no web, shader hook), install, quick
  start, scene, groups, animation, running the example, and a troubleshooting
  table for the failures seen on devices.
- Publishable: `publish_to: none` is gone (`flutter_gpu` being an SDK package is
  no reason not to publish — the same setup ships in `flame_3d`,
  `flutter_scene` and `liquid_glass_renderer`), and the package is now 0.9.0.
  No code changed in this release besides the example demo.
- **Agent skills** (the Dart package-skills convention): three skills ship in
  `skills/`, validated by `skills_lint` (`dart run skills_lint`, also a test) —
  `flutter-sprite-stack-gpu-runtime` (the renderer API and device
  troubleshooting), `flutter-sprite-stack-gpu-world` (building complex
  games/scenarios, with `scripts/scene_budget.py` to plan a scene) and
  `flutter-sprite-stack-gpu-sprites` (authoring sprite-stack art, with
  `scripts/validate_stack.py` and `scripts/make_frame_atlas.py`). Install with
  `dart run skills@ get -p flutter_sprite_stack_gpu`.

## 0.8.1

- Depends on the published `flutter_sprite_stack` (`^0.11.0`) instead of the
  path dependency on `../..`: the core is on pub.dev, and the example resolves
  it from there too. Nothing in the renderer changed; this is the first release
  that can sit next to a normal `flutter pub add flutter_sprite_stack`.
- The 0.11.0 core brings what the GPU draws with no code of its own:
  `SpriteStackAnimator` / `SpriteStackClip` clips (a scene prop swaps
  `object.stack` and `object.frame` when the active clip changes strip) and the
  capsule sweep in `scene.move`.

## 0.8.0

- **`SpriteStackGroup` on the GPU**: a parent stack with children that move on
  their own (a chassis with steering wheels, a turret, a rotor) is drawn as one
  strip. New `SliceQuadBatch.addGroup` / `addGroupInk` / `addGroupFootprint`
  mirror the core's `renderComposite`: every slice of every caster is placed in
  the parent's art space (a child's `scale`, local `yaw`, `offset` or socket,
  and `elevation + slice * scale` lift), sorted by height — ties keep the
  parent's slices first, then the children in list order — and written into the
  parent's depth band, so parts take part in the parent's z order instead of
  being painted after it. `SliceCut`, `StackMotion`, `sliceStep` and `frame`
  apply to the parent only; a child is drawn whole at its own (clamped) frame.
- **`GpuSpriteStackDraw(group: ...)`**: the flat path takes a group instead of
  a `stack` (`GpuSpriteStackDraw.stack` is then the group's parent, so
  `stack:` is still accepted alongside). The renderer emits the group's body,
  its outline (`addGroupInk`, four shifted copies of every piece) and its
  shadow (`addGroupFootprint`). `renderScene` has no groups — a core
  `SpriteStackSceneObject` takes one stack.
- **Union shadow mask for groups**: `SpriteStackFootprintAtlas.pack` gained
  `groups:` — one mask per parent frame, the parent's and every visible
  child's footprint placed at the child's offset/socket, `yaw` and `scale` on
  the parent's art-pixel grid and cropped to the covered pixels
  (`groupRectFor` / `groupUvRectFor` / `groupBoundsFor` / `containsGroup`).
  The group's shadow is a single quad, the same union the CPU composite paints
  — no darker overlap between casters. Children's masks are taken at frame 0.
- `example/`: a `group car` chip in the Sprites mode swaps the robot for the
  F1 chassis from the core example with its two front tyres as socketed
  children, and adds a `steer` slider for the children's own `yaw`.
- Docs: the README's "not drawn yet" list was stale (multi-frame animation has
  been drawn for a while, through the atlas frames, `object.frame` in a scene
  and `GpuSpriteStackDraw.frame` on the flat path); the remaining gap is the
  perspective ground texture.

## 0.7.0

- **Cutout window**: `renderScene` honours `scene.cutout`
  (`SpriteStackSceneCutout`). The window is resolved once per frame and a prop
  nearer than the subject whose projected bounds touch it — never the subject
  itself — is flagged in its vertices (a tenth vertex float, `cut`), so the
  slice and ink shaders punch the feathered disc out of it (mode `hole`) or
  fade it (mode `fade`). The body, the outline and the ground shadow are all
  cut, as in the CPU's `saveLayer` + `dstOut`; the pixels dropped by the punch
  show what was already painted behind the prop.
- `SliceQuadBatch.addStack` / `addInk` / `addFootprint` take `cutout:`;
  `GpuSceneStats` gained `cutouts`.
- Vertex layout is `r, g, b, a, x, y, u, v, depth, cut` (ten floats, 40 bytes).
  `slice.vert` passes `v_cut` to `slice.frag` and `ink.frag`, which share a
  `Cutout` uniform block (centre, radius, inner edge, fade opacity, mode).
- `example/`: a `cutout` switch in Scene mode follows the middle robot, and a
  new **Drive** mode — a car you steer (arrows / WASD or hold buttons) around a
  residential block: streets painted into the ground cells, a house per block,
  trees in the corners, a chase camera (`SpriteStackFollowCamera`), a cutout
  that follows the car and a bump against the houses and trees.
- **Fixed in the Drive example**: the throttle no longer sticks. The keys were
  read through a focused `KeyboardListener`, and Flutter's default arrow-key
  shortcut (`DirectionalFocusIntent`) moved focus to the nearest control on the
  first key-down, so the key-up was delivered elsewhere — the car would not
  stop and pressing down cancelled out against the stuck up (no reverse). The
  example now reads `HardwareKeyboard` globally (consuming the arrows only
  while driving), drops held inputs on a mode switch, on pause and when the app
  leaves the foreground, and the hold buttons use a raw `Listener` instead of a
  tap gesture. Coasting is stronger (`DriveCar.coast`, 300 u/s²: 0.8 s from top
  speed instead of 1.7 s), the handling moved to `example/lib/drive_car.dart`
  and `example/test/drive_car_test.dart` pins stop / brake / reverse /
  steering / collision in CI (`gpu` job).
- **`SpriteStackGpuFrame`**: a widget that paints a rendered frame with nearest
  filtering and owns the `ui.Image` — the frame it replaces is disposed after
  the frame that painted it, the last one on unmount. The example uses it
  instead of its own painter and its swap/dispose block.
- **Ground patches**: `renderScene(ground: [...])` takes `GpuGroundPatch`
  rectangles (world `Rect` + flat colour) painted after the ground cells and
  under the grid lines, in list order, faded by the depth of their centre;
  `GpuBackdropStats.patches` / `GpuSceneStats.groundPatches` count them. Needed
  by the Drive neighbourhood: a cell grid fine enough for a 64-wide street is
  ~200k quads over this view, the street grid is 63 patches. (The old cells were
  also clipped away: `extent: 160` around the eye never reached the car at 800.)
  `example/`: the Drive world paints base grass, block lawns, sidewalks and
  streets as patches.
- Still not drawn: the perspective ground texture.
- **Fixed on GLES devices**: `slice.frag` kept the 4x4 Bayer dither table as a
  `const int[16]`, which GLSL ES 1.00 — the dialect Impeller's GLES backend
  recompiles the bundle to at runtime — rejects ("array constructors
  forbidden"), so the fragment shader failed to compile, the pipeline never
  linked and the first draw threw `Failed to append draw`. The matrix is now
  computed with float arithmetic (`bayer2` / `bayerThreshold`), the same 16
  values. `test/shader_source_test.dart` fails if an array constructor or a
  bitwise operator creeps back into `shaders/`.

## 0.6.0

- **`StackMotion` on the GPU**: `SliceQuadBatch.addStack` / `addInk` and
  `GpuSceneBatch` take the object's `motion` and `time`; each slice slides by
  its rounded art-pixel offset, with the core's quadratic falloff.
- **`SliceCut` on the GPU**: slices above / below the cut are skipped, and the
  boundary slice carries its visibility in the vertex tint's alpha — the body
  shader (`slice.frag`) dissolves it on the same 4×4 Bayer matrix instead of
  fading it. The outline pass and the `inkQuads` / `slicesDrawn` counters skip
  a dissolved slice (no ring of its own).
- **`roll` / `rollPivot`**: the finished sprite turns about a pivot up the
  body — body, ink and shadow together — like `SpriteStack.render(roll: ...)`.
- `GpuSpriteStackDraw` gained `motion`, `time`, `cut`, `roll` and `rollPivot`,
  so `render()` supports the three effects as well; `GpuSceneBatch` reads them
  off the `SpriteStackSceneObject`.
- `example/`: the diorama trees sway, a `roof` slider cuts the houses' roofs
  with a `SliceCut`, and the Sprites mode has a `roll` slider.
- Still not drawn: the cutout window, `SpriteStackGroup` parts, multi-frame
  animation and the perspective ground texture.

## 0.5.0

- **Ground shadow**: `renderScene` draws each prop's footprint — the union of
  every slice's alpha, the mask the CPU rasteriser paints — as one flat quad
  under the prop, offset (+2, +3) art pixels from the ground slice centre. It
  rides the ink pipeline with a mask texture bound in place of the atlas. The
  flags match the core scene: `scene.drawShadows`, `object.shadow`,
  `object.shadowColor`, `scene.shadowMinimumPixels`.
- New `SpriteStackFootprintAtlas`: packs one mask per stack per frame into an
  RGBA texture (coverage in the alpha channel, shelf-packed, `rectFor` /
  `uvRectFor`). Pass it to `SpriteStackGpuRenderer(footprints: ...)`; without
  one no shadow is drawn.
- New `SliceQuadBatch.addFootprint` (the headless half of the shadow quad),
  `footprintQuadCount`, and `kGpuShadowOffsetX/Y`; `isEmpty` and `clear` count
  the shadow quads.
- `render()` now draws the outline and the ground shadow as well:
  `GpuSpriteStackDraw.outline` / `outlineColor` and `shadow` / `shadowColor`,
  both on by default like `SpriteStack.render`. Each draw's depth band reserves
  the shadow (4%) and outline (10%) slots before the body slices — the layout
  the scene path already used.
- `GpuSceneBatch` takes an optional `footprints` atlas, `addScene` an optional
  `shadows` batch, and `GpuSceneStats` gained `shadowed`.
- `example/`: shadow switch in Scene, shadow chip in Stress; the Sprites mode
  now draws the outline and the shadow like the core.
- Still not drawn: cutout, roll, `SliceCut`, `StackMotion` and the perspective
  ground texture.

## 0.4.0

- **Fixed the slice UVs**: `SliceQuadBatch` drew the tight opaque box of a
  slice but sampled the whole atlas slice into it, so every cross-section's art
  was squeezed by its transparent margins (55–70% of the slice for the house
  and tree strips — and a different amount per slice). The UVs now cover the
  opaque sub-rect, so a slice draws at its true size.
- **Shallow pitch no longer leaves gaps**: a slice whose squashed band is
  thinner than one art pixel (pitch near `0`, or a slice whose opaque box is a
  few pixels tall) is grown about its centre until it covers a whole art pixel
  — and the lift step when `spacing` rounds up — which is the row coverage the
  CPU rasteriser gives the same slice. Consecutive cross-sections touch instead
  of showing stripes of background.
- `example/`: the demo is interactive — drag turns the sprites or orbits the
  scene camera, pinch scales the sprites or zooms the camera, and the app bar
  has reset-view and play/pause. The slice spacing default is `1` art px, like
  the core package.
- `example/`: the robot, house and tree stacks are packed into one atlas and
  shown together in every mode.
- `example/`: new **Stress** mode — a crowd of 250–5000 props on an orbit
  camera, with chips for the outline pass, the slice LOD and culling, and the
  frame counters: props drawn / culled / behind / too small, slices drawn and
  total, ink quads, and the Dart time of the `renderScene` call (projection,
  vertex stream and submit — not the GPU's own time).
- `example/`: the Scene mode is now a diorama (houses at the back, trees in the
  middle, robots in front) and reports the frame time next to the counters.
- Still not drawn in scene mode: ground shadow, cutout, roll, cut, motion and
  the perspective ground texture.

## 0.3.0

- **Outline on the GPU**: `renderScene` now draws the outline of every prop
  that wants one, decided by the same flags as the core scene
  (`scene.drawOutlines`, `object.outline`, `scene.outlineMinimumPixels`,
  `object.outlineColor`). `GpuSceneBatch.addScene(..., ink: batch)` emits the
  ring into a second `SliceQuadBatch` (`SliceQuadBatch.addInk`), a pass of its
  own in the same render pass with an `InkFragment` shader (ink colour from the
  vertex, coverage from the texel's alpha). The ring is the core rasteriser's
  four-connected one: four copies of every slice shifted one art pixel along
  the screen axes, at a depth slot reserved under the prop's body slices so
  ink covers the props behind and is covered by its own art.
- `SliceQuadBatch` vertex layout is now `r, g, b, a, x, y, u, v, depth` (nine
  floats): the tint is per vertex (white for a body slice, the ink colour for
  an outline quad). Colour first keeps the vertex 36 bytes with no alignment
  hole.
- `GpuSceneStats` gained `outlined` and `inkQuads`.
- `example/`: a switch for the outline pass in the scene mode.
- Still not drawn in scene mode: ground shadow, cutout, roll, cut, motion and
  the perspective ground texture.

## 0.2.0

- **Scene backdrop on the GPU**: `renderScene` now paints the scene's `sky`
  gradient (or its flat `background`), then its `ground` grid — painted cells
  (`colorAt`, mosaic `texture`, `checker`, `fill`, `fadeColor` by depth,
  `followCamera`) and the `step` lines — before the props, in the same render
  pass.
- `GpuBackdropBatch` is the headless half: it emits those quads into a
  `SolidQuadBatch` (`x, y, depth, r, g, b, a`), using the scene's own
  `projectPoint` and the core's near-plane and viewport clipping, so the floor
  lands where the CPU scene paints it.
- New `SolidVertex` / `SolidFragment` shaders and a second pipeline; the
  backdrop sits at depth 0 (sky), 0.004 (cells) and 0.006 (lines), under every
  prop band (0.02 and up).
- `GpuSceneStats` gained `groundCells`, `groundLines` and `sky`.
- Core: `clipGroundPolygonToRect` and `clipGroundSegmentToRect` are exported
  (they were internal), so a custom renderer can clip ground geometry the same
  way.
- `example/`: the 15-robot scene now sits on a checker floor under a gradient
  sky.
- Still not drawn in scene mode: outline, shadow, cutout, roll, cut, motion and
  the perspective ground texture.

## 0.1.0

- Initial package: `SpriteStackGpuRenderer` (atlas texture upload, one vertex
  buffer and one draw call per frame, depth by slice lift + draw band, nearest
  sampling with transparent texel discard) and `SliceQuadBatch`, the headless
  tested geometry half that mirrors the core rasterizer's tile grid.
- `GpuSpriteStackDraw` mirrors the pose arguments of `SpriteStack.render`.
- Shader bundle built by a native-assets hook (`hook/build.dart`).
- `SpriteStackGpuRenderer.initialize()`: loads the shader bundle (async in the
  Flutter 3.47+ `flutter_gpu` API) and uploads the atlas; `render()` stays
  synchronous.
- `example/`: three rotating robots on a 256×256 target, with pitch / scale /
  spacing / slice-step sliders, plus a 15-robot `SpriteStackScene` mode.
- `GpuSceneBatch` + `SpriteStackGpuRenderer.renderScene`: a core
  `SpriteStackScene` painted on the GPU with the scene's own camera,
  projection, culling and slice LOD; stats in `lastSceneStats`. Picking stays
  on `SpriteStackScene.objectAt`.
- `SliceQuadBatch.addStack` honours `SpriteStackAnchor` (footprint centre).
- Scene mode does not draw sky, ground, outline, shadow, cutout, roll, cut or
  motion yet.
