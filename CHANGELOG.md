## 0.23.0 — 2027-01-01

**Cheaper per-frame scene work: the camera caches its transforms and large
depth sorts skip pairs that cannot overlap.** No public API changed — same
order, same tie-breaks, same rendered frames.

- `SpriteStackCamera` reuses its eye and basis until `yaw`, the clamped
  `pitch`, `distance` or `target` changes; `zoom` still applies immediately.
  `depthOf`, `horizontalOf` and `verticalOf` no longer build an intermediate
  point, and `sortSpriteStackDepth` allocates less per overlapping pair.
- `sortSpriteStackDepth` moved to its own `part` file and, from 1024 entries
  up, sweeps the screen in horizontal bands so pairs separated on `y`. It is
  still exported from the same library, and a pair that crosses a band
  boundary is carried into the next one, so the resulting order is identical
  to the single sweep. Small or vertically dense scenes keep the single sweep.
- `SpriteStackWidget` reuses its ticker instead of creating one per spin
  restart — `spin: 2 → 0 → 2` threw before. Widgets showing the same stack now
  share one pending height measurement, and the temporary image is released
  even when the pixel readback throws.

## 0.22.0 — 2026-12-29

**Depth order now follows the props' world boxes**, and **`objectAt` picks by the
sprite's own pixels**.

### Sorting: `sortSpriteStackDepth`

Two separated props whose projected bounds overlap used to be ordered by
centre depth alone. A long wall's centre can sit behind a small prop while its
near end is in front, so the wall drew on top of it. `paint` now refines the
centre-depth order with world-space box constraints for every overlapping
pair: a pair that separates on one of the two boxes' yaw axes or on `z` is
ordered along it, ambiguous pairs keep centre depth, and cycles break
deterministically in centre-depth order.

`sortSpriteStackDepth(entries, eye:, objectOf:, projectionOf:, groundShadowOf:)`
is exported so a custom layer can use the same order; the GPU batch uses it
too, so its depth bands now match the core's painter order. Groups, billboards
and rolled props keep the centre-depth fallback, and a ground shadow still
sorts as the farther entry of its own prop.

### `objectAt` is pixel-perfect by default

`objectAt` now samples the source alpha at the projected slice coordinates, so
the transparent corners of an atlas no longer swallow the click, and among
overlapping hits it preserves the resolved depth order (same order as `paint`).
Groups and stacks whose pixels cannot be read (built from an image) fall back
to the projected bounds.

- `pixelPerfect` (default `true`) — `false` restores the rectangular test.
- `hitSlop` (default `3`, canvas pixels) — accepts a pixel within that radius,
  testing two rings around the tap; an exact hit wins.
- `where` — filters props before the test (skip the floor, pick only NPCs).

A non-zero `padding` or `object.pickPadding` keeps the rectangular test for
that prop, so existing paddings behave as before. **Migration:** pass
`pixelPerfect: false` for a target that should stay clickable across its whole
bounding box.

- Tests: a long wall over a counter from outside and inside, rotated walls over
  an orbit, picking through transparent corners at 24 yaws, hit slop on a small
  target, `where:`, and the rectangular fallback.

## 0.21.0 — 2026-12-28

**The ground shadow now spreads with height instead of shrinking**, and the
knob is renamed to match.

### Breaking: `shadowHeightSpread` replaces `shadowHeightFalloff`

`SpriteStackSceneObject.shadowHeightSpread` (`0` by default) scales the ground
shadow **up** with height:

- size × `f`, where `f = 1 + z * shadowHeightSpread`;
- `shadowColor`'s alpha ÷ `f`.

At `0.01`, a helicopter 50 units up casts a shadow 1.5× as wide at two thirds
of the opacity — the soft, spreading penumbra of a thing high off the floor,
instead of the old `1 / (1 + z * k)` that shrank and lightened it. The old
name described the old direction, so it went with it.

Migration is the rename: `shadowHeightFalloff:` → `shadowHeightSpread:` with
the same value. There is no shrinking mode any more — a game that wants that
look can bake its own with `render(shadow: SpriteStackShadowMode.only)` and
scale it. `anchor: prop` still ignores the field (byte-identical frames) and
the default `0` keeps every shadow exactly as it was.

- `projectGroundShadow` carries the spread in its scale; the GPU renderer
  reads the same projection, so it follows for free.
- `shadowHeightSpread` is still applied to the shadow's own depth-sort entry and
  its bounds, so spread shadows sort and cull correctly.
- Tests renamed and flipped: spread widens (bounds grow) and fades (peak
  green drops); still ignored for `anchor: prop`; still hashed by the
  still-frame cache.

## 0.20.0 — 2026-12-27

**Shadows that stay on the ground**, and **one enum instead of shadow booleans**.

### Added

- **`SpriteStackShadowAnchor`** (`lib/src/sprite_stack_scene.dart`, exported) —
  `prop` (the default: the shadow travels with the body, unchanged) and
  `ground` (the shadow is cast at the prop's `x`/`y` with `z = 0`).
- **`SpriteStackSceneObject.shadowAnchor`** and
  **`.shadowHeightFalloff`** (`0` by default). With `f = 1 / (1 + z * falloff)`
  the ground shadow is drawn at `f` of its size and `shadowColor`'s alpha is
  reduced by the same factor, so a helicopter shrinks and lightens as it
  climbs. The ground shadow keeps the ground's pitch (it does not flatten with
  the body) and is its own depth-sort entry, so a nearer prop still covers it.
- **`SpriteStackScene.projectGroundShadow(object, size)`** — the projection the
  shadow is drawn with: ground point, depth, scale (with the falloff) and
  pitch. The GPU renderer reads it for parity.
- **`SpriteStackShadowMode`** (`lib/src/sprite_stack.dart`, exported) — what a
  draw call makes of a prop and its shadow: `none` (prop alone), `cast` (prop
  with its projected ground shadow — the default) and `only` (the ground
  shadow alone: no slices, no outline). A shadow-only software pass sizes its
  buffer to the footprint (no lift stack), so it is the cheap half of the prop.
- Tests: shadow stays on the ground while the body lifts; falloff shrinks and
  fades; falloff is ignored for `anchor: prop` (byte-identical); the shadow
  sorts behind a nearer prop; `shadow: only` draws only the footprint on both
  rasteriser paths; `none` draws the same pixels as the old `shadow: false`;
  the still-frame cache hashes the two new fields.

### Breaking: `shadow` is now a `SpriteStackShadowMode`, not a `bool`

Every `shadow:` parameter that used to be `true`/`false` now takes the enum,
and the temporary `shadowOnly` flag is gone — it existed only for one release
and `only` says the same thing in a type that cannot spell "nothing at all".

| where | before | after |
| --- | --- | --- |
| `SpriteStack.render`, `.renderComposite`, `.boundsFor`, `.bake`, `.bakeImage` | `shadow: true` / `false` | `shadow: SpriteStackShadowMode.cast` / `.none` |
| `SpriteStackGroup.render`, `.boundsFor` | same | same |
| `SpriteStackSceneObject.shadow` | `bool` | `SpriteStackShadowMode` |
| `SpriteStackPainter`, `SpriteStackWidget`, `BakedSpriteStack`, `SpriteStackTurntable`, `SpriteStackImageTurntable`, `SpriteStackGroupImageTurntable` | `bool` | `SpriteStackShadowMode` |

Nothing else changes: omitting `shadow` still draws the prop with its shadow,
and `none` draws the exact same pixels the old `shadow: false` drew. The scene
keeps its own boolean switches (`drawShadows`, `SpriteStackQuality.shadows`),
because those are a plain "allow shadows" toggle for the whole scene.

## 0.19.0 — 2026-12-26

Additive release: **pixel-art cutout**. The scene cutout can now write its hole
as an ordered dither instead of a soft gradient, so the window matches pixel art
the same way `SliceCut` already does.

### Added

- **`SpriteStackCutoutStyle`** (`lib/src/sprite_stack_cutout.dart`, exported) —
  `soft` (the default, unchanged) and `pixel`. In `pixel`, the radial ramp the
  gradient uses is quantised on a grid of `pixelSize` (device pixels, rounded to
  a whole pixel) cells with the 4×4 Bayer matrix `bayer4x4`: every cell is
  either cut or kept, giving a solid core and a checkerboard rim, with no
  blended alpha.
- **`SpriteStackSceneCutout.style`** and **`.pixelSize`** — the cell grid and the
  window centre snap to the cell, so the dither stays anchored to the screen
  instead of swimming as the subject walks; `feather` keeps its meaning (the
  fraction of the radius that thins out). Only `mode: hole` uses the style.
- The mask is a `Path` of horizontally merged cells, cached per
  radius/feather/cell/Bayer phase, so a cut prop still costs one draw call.
- `CutoutScreen` in the example toggles the edge from the app bar and shows a
  `cell` slider in pixel mode.
- Tests: the dithered ring has no blended pixels, the core is fully cut, and the
  still-frame cache keys on the style.

## 0.18.0 — 2026-12-24

Additive release: **procedural stacks**. A top-down footprint, extruded into
slices and painted face by face, so a box, a cylinder, a counter or a wall of
any shape no longer needs an authored strip.

### Added

- **`SpriteStackPlan`** (`lib/src/sprite_stack_plan.dart`, exported) — the
  footprint an extrusion is cut from, one byte per cell, `x` left to right and
  `y` far to near. Coordinates are trimmed to the shape; `isSolid`, `width`,
  `depth` and `solidCount` read it:
  - `SpriteStackPlan.rect(width:, depth:)` — a box or a slab;
  - `SpriteStackPlan.ellipse(width:, depth:)` and `.circle(diameter:)` — a
    cylinder or an elliptical column;
  - `SpriteStackPlan.path(points, width:, closed:)` — a stroke `width` cells
    thick with round joins: a wall, a corridor, or a room's four walls with
    `closed: true`;
  - `SpriteStackPlan.polygon(points)` — a filled polygon, even-odd rule;
  - `SpriteStackPlan.fromMask(mask, width:, depth:)` — your own mask.
- **`SpriteStackMaterial`** (`lib/src/sprite_stack_extrude.dart`, exported) —
  how the faces a plan exposes are painted. One `front` colour is enough: `top`,
  `side` and `back` default to it mixed towards white and black (`topColor`,
  `sideColor`, `backColor`), so a single colour already reads as a volume.
  `frontPaint`, `topPaint`, `sidePaint` and `backPaint` paint a face per pixel
  (`Color Function(int u, int v)`) for tiled art, wainscots and patterns. A cell
  inside the shape takes the colour of the nearest face, so the pixels the
  sampler reads just behind an exposed edge never reveal another face.
- **`SpriteStack.extrude(plan, height:, material:)`** — sees the plan up through
  `height` slices, one per art pixel, painting the faces it exposes. The result
  is an ordinary stack: outline, shadow, cutaways, atlases, the collision volume
  and both renderers treat it like an authored asset. The strip is one image
  `height * plan.width` px wide — keep that under the texture limit (4096 is the
  safe cap), splitting a long wall into a few stacks when it does not fit.
  **`SpriteStack.box(...)`**
  and **`SpriteStack.cylinder(...)`** are the same call with the rectangle and
  the disc plans.
- **`SpriteStack.fromPixels(pixels, width:, height:, sliceCount:)`** — builds a
  stack straight from its RGBA strip, the constructor the extrusion paints into
  and the one any procedural generator needs. It validates the buffer and the
  slice count like `decode` does.
- **`extrudePixels(plan, height:, material:)`** — the raw strip
  (`SpriteStackExtrusion`), for a tool that wants the pixels without an image.
- Docs: a "No art: extrude a shape" section on Creating Assets and a "Procedural
  stacks" table in the API reference; `test/scene_preview_test.dart` renders a
  café corner and the primitives on their own (`extrude_cafe.png`,
  `extrude_shapes.png`).
- Tests: plan masks (rect, ellipse, path, closed path, polygon), face painting
  (front, side, back, top and the per-pixel paints), transparent cells, the
  footprint mask and the collision volume, and the argument validation.

## 0.17.1 — 2026-12-23

- **Collision queries reuse the resolved body per prop.** `collisionBodyOf`
  keeps the last `SpriteStackCollisionBody` on the object, keyed by the exact
  inputs it is built from — stack, position, yaw, scale, spacing and collider
  reference. The key holds the values, not a hash, so there is nothing to
  invalidate by hand and a body cannot go stale: moving, turning, rescaling,
  re-stacking or replacing the collider misses on the next query and rebuilds.
  `collisionBodies()`, `move`, `blocks`, `collisionsAt`, the raycasts and
  `hasLineOfSight` all build from it, so a frame with several queries no longer
  redoes the yaw trigonometry and allocates a body for every unchanged prop on
  every query. The scan itself is still linear (a spatial index is still on
  the roadmap); what changed is the per-prop work inside it.
- **Benchmark: the collision cost is now printed by the perf test.** 210
  collidable props in a grid, 10 `collisionBodies()` per frame (cached vs
  every prop moved), one swept `move` and 10 `hasLineOfSight` rays.
- Tests: the cached body is the same object while the prop is unchanged and is
  rebuilt when position, yaw, scale, spacing, stack or collider change.

## 0.17.0 — 2026-12-23

Additive release: an animation state machine with frame events and playback
directions, and collision layers on every collision query.

### Added

- **`SpriteStackStateMachine`** (`lib/src/sprite_stack_state_machine.dart`,
  exported) — drives a `SpriteStackAnimator` through named states with guarded
  transitions:
  - `addState(name, {clip, speed, reverse, restart})`: the state's clip
    (default: the state name) and how it plays; entering a state sets the
    animator's `speed` / `reverse` and calls `play(clip)`.
  - `addTransition(from, to, {when, onTrigger, onComplete})`: `when(machine)`
    reads parameters (`setParameter`, `isTrue`, `number`), `onTrigger: 'name'`
    fires on `trigger('name')` (one-shot, cleared at the end of the update),
    `onComplete: true` fires when a non-looping clip finished. First match in
    declaration order wins; at most one transition per update.
  - `update(dt)` steps the animator then applies the transition. It implements
    `SpriteStackFramePlayer`, so `object.animation = machine` lets
    `scene.update(dt)` drive it and both renderers draw `stack` / `frame`.
- **`SpriteStackClip.events`** (`Map<int, String>`, clip-local frame index) and
  **`SpriteStackAnimator.onEvent`**: named frame events fired as the clock
  crosses the frame, walking every frame a long `dt` skipped instead of only
  the landing one (`onFrame` still reports the landing frame only). Fires
  backwards with `reverse` and both ways on a `pingPong` clip.
- **`SpriteStackAnimator.speed`** (rate multiplier, default `1`) and
  **`.reverse`** (default `false`): globals on the clock, so both renderers
  inherit them. A reversed loop starts on frame 0 then walks back; a reversed
  one-shot starts on its last frame and counts down to its first.
- **Collision layers**: `SpriteStackCollider.layer` (bitmask, default `1`) and
  a `mask` argument on `SpriteStackScene.move`, `blocks`, `collisionsAt`,
  `raycast`, `raycastGround`, `hasLineOfSight`, `collisionBodies` and
  `SpriteStackCollisionTracker.updateAt`. A body is seen when
  `(mask & body.layer) != 0`; the default mask is every bit set
  (`kSpriteStackAllCollisionLayers`), so scenes that never use layers behave
  exactly as before. `SpriteStackCollisionBody.layer` carries the bits.
  `kSpriteStackDefaultCollisionLayer` is the default `1`; a layer of `0`
  belongs to nothing.

### Notes

- The state machine's `onComplete` reads `SpriteStackAnimator.isFinished`: when
  a machine drives an animator, do not also set `animator.onComplete` to hand
  over clips yourself — the callback would switch clips before the machine
  sees the finished clip.
- `SpriteStackAnimator.update` is not called twice: drive the machine (or
  assign it to `object.animation`), not both.

## 0.16.0 — 2026-12-22

Additive release: `shadowOffset` — where the light throws the ground shadow.

### Added

- **`SpriteStack.render(..., shadowOffset: Offset)`** (art pixels, default
  `Offset(2, 3)`): the ground shadow is drawn that far from the prop's ground
  point, and nothing else moves. Same parameter on `renderComposite`,
  `SpriteStackGroup.render`, `bake`, `boundsFor` (its `dy`), `SpriteStackPainter`
  / the widget, `BakedSpriteStack` turntables and the image turntables. The
  default is pixel-identical to 0.15.0 on every path — the software rasterizer
  only widens its buffer when the offset asks for more room.
- **`SpriteStackScene.shadowOffset`** (default `Offset(2, 3)`) and
  **`SpriteStackSceneObject.shadowOffset`** (`null` = use the scene's): one
  light for the whole scene, or a prop that catches it differently. The
  still-frame cache hashes both, so animating the offset repaints and leaving
  it alone still caches.

### Notes

- The shadow is the prop's ground silhouette **translated**, not stretched: a
  few art pixels each way reads as a sun changing direction, a long offset
  reads as a detached blob. That is the honest limit of this pass — no
  projected or stretched shadow yet.
- Docs: the parameter in `render`'s docs, the scene guide, the API reference
  and the runtime skill.

## 0.15.0 — 2026-12-22

Additive release: the particle snapshot exposes its fade fractions, so a
renderer that is not a `Canvas` can reproduce the fade-out of a stack
particle.

### Added

- **`SpriteStackParticle.fadeIn` / `.fadeOut`** — the fractions passed to
  `emit`, carried by the snapshot (default `0` when a snapshot is built by
  hand). A pixel particle folds them into `color`'s alpha; a stack particle
  dissolves its top slices over `fadeOut` instead, and drawing that needs the
  fraction. The GPU renderer does exactly that.

### Notes

- Nothing else changes; `SpriteStackParticle` has the same fields as before
  plus these two.

## 0.14.0 — 2026-12-22

Additive release: `SpriteStackParticleSystem` — pooled particles in a scene.

### Added

- **`SpriteStackParticleSystem`** — a fixed `capacity` of particles in typed
  arrays, a seeded `math.Random`, `gravity`, `drag`, `paused` and `clear()`.
  `emit(position:, count:, velocity:, scatter:, spread:, radius:, life:, size:,
  endSize:, color:, endColor:, fadeIn:, fadeOut:, spin:, stack:, frame:, ...)`
  spawns one particle or a burst; a continuous emitter is `emit` in an
  accumulator over `rate * dt`. A full pool recycles its oldest slots
  round-robin. `particleAt(i)` returns a `SpriteStackParticle` snapshot (tests,
  tooling).
- **Two particle kinds in one pool.** Pixel particles (the default) are
  squares of `size` art pixels tinted by `color` → `endColor`, snapped to the
  art-pixel grid — no atlas, no image. Stack particles pass a `SpriteStack`
  (+ `frame`): drawn like a tiny prop at the camera's yaw, `size`/`endSize` as
  the art scale, and they dissolve slice by slice (`SliceCut`) during the
  fade-out instead of lowering an alpha.
- **`scene.particles`** — the scene advances the system in `update(dt)` and
  paints it in depth order with the props (`beginFrame` / `paintFarTo`), so
  smoke behind a house is occluded by it. `scene.stats.particles` counts the
  last frame; the still-frame cache hashes the system's `revision`, so a paused
  system still caches and a moving one never replays a stale frame.

### Notes

- Nothing changes for scenes without a particle system.
- Docs: a Particles section in the README and the scene guide, rows in the API
  reference, the runtime skill's new Particles section.

## 0.13.0 — 2026-12-22

Additive release: `SpriteStackScene.fitCamera` — the diorama overview camera.

### Added

- **`scene.fitCamera(points, size, {yaw, pitch, margin, distance})`** — frames a
  whole scene the way a diorama is shot and returns the zoom (also sets
  `scene.zoom`): it points the camera from `yaw` / `pitch`, solves the target pan
  so the projected bounds of `points` sit in the middle of the frame, and sets
  the zoom to the largest value that keeps every point `margin` pixels inside
  the target. Works for any target shape, so the same scene frames a square, a
  portrait phone or a wide window.
- **The distance it picks is the point.** The projection scales a prop by
  `zoom * distance / depth` and takes its elevation from the eye
  (`atan2(height, horizontalDistance)`) — so a camera close to a wide scene drew
  the near props bigger and with a steeper roof than the far ones. Identical
  props looked crooked against each other and a travelling chase camera changed
  their shapes as it passed (13% scale and roof spread across a 500-unit town at
  distance 2000, 26–34° of elevation at 520). `fitCamera` pulls the eye back to
  400 × the bounds radius (or the `distance` you pass), where the spread is
  under 0.5% and the scene reads as the parallel projection its grid is laid out
  for. The scale at the target is `zoom` whatever the distance, so the framing
  does not change.
- `pitch` and `yaw` defaults match `SpriteStackCamera.orbit`; `distance: null`
  means "solve it", an explicit value keeps the old lens if that is what you
  want (a car chase can use the depth).

### Notes

- `points` are the points that must stay visible: the corners of the terrain
  and the top of every prop. Nothing about the projection or the painter
  changed; existing scenes are untouched.
- `SpriteStackCamera`, `SpriteStackFollowCamera` and the GPU package pick the
  helper up unchanged — the GPU example uses it for its Village page.

## 0.12.0 — 2026-12-22

Additive release: `SpriteStackGroup` in a scene.

### Added

- **`SpriteStackSceneObject.group`** — a prop can now draw a
  `SpriteStackGroup` (parent plus children: steering wheels, a turret, a rotor)
  as one object. Pass the group in `group` and its parent in `stack`
  (`SpriteStackSceneObject(stack: chassis, group: car, ...)`); the two must be
  the same stack.
- **What the scene does with the group.** `projectObject` (and with it culling,
  `objectAt` picking and the cutout window) uses
  `SpriteStackGroup.boundsFor`, so a child that sticks out of the body is
  inside the prop's box. `paint` calls `SpriteStackGroup.render` — one strip,
  one outline ring, one union shadow — and `stats.slicesTotal` /
  `slicesDrawn` count the parent's slices plus every visible child's. With
  `cacheStillFrames` the key covers the children (identity, offset, elevation,
  yaw, scale, frame, visibility), so steering a wheel records a fresh frame.

### Notes

- `scene.update(dt)` does not swap `stack` for a grouped prop (the group owns
  its parent); its animation still drives `frame`. Setting `stack` on a grouped
  prop trips an assertion in debug builds.
- The collision volume still comes from the parent stack alone — give a grouped
  prop an explicit `SpriteStackCollider.size` when the children are what the
  player bumps into.
- `SpriteStackGroup` is unchanged; nothing breaks for flat-path users. The GPU
  package picks this up in 0.10.0.

## 0.11.1 — 2026-12-20

Example and docs release; no library code changed.

- `example/`: new **Hero** screen — an animated character on one 12-frame atlas
  (`sprites/hero/frames.png`, 30 slices of 24×24) played by a
  `SpriteStackAnimator` whose two `SpriteStackClip`s take frame ranges of the
  same stack: `idle` on frames 0–3 (0.16 s per frame) and `run` on frames 4–11
  (0.07 s). The hero runs back and forth across the plate and faces the camera
  when stopped. `sprites/hero/make_frames.py` builds the asset from a small
  voxel rig (breathing idle, eight-frame run cycle with knees and arm swing);
  the screen has a widget test at four phone/tablet sizes.
- Docs: the animation guide points at the hero demo for the multi-clip setup.

## 0.11.0 — 2026-12-20

Additive release: the capsule sweep in `scene.move` / `scene.blocks` and the
multi-clip animation API. `SpriteStackSceneObject.animation` is now typed
`SpriteStackFramePlayer?` — both `SpriteStackAnimation` and `SpriteStackAnimator`
implement it, so assigning either still compiles — and `stack` became mutable
(setting it drops the cached collision volume).

### Added

- **Characters with several animations: `SpriteStackAnimator` + `SpriteStackClip`.**
  A `SpriteStackAnimation` plays one stack's frames; a character needs several —
  idle, run, attack. A `SpriteStackClip` is one clip: a stack (its own strip,
  or a frame range of a shared sheet with `firstFrame:` / `frameCount:`) plus
  `frameDuration`, `loop` and `pingPong`. A `SpriteStackAnimator` holds named
  clips and the playback state of whichever is active: `play(name)` switches
  (the new clip starts from its first frame; calling `play` with the running
  clip only resumes it, `restart: true` rewinds, a finished non-looping clip
  restarts), `update(dt)` advances it, `stack` and `frame` are always the pair
  to draw, `onComplete(clip)` fires once for a non-looping clip (hand over to
  `idle` there), `onFrame` reports the absolute frame and `stacks` lists the
  distinct strips for `SpriteStackAtlas.pack`.
- **`SpriteStackFramePlayer`**: the interface `SpriteStackAnimation` and
  `SpriteStackAnimator` both implement, and what `SpriteStackSceneObject.animation`
  now takes, so a scene prop can be driven by either.
- **`SpriteStackSceneObject.stack` is mutable** (getter/setter; setting it
  drops the cached collision volume, rebuilt from the new stack on demand) and
  `scene.update(dt)` points a prop at its player's stack when the active clip
  changed stacks. One prop can now play different animation strips in a scene:
  `object.animation = animator` is enough; the collider, picking and projection
  follow the current stack. A plain `SpriteStackAnimation` still works and
  never changes the stack.
- **Capsule sweep in `scene.move` / `scene.blocks`: `capsuleAxis:`.** A long
  body no longer collides with a circle that only matches its middle: pass the
  vector between the two cap centres (`forward * (length - 2 * radius)`) and the
  sweep runs a capsule — the centre line `position ± capsuleAxis / 2` rounded by
  `radius` at both ends. Both ends slide along a wall and round a corner like a
  circle does, the same substeps and broad phase apply, and `bounds` keeps the
  capsule inside by its bounding circle (`radius + capsuleAxis / 2`).
  `SpriteStackCollisionBody.resolveCapsule(from, to, radius)` is the half the
  query is built on: the closest pair between the centre line and the box
  decides the push, and a line crossing the box steps out sideways (along the
  box axis or the segment's normal, whichever is shorter). `Offset.zero` keeps
  the old circle path exactly.

## 0.10.0 — 2026-12-19

No breaking changes: the additions are additive, and the one behaviour change
is the default ground shadow tint noted under Changed.

### Added

- **`SpriteStackAtlas.pack(stacks)`: many stacks in one texture.** Every
  cross-section of every frame of every stack is laid out in a single
  `ui.Image` (`sliceRect(stack, slice:, frame:)` returns the source rectangle,
  `rgbaPixels` the buffer for a GPU upload); slices are packed individually, so
  a strip wider than `maxWidth` still fits — the 70-slice grandstand (8400 px)
  becomes 70 rectangles. Transparent `padding` separates the slices, a stack
  listed twice is packed once, and `maxWidth` / `maxHeight` (4096 both) raise a
  `StateError` when the set does not fit. Data only: no engine, web-safe, useful
  to any batched renderer (`drawAtlas`, a GPU atlas). Stacks built with
  `fromImage` have no readable pixels and throw a `StateError`.
- **Read-only pixel access on `SpriteStack`: `rgbaPixels`, `sliceBoundsFor` and
  `footprintMaskFor`.** `rgbaPixels` is the raw RGBA atlas the software
  rasterizer already keeps (`null` for a `fromImage` stack), `sliceBoundsFor`
  is the tight opaque rectangle of one cross-section (the box a GPU renderer
  emits as a quad) and `footprintMaskFor` is the ground footprint as a mask of
  one byte per art pixel — the same union of slices the shadow projects. They
  are additive and exist so a custom renderer or atlas packer does not have to
  re-read the image.
- **`SpriteStackGroupImageTurntable`: a group baked per pose (body yaw ×
  steering).** A `SpriteStackGroup` merges the chassis and its `SpriteStackChild`
  parts into one buffer — one outline, one shadow — but a child has its own
  `yaw`, so a plain turntable is not enough: the front wheels of a car turn
  while the body keeps its heading. The new cache is a grid of `buckets` yaws
  times `steerBuckets` steering angles from `-steerLock` to `+steerLock`, each
  pose rasterised once into a `ui.Image` (`warmUp()`, `draw(canvas, position,
  yaw, steer)`, `imageFor`, `paintBounds`, `dispose`). Both axes are quantised
  — pixel art hides a few degrees — so a steered car still costs one
  `drawImageRect` per frame, and an unbaked pose falls back to a live
  `group.render`. The children are mutated while baking (their `yaw` is set per
  steering bucket) and left straight afterwards.
- **`SpriteStackImageTurntable` gained the hooks a game needs around the bake:**
  `footprint` (the ground-slice box), `paintBounds(yaw)` (everything the stack
  paints at that yaw, relative to the draw position — for culling against the
  body instead of the footprint), and `bakeYaw(yaw)` to rasterise a single
  bucket for props that never turn. A platform that cannot rasterise a
  `Picture` now stops baking instead of failing, and `draw` stays on the live
  render path.
- **`clipGroundPolygonToRect` and `clipGroundSegmentToRect` are public.** They
  were internal helpers of the scene's ground pass: Sutherland–Hodgman and
  Liang–Barsky clipping of already-projected ground geometry against the
  viewport, which bounds coordinates that a point just in front of the near
  plane projects millions of pixels away. A custom renderer (the GPU package)
  can now clip its own floor the same way instead of reimplementing it.

### Changed

- **The default `shadowColor` is black at 33% alpha (`0x55000000`), not the
  light grey (`0xFFBAC6D4`).** The grey was tuned for the example app's pale
  cards, and on a dark scene (a circuit, a night sky) it painted a pale patch
  beside every prop instead of a shadow. A ground shadow is a shadow, so the
  default is now a dark translucent tint that reads on either ground; a demo
  that wants the old light grey passes it explicitly — the example app does,
  with `kDemoShadow` in `example/lib/demo_shadow.dart`.

### Fixed

- **`SpriteStackWidget` no longer twitches when its stack is swapped for a new
  instance.** A palette swap (`withPalette` / `withHueShift`) returns a new
  `SpriteStack`, and `didUpdateWidget` dropped the measured silhouette height
  until that stack had been measured: for a frame or two the body was centred
  with the slice-box estimate (`heightFor`, transparent padding included), so
  it dipped and came back — a visible jump on every livery change. The last
  measurement is now kept until the new one arrives.

### Performance

- **Software rasterizer rewrite.** Pixels are packed into a reusable
  `Uint32List` (`0xAARRGGBB`) instead of four bytes per pixel, the scratch
  buffers for the buffer, outline and colour pass are reused across frames
  instead of being allocated per render, and the buffer is drawn as merged
  colour runs via a single `Vertices.raw` instead of one `drawPoints` call per
  colour. Trig is computed once per part instead of per slice and per mask
  sweep. Measured on CI (median, same runner pool): a single prop 0.51 → 0.50
  ms, `scene_paint_13_props_400_cells` 2.36 → 1.92 ms, 60 tiny props 18.27 →
  16.43 ms.
- **Ground cells and ground mesh batching.** Ground cells and the perspective
  ground now fill reusable typed buffers and go out as one `drawVertices` mesh
  per batch instead of a `drawPath` per cell, the cell grid is projected once
  per row instead of once per corner, the `ImageShader` is rebuilt only when its
  image, tiling or filter quality changes (and disposed when the ground goes
  away or the mode changes), and `_rasterCompositeMask` caches its trig.
  Measured on CI (median, same runner pool): 1,406 cells 0.38 → 0.08 ms, 5,625
  cells 1.34 → 0.20 ms, 22,500 cells 5.71 → 0.65 ms, 90,000 cells 21.97 →
  2.23 ms (about 10x).
- Benchmarks for `composite_group_render` and `ground_perspective_mesh` were
  added to `test/performance_test.dart`. Note: CI medians drift by ~40% between
  runner pools, so the numbers above were taken against a re-run of the same
  commit on the same pool.

## 0.9.0 — 2026-12-15

No breaking changes: everything below is additive.

### Added

- **`SpriteStackGroup` and `SpriteStackChild`.** A parent stack plus child
  stacks that move on their own: wheels that steer, a turret that aims, a rotor
  that spins. A child has its own `offset`, `elevation`, local `yaw`, `scale`
  and `frame`, is drawn through the parent's projection (`pitch`, `spacing`,
  `scale`), and is merged slice by slice into the parent's z order, so the
  group occludes like a single strip (one buffer, one outline, one shadow — and
  no child vanishing behind the body). Fields are mutable, so a loop animates
  one child without rebuilding the group; `children` is a plain list read on
  every render, so parts can be added or removed at runtime, and a child can
  carry a `name` to be found with `group.child('wheelFL')`. `boundsFor` returns
  the union of the group. Engine: `SpriteStack.renderComposite(...)` with
  `SpriteStackPart`. Example: **Stack group (children / wheels)** — the F1 car
  split into `f1_chassis.png` (front tyres cut out, rear pair kept) plus
  `wheel_front_left.png`/`wheel_front_right.png` by `sprites/car/make_wheels.py`,
  with only those two front wheels steered. The demo centres the envelope of a
  whole turn rather than the current yaw's bounds, so the car spins in place
  instead of bobbing as its projected box breathes.
- **`SpriteStackSceneCutout`.** Keeps the camera where it is and cuts through
  whatever covers the avatar: the window most isometric and open-world games
  use. It follows a subject (`subject`, or a fixed `center`), and each prop in
  front of it whose projected bounds touch the window is drawn in its own layer.
  `SpriteStackCutoutMode.hole` punches a soft disc out with `BlendMode.dstOut`
  so the avatar shows through; `SpriteStackCutoutMode.fade` drops the whole prop
  to `fadeOpacity`. Props behind the subject are never touched,
  `radius`/`feather`/`screenOffset`/`subjectHeight` shape the window, and
  `scene.stats.cutouts` reports how many layers the frame paid for.
  Example: **Scene cutout (hole / fade)**.
- **Sockets.** `SpriteStackSocket` names a point on a group's parent stack
  (`offset`, `elevation` — the same units as a child's own pose) and
  `SpriteStackGroup(sockets: {...})` takes a map of them. A child with
  `socket: 'wheelFL'` takes its placement from that socket instead of its own
  `offset`/`elevation`, `group.socket(name)` reads one back, and
  `group.socketPosition(name, yaw:, pitch:, scale:, spacing:, roll:, anchor:)`
  returns where a socket lands on screen, relative to the `render` position, so
  a game can hang exhaust, a muzzle flash, a dust ring or a damage number on
  the part it belongs to. Example: the group demo attaches its front tyres by
  socket and the **Sockets** toggle draws the projected points.

## 0.8.0 — 2026-12-12

No breaking changes: everything below is additive.

### Added

- **`SpriteStack.bakeImage(...)` → `BakedSpriteStackImage`.** Rasterises one
  frame into a `ui.Image` — a texture — instead of a `Picture`. A `Picture` is a
  display list: every replay re-executes its ops, including one `drawPoints` per
  palette colour, so the cost grows with the number of props. A texture is one
  `drawImageRect` whatever the slice or colour count, which is what makes a map
  with hundreds of props viable. The result carries the projected `bounds`,
  `destinationAt()` for culling, and `draw()` / `dispose()`.
- **`SpriteStackImageTurntable`.** The texture counterpart of
  `SpriteStackTurntable`: one baked image per yaw bucket, a shared `warmUp()`,
  and a live-render fallback until each bucket is ready.
- **Palette swap.** `SpriteStack.withPalette({argb: argb})` replaces exact ARGB
  values — the marker-colour workflow, for paint jobs, team colours, damage
  states or seasons. `SpriteStack.withHueShift(fromHue:, toHue:)` rotates a hue
  window instead, keeping each pixel's saturation and brightness, for art with
  no marker colours. Both return a new stack, rebuild the footprint masks, and
  leave the source untouched.

### Fixed

- **`bake()` bounds now include `roll` and `rollPivot`.** A rolled frame used
  to be culled with its unrolled envelope, so its corners could be clipped.
  `bakeImage()` uses the same corrected bounds.

### Docs and example

- **Roof cutaway demo.** `example/lib/cutaway_screen.dart` animates
  `SliceCut.top` over the house strip between the full stack, `17` (roof off,
  interior and furniture visible) and `7` (walls off, floor plan), with presets,
  a slider, a slice meter and drag-to-rotate. Linked from
  `docs/guide/animation.mdx` and the README cutaway section.
- **Palette swap demo.** `example/lib/palette_screen.dart` repaints the car with
  the three exact body ARGB keys (`withPalette`) and with a hue window
  (`withHueShift`), caching every variant. Linked from the README palette
  section.
- README, API reference, performance guide and the runtime skill document the
  image bake and palette swap.

## 0.7.0 — 2026-12-10

No breaking API changes: existing code keeps compiling. The scene fix below
does change how world-aligned props are oriented — see **Fixed**.

### Added

- **`SpriteStackWidget`.** A drop-in widget for plain Flutter. It centres the
  stack in whatever box it is given (measuring the rendered silhouette, not the
  slice box), can spin on its own ticker through `spin` (radians per second) and
  forwards every render parameter. The caller keeps ownership of the stack, so
  one stack can feed several widgets.
- **Perspective ground texture.** `SpriteStackGround.textureMode:
  SpriteStackGroundTextureMode.perspective` draws the whole floor as **one
  textured mesh** built from the ground plane's projection, so the texels land
  perspective-correct while the shader itself stays affine. Detail now comes
  from the image rather than the cell grid: `cellSize` stops mattering, the cost
  is one draw call, and the floor can reach the same texel density as the sprite
  art. It needs `SpriteStackGroundTexture.image` (built by `.image(...)` or
  `decode(...)`, which keeps the image); a texture with pixels only falls back
  to the mosaic. `fadeColor`/`fadeDistance` are per-cell and do not apply here.
- `SpriteStackScene.groundHomography(size)` exposes the same projective mapping
  as a `SpriteStackHomography` — useful for decals, shadows and anything that
  has to lie on the floor with the right skew. It agrees with `projectPoint` by
  construction (there is a test for it).
- `SpriteStackHomography`: a small 3×3 projective transform with `apply`,
  `inverse`, `multiplied` and `toMatrix4` for `ui.ImageShader`.
- `SpriteStackGroundTexture.filterQuality` (nearest keeps hard pixel edges, low
  smooths and mipmaps) and `SpriteStackGroundTexture.image(...)` for a texture
  decoded elsewhere.
- **World bounds.** `SpriteStackWorldBounds.rect(rect, softMargin:)` and
  `.circle(centre, radius, softMargin:)` describe a playable region, and
  `scene.move(..., bounds:)` keeps the body inside it — without turning the edge
  into a wall. A body may travel `softMargin` world units past the edge and is
  only clamped beyond that, so the caller can turn the distance into grass
  friction, a warning, damage or a countdown instead of a stop the player does
  not understand:
  - `SpriteStackWorldBoundsResult` reports `position`, `penetration`,
    `pushDirection`, `outside`, `clamped` and `band`. `bounds.constrain`,
    `bounds.contains` and `bounds.penetrationOf` work standalone, outside a
    move.
  - `SpriteStackMoveResult` gained `bounds`, `leftBounds` and `clampedToBounds`.
    Without `bounds` the move behaves exactly as before and `bounds` is `null`.
    `clampedToBounds` is about the move, not the final position: a move stopped
    by the edge ends *on* it, where `bounds.clamped` is `false` because the
    clamp already ran.
  - The region constrains the circle, not its centre, so the effective edge is
    pulled in by `radius`. It is applied at every substep and again after the
    props resolve, so the region always has the last word: a prop that straddles
    the edge can be overlapped, the world cannot be left.
- **Mosaic ground texture.** `SpriteStackGround.texture` takes a
  `SpriteStackGroundTexture` (raw straight-alpha RGBA, or `decode(ui.Image)`)
  and samples it once per painted cell, so a floor can be asphalt, sand or stone
  without subdividing anything. Each cell is still a single colour, which is
  what keeps it perspective-correct: the mosaic is exactly as detailed as
  `cellSize` allows, and `tileSize`, `offset` and `repeat` place the tile in
  world space. Transparent texels return `null`, so `fill`/`checker` show
  through and holes are possible. `colorAt` still wins, which is the layering
  order for a track: textured asphalt as the base, procedural kerbs and grass on
  top.
- `BoundsScreen` example: a circular track driven with WASD, a mosaic asphalt
  texture, kerbs and a visible world-bounds marker whose soft band the HUD
  reports live.

- **Vision in 3D.** Three queries answer "can it see me" against the same proxy
  boxes collision already uses, so a prop never needs a second collider set:
  - `SpriteStackScene.raycast(from, direction, maxDistance:, ignore:, ignoreAll:,
    stepHeight:)` is `raycastGround` without the plane constraint. `from` is used
    at its real height and the ray may point up or down, so a shot clears a low
    wall and a sentry looks over a crate. The hit keeps the `z` where it crossed
    the face.
  - `SpriteStackScene.hasLineOfSight(from, to, ignore:, ignoreAll:, stepHeight:)`
    is that ray wrapped to a point. The target's own body is solid, so pass it in
    `ignoreAll`; `stepHeight` keeps a walkable curb from breaking sight.
  - `SpriteStackScene.inFieldOfView(origin, direction, target, halfAngle:,
    maxDistance:)` is the cone, and pure geometry — compose it with line of sight
    for aggro.
- `SpriteStackCollisionBody.rayDistance3D(origin, direction, maxDistance:)`: the
  slab test with height as a third axis (`0 .. height`), returning `0` when the
  origin is inside and `null` on a miss.
- `SpriteStackScene.collisionBodies` and `raycast`/`hasLineOfSight` gained
  `ignoreAll`, which skips several props at once by identity.
- **Trigger volumes.** `SpriteStackCollider(trigger: true)` turns the proxy into
  something that is *reported* instead of resolved: `move`, `blocks`,
  `raycast`, `raycastGround` and `hasLineOfSight` pass straight through it,
  while `collisionsAt` and `SpriteStackCollisionTracker.updateAt` see it, and
  `body.trigger` tells the two kinds apart. That is a checkpoint, a boost pad or
  a damage zone without a second collision system. Triggers ignore `stepHeight`
  (a pad is meant to be driven over) and are drawn in their own colour by
  `paintCollisionDebug`. `collisionBodies` gained `includeTriggers` for the
  cases that need them.
- **`SpriteStackScene.update(dt)` and `scene.time`.** One call per frame does
  the upkeep a scene needs: it accumulates `time`, adds `dt` to every prop's
  `time` (which drives `StackMotion` sway) and steps each prop's
  `SpriteStackSceneObject.animation`, copying the current frame into
  `object.frame`. Screens no longer have to wire a ticker just to keep sway and
  frame playback running.

### Changed

- `SpriteStackGround.colorAt` may now return `null`, meaning "use the texture
  (or `fill`/`checker`) for this cell". A function that always returns a colour
  is still assignable, so existing code is unaffected; the return type merely
  widened from `Color` to `Color?`.

### Fixed

- **Props no longer spin as the camera travels past them.** A world-aligned
  prop's sprite yaw used to come from the eye-to-prop ray. A follow camera that
  only *moves* changes that ray continuously, so scenery rotated even when the
  camera was not turning — a house visibly spun as the subject drove past it,
  and a prop slipping behind the subject (close to the eye) swept through nearly
  a right angle. The yaw now comes from the camera's orientation
  (`camera.yaw - object.yaw + π`): translating the camera moves props across the
  screen without turning them, while orbiting still turns them with the ground
  plane. This replaces the old footprint-fit nudge as well: it was the same
  per-prop ray in disguise.
- **Distant props foreshorten with distance.** Sharing the camera's pitch kept a
  house across the map showing its whole roof. A world-aligned prop now takes
  its pitch from its own elevation to the eye, so it closes up as the camera
  pulls away; a billboard keeps the camera's pitch, since it faces the screen.

## 0.6.0 — 2026-11-29

No breaking changes: every change below is additive.

### Added

- **`SpriteStackGround.followCamera`.** Recentres the painted ground window on
  the camera's eye, in whole cells, so a floor has no visible edge however far a
  follow camera travels. Before this, an anchored plane (`-extent..extent` around
  the origin) ended *inside* the frame once the camera passed it: the backdrop
  showed through as a wedge that swept in and out as the subject moved, which
  reads as flicker. The recentre snaps to whole cells, so the checker stays
  locked to world coordinates and nothing slides. Keep `fadeDistance` at or below
  `extent` so the boundary is fully faded when it comes into range.
- **Picking and pointing.** Three queries that turn a canvas position into
  something gameplay can act on:
  - `SpriteStackScene.groundPointAt(screen, size)` is the inverse of
    `projectPoint` on the ground plane: the world point at `z = 0` under a tap,
    or `null` above the horizon. This is what makes tap-to-walk possible.
  - `SpriteStackScene.objectAt(screen, size, padding:, ignore:)` returns the
    prop drawn under a tap, picking the nearest one to the camera when bounds
    overlap. `padding` grows or shrinks the hit rectangle in art pixels.
  - `SpriteStackScene.raycastGround(from, direction, maxDistance:, ignore:,
    stepHeight:)` returns a `SpriteStackRayHit` for the first collider a ground
    ray enters — melee reach, interaction range, aggro radius or line of sight.
- **Configurable pick area.** `SpriteStackSceneObject.pickPadding` tunes one
  prop's hit rectangle in art pixels (negative shrinks it), and
  `objectAt(padding:)` applies a scene-wide value on top. Both scale with the
  prop, so a target feels the same at any zoom.
- `SpriteStackCollisionBody.rayDistance(origin, direction, maxDistance:)` exposes
  the slab test for one oriented box. A ray that starts inside returns `0`.
- **Collision identity.** `SpriteStackSceneObject.userData` is a free slot for
  your model, entity or id, and every body resolved by the scene now carries the
  prop it came from as `SpriteStackCollisionBody.object`. A hit tells you *which*
  prop it was, not just where the box is. `SpriteStackMoveResult` gained
  `hitObjects` (deduplicated) and `firstHit`.
- **`SpriteStackScene.collisionsAt(position, radius:, ignore:, stepHeight:)`.**
  The same overlap test as `blocks()`, but it returns the bodies and their props
  instead of a `bool`, for "what am I standing inside right now" queries.
- **`SpriteStackCollisionTracker` / `SpriteStackCollisionReport`.** Feed it the
  bodies from `move()` or `collisionsAt()` once per frame and it reports
  `entered`, `stayed` and `exited` props. It stores one identity set per
  character, so it costs nothing per prop, and bodies built by hand (no
  `object`) are ignored.

### Fixed

- **Ground geometry no longer projects to coordinates that overflow the
  rasteriser.** With `followCamera` on, cells and grid lines sit right next to
  the eye. A corner clipped at the near plane still projects millions of pixels
  away, and a path or stroke at that magnitude overflows the rasteriser's fixed
  point — visible as pale wedges and streaks that flicker over the floor as the
  camera moves. Both are now clipped in screen space first, which keeps every
  coordinate on the canvas and is exact for the visible region.
  A camera anchored at the origin never got past ~1.9k px, which is why this
  only showed up with `followCamera`.
- **The checker stays on the grid lines when `extent` is not a whole number of
  cells.** The window origin is snapped to the cell grid instead of shifting the
  anchored origin by the eye: `2400 / 90 = 26.67` used to leave every checker
  square 30 units off the lines in the chase demo.
- **Projected bounds were offset from the drawn sprite when the anchor was not
  `bottomCentre`.** `SpriteStack.boundsFor` added the anchor translation to the
  ground point instead of subtracting it, which moved the rectangle by twice the
  shift in the opposite direction: for `SpriteStackAnchor.footprintCentre`, the
  one the scene uses, the box sat above the art by roughly a slice depth. Culling
  and, more visibly, `objectAt` picking inherited the error — clicking the base
  of a prop (the wheels of a car) missed it while the empty air above it
  registered. Both the plain and the `roll` paths are corrected.

## 0.5.0 — 2026-11-28

### Migration from 0.4.x

- **`SpriteStackSceneObject.position` now means the centre of the ground
  footprint**, not its camera-facing edge. `SpriteStackScene` draws every prop
  with the new `SpriteStackAnchor.footprintCentre` pivot and centres
  `collisionBodyOf` on the same point, so sprites and collision boxes coincide
  from any camera angle. Props keep their look but their world position moves by
  roughly half a footprint depth; if you had tuned spawn points against the old
  edge semantics, shift them by half the prop's footprint.
- **`SpriteStack.render`, `boundsFor` and `bake` take a new `anchor:`
  argument.** The default is `SpriteStackAnchor.bottomCentre`, the historical
  behaviour, so standalone rendering is byte-for-byte unchanged. Pass
  `SpriteStackAnchor.footprintCentre` when you want the sprite centred on
  `position` the way the scene does.
- `SpriteStackCollider.offset` is now measured from that footprint centre.

### Fixed

- **Props no longer drift across their own footprint when the camera orbits.**
  `SpriteStack.render` anchors a stack at the bottom-centre of the ground slice,
  and that edge is by definition the one facing the viewer: a scene that passed
  the projected ground point there re-read it as a different world spot for
  every camera yaw, so props slid by up to half their footprint depth (30–130 px
  in the diorama) and looked tilted against their collision boxes.
  `SpriteStack.render`, `boundsFor` and `bake` now take an `anchor`:
  `SpriteStackAnchor.bottomCentre` (the old behaviour, still the default) or
  `SpriteStackAnchor.footprintCentre`, which pivots on the centre of the opaque
  footprint. `SpriteStackScene` draws props with `footprintCentre`.
- `SpriteStackSceneObject.position` is now the centre of the ground footprint:
  `collisionBodyOf` centres the box there instead of half a slice depth forward,
  and `SpriteStackCollider.offset` is measured from that centre. The sprite and
  its collision proxy now coincide as the camera moves.
- `SpriteStack.footprintFor({frame})` exposes the union of the opaque art of a
  frame — the pivot the new anchor uses — and `SpriteStack.anchorOffset(...)`
  reports the screen-space shift it applies.
- **No more twist at the edge of the frame.** The sprite yaw used to come from
  the ray to the prop, which is exact on the optical axis but ignores that a
  perspective ground turns its lines towards their vanishing points: a house in
  the corner of the view sat up to ~10° rotated against its own collision lines.
  `SpriteStackScene` now fits the projection at each prop and rotates the sprite
  so its footprint splits the residual between the two edges. The squash stays
  `sin(elevation)` from the ray, because the renderer applies it to the whole
  body: the squash that would make both edges exactly parallel swings between
  `0.05x` and `2.5x` of the physical value as the camera orbits (and has no
  solution for about a tenth of it), which made props breathe and snap — the
  yaw could jump ~178° between frames. Measured on the diorama: residual twist
  down from 6–10° to 2–3°, yaw moving at most 0.8° per 0.5° of camera rotation.

### Collision

- `SpriteStackCollider` on `SpriteStackSceneObject`: a prop with a collider
  blocks movement, a prop without one is walk-through. The proxy is a box on
  the ground plane sized from `SpriteStackVolume.bounds` by default, so
  collision follows the geometry and not the sprite pixels, stays independent
  of the camera, and rotates with `object.yaw`. `padding`, `offset` and
  `height` tune it; `size` replaces the volume for stacks built with
  `SpriteStack.fromImage`, which have no raw pixels. The volume is built once
  per object and cached.
- `SpriteStackScene.move(position, delta:, radius:, ignore:, stepHeight:,
  maxSubsteps:)`: sweeps a ground circle in substeps no longer than `radius`,
  pushes it out along the contact normal and returns a `SpriteStackMoveResult`
  (`position`, `applied`, `hits`, `collided`). Sliding falls out of the normal
  resolution, and a broad-phase AABB reject skips the substeps in open space.
- `SpriteStackScene.blocks(...)` and `collisionBodies(...)` expose the same
  test for spawn checks and debug drawing; `SpriteStackCollisionBody` has
  `overlaps`, `resolve` and a world `bounds` AABB.
- `stepHeight` ignores bodies no taller than it, so a curb can be walked over.
- `scene.paintCollisionDebug(canvas, size, ...)` draws the resolved collision
  boxes over a painted frame — the same oriented box `move` uses, with a post at
  each corner for the height — plus an optional character circle. Bodies below
  `stepHeight` are drawn in a second colour. `scene.projectPoint(point, size)`
  is the underlying world-to-screen projection, useful for any overlay.
- New `CollisionScreen` example: drag a robot between the props, with switches
  to turn collision off and to show the collision boxes.

### Performance

- `SpriteStackScene` detail tiers: `outlineMinimumPixels` and
  `shadowMinimumPixels` skip the ink and the ground shadow for props that are
  only a few pixels across (each is a full sweep of the rasterizer's buffer,
  and at that size reads as a blot). `drawOutlines` / `drawShadows` switch a
  whole pass off. `SpriteStackSceneDetail` bundles them into `sharp`,
  `balanced`, `fast` and `minimal` presets, applied with `scene.applyDetail`.
  Measured on CI: 60 tiny props went from 20.45 ms to 17.90 ms median.
- `SpriteStackScene.cacheStillFrames`: records the frame once and replays a
  `Picture` while nothing that affects it changes. Moving scenes pay only a
  hash per frame; a still diorama skips the software rasterizer entirely.
  `stillFrameHits` counts the replays and `clearStillCache()` drops the frame.
  Measured on CI: a 13-prop still frame went from 2.27 ms to 0.06 ms median
  (about 38x).
- `SpriteStackQualityGovernor`: a pure Dart governor that picks a
  `SpriteStackSceneDetail` from frame gaps, judging windows (median plus share
  of long frames), waiting for the camera to move so a change does not pop,
  dropping two levels at once when frames crawl, and backing off exponentially
  after a level-up proves slow.
- Slice LOD: `SpriteStack.render(sliceStep:)` draws every `N`th cross-section,
  always keeping the ground slice and the top one, with each drawn slice still
  at its true height — so the outline of a prop does not move. A scene turns
  this on by itself through `sliceLod` (default `true`) whenever a prop is
  drawn below 1:1, keeping drawn slices within `sliceLodPixels` device pixels of
  each other (default `1`); `SpriteStackSceneObject.sliceStep` overrides it per
  prop. `scene.stats.slicesDrawn` / `slicesTotal` and `sliceLodSaving` report
  the saving.
- The quality ladder now includes the slice LOD budget:
  `SpriteStackSceneDetail` carries `sliceLodPixels` (`sharp` `1`, `balanced`
  `1.5`, `fast` `2`, `minimal` `3`) and `scene.applyDetail` forwards it, so a
  `SpriteStackQualityGovernor` thins distant cross-sections as it steps down.
  `applyDetail` never changes `sliceLod`, so a manual `sliceLod = false`
  survives.
- The benchmark now reports still frames with and without the cache, 60 tiny
  props with and without the detail tiers, and the same props with slice LOD
  off and on.
- `SpriteStackScene` ground painting skips cells that are fully behind the
  near plane or far enough outside the canvas that they cannot contribute a
  pixel, before building and clipping their polygon. `colorAt` is now called
  only for cells that survive that check. Measured 4.4x faster on a 400-cell
  floor.
- The software rasterizer restricts the inverse-mapping pass to each slice's
  tight opaque rectangle instead of the whole rotated slice, and the draw and
  outline passes only visit the region the body and shadow actually wrote.
  Measured 1.7x faster for a 13-prop scene.
- `SpriteStackSky` reuses its gradient paint while the size, horizon and sky
  are unchanged.
- Added `test/performance_test.dart` (`PERF=1`) and a CI step that reports the
  spread of three rounds, so perf changes are measured instead of guessed.

## 0.4.0

- `SpriteStackSceneObject` props are world-aligned by default: the scene
  derives each prop's sprite yaw and pitch from the camera-to-prop vector, so
  they follow the projected ground grid and read as fixed objects on the map
  even when the camera translates. Set `billboard: true` for a true billboard
  that keeps a fixed screen facing.
- **Engine-free orbit scene**: `SpriteStackScene`, `SpriteStackCamera.orbit`,
  `SpriteStackSceneObject`, `SpriteStackGround` and
  `SpriteStackSceneProjection`. The camera projects each prop's ground point
  with perspective, derives the visible yaw and pitch from the camera-to-prop
  vector, scales by depth and paints far to near. Props follow the projected
  ground grid while the camera orbits, and an optional near-clipped ground grid
  makes the rotation readable.
- `SpriteStackPoint` moved to its own library and gained vector operators
  (`+`, `-`, `*`, `dot`, `cross`, `length`, `normalized`). Volume, mesh and
  scene share the same world units: one unit per art pixel and per slice.
- `SpriteStackGround` can paint the floor: solid `fill`, alternating `checker`
  cells, a procedural `colorAt(x, y)` callback and `fadeColor`/`fadeDistance`
  for distance fade. Cells are projected and near-clipped like the grid;
  `step: 0` hides the lines.
- `SpriteStackSky`: vertical gradient backdrop anchored to the horizon, the
  vanishing line of the ground plane (`scene.horizonY(size)`). `top` blends to
  `horizon` above the line; `bottom` fills below it, so setting it to the
  ground's `fadeColor` dissolves the floor edge into the backdrop.
  `horizonFraction` pins the horizon for stylised backdrops. It takes
  precedence over the flat `SpriteStackScene.background`.
- `SpriteStackFollowCamera`: third-person follow with frame-rate independent
  exponential smoothing (`1 - exp(-rate * dt)`), shortest-arc yaw, a
  `lookAhead` point and an optional `deadZone`. The camera lags the subject on
  purpose: the camera-to-prop angle only changes if it does, which is what makes
  a turn readable on screen.
- Visibility counters: `SpriteStackScene.stats` reports `drawn`, `culled`,
  `behindCamera` and `tooSmall` after each `paint`, and
  `minimumProjectedPixels` (default `0.5`) skips props too small to show a
  pixel before they reach the rasterizer.
- `render(roll:, rollPivot:)`, `boundsFor(roll:, rollPivot:)`,
  `SpriteStackPainter.roll` and `bake(roll:)`: tilt the finished sprite in
  screen space, like the pitch squash. `roll` rotates the silhouette around a
  pivot `rollPivot` of the way up the body (`0` = the ground point, `0.5` = the
  middle); it is a 2D drawing effect, not a re-projection, so it does not reveal
  a new side of the prop. `boundsFor` returns the rotated envelope, keeping
  culling exact.
- Example: `FlightScreen`, a spaceship banking into its turns over the ground
  on a stadium-shaped track (two straights, two semicircular turns).
- Example: `ChaseCameraScreen`, a car lapping a stadium-shaped track with a lag
  slider and a live culling readout. The straights matter: the camera's yaw
  stays constant along them, so the ground grid and the scenery glide past in a
  straight line instead of sweeping, and the sweep is confined to the turns.
- Example: `OrbitSceneScreen`, a drag-to-orbit diorama over a ground grid.
- Docs: orbit scene section in the README and the runtime agent skill.
- **Breaking:** removed the `flame` dependency and the engine components
  `SpriteStackComponent` and `AnimatedSpriteStackComponent`. The package now
  only needs `Canvas`, so it cannot conflict with Flame, Bonfire or any other
  engine version. Wrap `SpriteStack.render` in your own component (see
  [Game Engines](docs/guide/flame.mdx)); `boundsFor` still provides the
  projected size for culling and hit boxes.
- The runtime agent skill no longer references engine components and shows the
  manual wrapper instead.
- `SpriteStack.toVolume()` reconstructs a prop's voxel volume from its
  cross-sections (`load`/`decode` only — `fromImage` has no raw pixels), with
  `frame` selection and an `alphaThreshold` (default `128`).
- `SpriteStackVolume`: occupancy grid (`x` column, `y` depth, `z` slice),
  `isSolid`, `solidVoxelCount` and tight `bounds` that trim the transparent
  padding around the prop. Can also be built from raw RGBA pixels or from an
  occupancy buffer.
- `SpriteStackMesher`: greedy meshing of the exposed faces into merged,
  axis-aligned quads. The mesh is **geometry only** (no colour, no UV) — the
  sprite stack keeps the drawing job; the mesh delimits the prop for a 3D scene.
  `SpriteStackQuad` exposes corners, normal, axis/direction and area.
- Docs: volume/mesh section in the README with measured counts for the example
  assets (car 830 quads, house 1 724, tree 1 435), plus the runtime agent skill.
- Added an **Animation & Cutaways** guide covering frame playback, dynamic RPM,
  and `SliceCut` cutaways (roof-off houses with a smooth dithered frontier).
- Example: `HelicopterScreen`, an animated AH-64 style attack helicopter with
  spinning main and tail rotors, RPM and hover controls, sized for phones.
- Example: the helicopter sprite stack with 24 slices and an 8-frame atlas,
  generated by `example/sprites/helicopter/make_frames.py`.
- **Fixed:** `SpriteStackSceneObject.scale` no longer shifts the prop's screen
  position. It is the art scale, so it changes how big a prop is drawn and
  never where its ground point lands; it used to be folded into the projection
  itself, which pushed a prop out from screen centre in proportion to its
  scale (a `scale: 1.4` prop landed 40% further out than the grid cell it
  stands on). Because that error changed with depth as the camera moved, props
  looked like they were sliding across the map on their own while a follow
  camera drove past them. `SpriteStackSceneProjection.position` is now the
  perspective projection of the ground point and nothing else, while
  `SpriteStackSceneProjection.scale` keeps applying the art scale to the drawn
  size.

## 0.3.0

- **Frame atlases**: `load`, `decode` and `fromImage` accept `frameCount`.
  Frames are horizontal strips stacked vertically, frame `0` on top;
  `sliceHeight` becomes the height of one row.
- `render(frame:)`, `SpriteStackPainter.frame` and `bake(frame:)` draw a
  specific atlas row. Out-of-range values are clamped.
- `SpriteStackAnimation`: frame timing, looping, ping-pong, `play`/`stop`/
  `reset`, `isFinished`, `onComplete` and `onFrame`.
- `AnimatedSpriteStackComponent` for Flame/Bonfire — same bounds, culling and
  Y sorting as `SpriteStackComponent`.
- `StackMotion`: per-slice sway and lean with a quadratic falloff from the
  ground, so trees, banners and kelp move without extra frames. Wired into
  `render`, `bake`, `SpriteStackPainter` and `SpriteStackComponent` (which
  advances the clock in `update`).
- `SliceCut`: hides slices above or below a continuous frontier, for roof-off
  cutaways (a hollow house that reveals the interior). The frontier slice is
  dissolved with a 4×4 Bayer dither, bounds follow the cut, and the component
  refreshes its size when the cut changes.
- The ground shadow (software rasterizer) is built per frame.
- Example: "Animated torch" screen with an 8-frame atlas (32 slices, flickering flame, sparks, firelight) generated by
  `example/sprites/torch/make_frames.py`.
- Docs: atlas layout in the asset-format guide and animation APIs.
- **Agent skills**, shipped in `skills/` per the
  [Dart package skills](https://dart.dev/ai/package-skills) convention and
  installable with `dart run skills@ get -p flutter_sprite_stack`:
  `flutter-sprite-stack-assets` (authoring, `validate_atlas.py`,
  `make_atlas.py`) and `flutter-sprite-stack-runtime` (render, components,
  animation, `StackMotion`, `SliceCut`, bake/turntable/cache).
- `skills_lint` in `dev_dependencies` plus `test/skills_test.dart`, so an
  invalid skill fails CI.

## 0.2.0

- `SpriteStack.boundsFor` reports the **projected** bounds (rotated footprint,
  outline and ground shadow) instead of the flat slice box.
- `SpriteStackComponent.size` and its ground anchor follow those bounds, so
  culling and hit boxes match the drawing at any yaw. Camera setters refresh
  them automatically.
- `pixelSnap` (default `true`) rounds the ground anchor — and the per-slice
  lifts of the fallback path — to whole pixels.
- `SpriteStack.bake` records a frame into a `BakedSpriteStack` that replays with
  one `drawPicture`.
- `SpriteStackTurntable` bakes one frame per yaw bucket, lazily, with `warmUp`.
- `SpriteStackCache` shares decoded stacks by asset path.
- README and docs gained a turntable GIF, a pub.dev screenshot and the new API.

## 0.1.0

- `SpriteStack`: load/decode a horizontal slice strip and render it with free
  yaw, pitch, scale and slice spacing.
- `SpriteStackPainter` for plain Flutter canvases.
- `SpriteStackComponent` for Flame/Bonfire, with size kept in sync for hit
  boxes and Y sorting.
- Offline-cached projection helpers (`squashFor`, `heightFor`).
- Example app with sliders and a generated demo asset.
- Example Bonfire game: drive the sprite-stacked F1 car around a circuit.
