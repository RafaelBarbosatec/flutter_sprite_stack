# Roadmap — `flutter_sprite_stack_gpu`

Where the GPU renderer goes next, in build order. The input is the proposal in
[Proposta_Evolucao_flutter_sprite_stack_gpu.md](Proposta_Evolucao_flutter_sprite_stack_gpu.md);
it was audited against the code (0.9.x) and the items the code already covers
are not repeated here — the adjustments are noted inline.

Guiding constraint: this is a **2.5D sprite-stack renderer**, not an engine.
The scene model, gameplay helpers and everything both renderers share live in
the core (`flutter_sprite_stack`); this package owns the GPU paint and its
performance path. The flat path and the scene path must keep the staircase
silhouette.

## Scene Core migration — hardware validation in progress

See the [Linux and Chrome measurements](validation/scene-core.md) for
the comparison against 2955193 and remaining checks. Keep the migration
gate open pending Android hardware, visual review and owner acceptance.
Defer changes to geometry, batching and instancing until then.

## Where we are (0.10.0)

- **Flat path** — `render(draws:)`: one atlas, one pass, groups, sockets,
  `StackMotion`, `SliceCut`, `roll`, frames, outline, shadow.
- **Scene path** — `renderScene(scene:)` on a core `SpriteStackScene`: sky,
  ground (cells, checker, `colorAt`, mosaic texture, perspective texture mesh,
  `GpuGroundPatch`), ground shadows, ink outline, cutout window, slice LOD,
  culling, slice/footprint atlases. Projection, picking and LOD decisions come
  from the core scene. The render targets are a reusable ring (0.9.2, item 3);
  the quad batches are reused (0.9.6) and the frame upload goes through
  `GpuFrameUploads`, our own ring of host-visible device buffers (0.9.9).
- **Groups** — a `SpriteStackGroup` draws in `renderScene` as one prop
  (`SpriteStackSceneObject(group: ...)`), merged into one depth band, one
  outline ring and one union shadow (0.10.0).
- **Ink** — the outline stream carries one quad per slice and the vertex shader
  shifts it (0.9.8), drawn four times with a direction uniform; the Dart-side
  vertex work is a quarter of what it was.
- **Known gaps** — every frame still rewrites every prop's vertices (the
  buffers are reused, not the geometry), allocates a command buffer and the
  `ui.Image` handle; the bench numbers below lack the device / Flutter / GPU
  versions and the live fps + `cpu X ms` footer.

## Measure first

No optimisation lands without a before/after on a device.

- [ ] **Device baseline** — run the example's Stress presets (250–5000 props)
      and Scene/Drive in release/profile on at least one Android device and
      record in this file: fps, Dart time of `renderScene` (`_cpuMs`), drawn /
      culled / slicesDrawn / slicesTotal / inkQuads, and peak memory. The
      proposal's scenarios A–D (5 000 repeated trees, 500 animated characters,
      10 000 mixed props, 2 000 particles) become presets as the features that
      need them land.

      First numbers (0.9.7, `bench` chip, 256 px target, outline + shadow +
      slice LOD + culling on; Mac runs agree within ~5%):

      | props | drawn | slices | ink quads | MacBook Pro ms | Galaxy M34 ms |
      | --- | --- | --- | --- | --- | --- |
      | 250 | 250 | 2573 | 10292 | 1.86 | 6.10 |
      | 500 | 474 | 4849 | 19396 | 3.35 | 10.96 |
      | 1000 | 711 | 7240 | 28960 | 4.97 | 16.63 |
      | 2000 | 905 | 9052 | 36208 | 6.30 | 20.61 |
      | 5000 | 944 | 9379 | 37516 | 7.09 | 22.56 |

      Read: the cost is linear in **drawn** props, and in quads, on both
      machines — ~7 µs per drawn prop / 0.14 µs per quad on the MacBook Pro,
      ~23.5 µs per drawn prop / 0.46 µs per quad on the Galaxy M34 (3.3× the
      Mac per quad, same shape, so the Mac numbers transfer). `drawn`
      saturates near 950 because the culling drops the rest: 5000 props cost
      1.4× the 1000-prop frame, not 5×. **Ink is 78% of the quads** (4 per
      drawn slice against 1 for the body) — the outline pass is where the
      vertex work is. Predicted with ink at 1 quad per slice: 16.6 → ~7 ms
      (1000 props) and 22.6 → ~9 ms (5000) on the M34.

      Live fps in the same builds: 75 / 74 on the Mac at 1000 / 5000 (pinned
      to the display refresh, measures nothing about this budget) and 25 / 23
      on the Redmi Note 14. That Note 14 number is a different device from the
      M34 above, so its gap to the bench is not yet a measurement: the live
      fps + `cpu X ms` footer on the M34 is what will separate the renderer's
      Dart time from the example's UI and compositing.

      After 0.9.9 (ink one quad per slice + `GpuFrameUploads`; same Galaxy
      M34, debug, same 256 px target):

      | props | drawn | slices | ink quads | M34 ms | vs 0.9.7 |
      | --- | --- | --- | --- | --- | --- |
      | 250 | 250 | 2573 | 2573 | 4.82 | −21% |
      | 500 | 456 | 4673 | 4673 | 8.49 | −23% |
      | 1000 | 727 | 7427 | 7427 | 12.71 | −24% |
      | 2000 | 922 | 9218 | 9218 | 16.51 | −20% |
      | 5000 | 956 | 9496 | 9496 | 19.24 | −15% |

      The prediction above (16.6 → ~7 ms, 22.6 → ~9 ms) did not materialize:
      the four shifted copies were never redundant vertex work on the GPU —
      the four draws over one stream still run the same vertex and fragment
      invocations. What 0.9.8 removed is the Dart-side quad building (the
      stream the renderer fills drops from 5 quads per slice to 2), which is
      most of the frame only in debug/JIT. The remaining ~4/5 of a slice's
      vertex work is still the four ink passes, and the ring's fragment work
      is unchanged — that is the "shader edge" / pre-dilated outline item
      under Later (4.5). Bench numbers are per-run noisy (drawn and slices
      differ a little between runs because the Stress props move), so treat
      the percentages as ±5%.

      Pending: Flutter / GPU versions for both machines, and the live footer on
      the M34.

- [x] **Benchmark harness in the example** (0.9.7) — the Stress controls have
      a `bench` chip: every preset runs 130 frames (10 warm-up + 120 timed) at a
      still camera, straight through `renderScene`, and prints one line per
      preset (`ms/frame`, the fps equivalent, drawn / culled / slices / ink).
      No ticker, no `setState`, no compositing, so the number is the renderer
      and not the example's UI.

## Now — the five items

The five from the proposal's conclusion, re-checked against the code. They are
listed in the proposal's order; the recommended attack order is
**3 → 2 → 5 → 4 → 1** (per-frame allocations first because they are cheap to
fix and they pollute every measurement; then static geometry; the state machine
and the entity layer are core-side, independent of the renderer; instancing
last, once the numbers say CPU vertex build is what is left).

### 1. GPU instancing (proposal 4.3)

The renderer already submits **one draw call per pass** (backdrop, shadows, ink,
body) for the whole scene: the win here is not fewer draw calls, it is not
*generating* a slice's vertices per prop on the CPU.

Audit: the projection is baked on the CPU — `GpuSceneBatch` / `SliceQuadBatch`
write screen-space quads for every slice of every prop every frame, and
`slice.vert` consumes positions that are already in target pixels. Two
consequences:

- Instancing only pays if the vertex shader takes over the projection
  (per-frame view/projection uniform + per-instance transform and slice
  params), so a stack's slice geometry is built once and reused.
- Per-prop yaw/pitch/scale/spacing and the slice LOD step vary per instance,
  so the per-instance record needs those (or a per-LOD mesh), and the ink and
  shadow passes are separate instances again.

Open question before any code: does the `flutter_gpu` API of the supported
Flutter (3.47+) expose an instance count / per-instance vertex stream in
`RenderPass.draw`? Check the SDK on a device first; if it does not, the same
CPU saving is still reachable by caching per-stack vertex data and applying
transforms in the vertex shader in one big buffer — measure both.

Estimativa: **L** (shader + batch + atlas record redesign). Last in the wave.

**Decided not to do (2026-12):** the camera stays on the CPU and the projection
stays baked into the vertices. Instancing / camera-in-shader is cut from this
wave — it is a large shader + batch redesign that only a device can validate,
and the scenes the demo ships (one hero, a diorama, a race track) are not
vertex-bound. Kept here for reference; the consequence for item 2 is that
feature is only reachable with a still camera.

### 2. Static/dynamic batching (proposal 4.1, 4.2)

- [x] **Reuse the batch backing buffers** (0.9.6) — the body / ink / shadow /
      backdrop / floor batches live on the renderer and are `clear()`ed each
      call, so the growable `Float32List` grown on the first frame is reused
      instead of starting from zero every time.
- [ ] **Cache static geometry.** A prop whose stack, frame, slice step, cut,
      motion phase-independent pose and camera projection did not change
      produces the same quads. With a still camera (paused orbit, decoration
      mode, the Place mode while dragging one prop) that is most of the scene.
      Key each prop's slice range by a hash of the inputs it depends on
      (camera basis is part of it), rebuild only the dirty ranges, and flag
      what changed for the upload.
- [ ] **Projection in the shader is the enabler.** While the camera projection
      is baked into the vertices, a moving orbit camera invalidates every prop
      every frame, so "static" only helps a still camera. Moving the camera
      basis into a uniform is what makes a prop's geometry depend on the prop
      alone — do this together with (1) or right before it.

      *Note (2026-12): item 1 is cut, so this stays a still-camera-only win —
      a paused orbit, decoration mode, or one prop being dragged. Worth it only
      if a scene spends most frames with a still camera.*

Acceptance: stress scene with the camera still → Dart time drops with the
share of unchanged props; moving camera → no regression; vertex counts identical.

### 3. Reusable render target (proposal 4.6)

- [x] **Reuse the colour and depth textures** (0.9.2) — a ring of two targets
      per viewport size, cycled per frame (the framework may still be
      compositing the previous frame's image when the next one starts). Still
      created per frame: the command buffer, the vertex host buffer and the
      `ui.Image` handle.
- [x] **Reuse the host buffer** (0.9.6) — one staging ring on the renderer,
      `reset()` at the start of each submit. Its own ring of four frames of
      device buffers is what keeps the reuse safe while previous frames are
      still in flight. Since 0.9.9 the ring is `GpuFrameUploads` instead of
      `gpu.HostBuffer`: the SDK's bump allocator (Flutter 3.41) does not check
      that a payload fits in the current block, so a frame that outgrew its
      1 MB block threw `Failed to write range` (fixed upstream in
      flutter/engine#198120).
- [ ] **Command buffer** — stays per frame: `CommandBuffer.submit()` throws on
      a second call and the API has no reset, so there is nothing to reuse.
      Documented in the class docs; revisit if the SDK gains a reset.
- [ ] **Design the image contract.** `SpriteStackGpuFrame` currently *owns*
      the `ui.Image` it is handed (it disposes the previous frame). A reused
      target cannot be disposed by the widget: either the frame stays owned by
      the renderer (new `SpriteStackGpuFrame.target(...)` or an `ownsImage`
      flag), or `target.image` is a fresh lightweight wrapper per frame over
      the same texture. Check on a device what `Texture.asImage()` costs and
      whether an `ui.Image` handed to the framework can be re-rendered while
      the previous frame is still on screen — this is a spike, not a guess.
- [ ] **Measure**: allocations/GC pauses and memory during a 10 s run, plus
      frame time; if the API does not allow a persistent target, document the
      limitation and keep the current path.

### 4. Entities and collisions (proposal 3.1, 3.3)

Mostly **core**, not this package: gameplay must stay renderer-independent.

Already in the core (do not re-specify): `SpriteStackSceneObject` with a
box collider derived from the volume or an explicit `size`/`offset`/`height`,
`trigger` volumes, swept `scene.move` with slide and `capsuleAxis` (capsule
sweep), `scene.blocks`, `raycast`, `raycastGround`, `hasLineOfSight`,
`inFieldOfView`, `collisionsAt`, the collision tracker, `SpriteStackWorldBounds`.

Missing, worth adding (all additive):

- [x] **Collision layers / masks** — *shipped in the core 0.17.0*:
      `SpriteStackCollider.layer` (default `1`) plus a `mask` on every query
      (`move`, `blocks`, `collisionsAt`, the rays, `collisionBodies`), default
      all bits so layerless scenes are unchanged.
- [ ] **Spatial hash broadphase** — `collisionBodies` is rebuilt from every
      object on every query and `move()` substeps walk that list; fine for a
      diorama, not for a hundred NPCs. A grid keyed by cell, rebuilt on
      request/invalidated on change, inside the core.
- [ ] **Authored circle/capsule colliders** — queries already take a radius
      and a capsule axis; the proxy itself is only a yaw-rotated box. A
      `shape` on `SpriteStackCollider` avoids a box stand-in for round props.
- [ ] **Optional entity layer** — a thin, optional `SpriteStackEntity`
      (transform + stack view + animation + collider + controller callback)
      over the scene object, so a game writes characters and NPCs without
      reaching into every field. Not an ECS: no engine rewrite, and using the
      scene without it must stay the default. Wait for the café game to tell
      us the shape this should have.

### 5. Animation state machine (proposal 3.2)

Core as well (`SpriteStackAnimator` is consumed by both renderers through
`object.animation`).

Already there: `SpriteStackClip` (own strip or `firstFrame`/`frameCount` range
of a shared sheet, `frameDuration`, `loop`, `pingPong`), `SpriteStackAnimator`
(named clips, `play(name, restart:)`, `stop`, `reset`, `update(dt)`, `frame`,
`stack`, `isFinished`, `onComplete`, `onFrame`), and the hero demo using two
clips as ranges of one sheet.

Missing:

- [x] **States and transitions** — *shipped in the core 0.17.0*
      (`SpriteStackStateMachine`): a small pure-Dart state machine on top of
      the animator: states name a clip plus a `speed` multiplier; transitions
      are `from → to` guarded by a condition over parameters/triggers
      (`isMoving`, `grounded`, `attackPressed`) or by a finished one-shot
      clip; `trigger(name)` and `setParameter(key, value)` are the entry
      points. One `update(dt)` call; no ticker of its own.
- [x] **Named frame events** — *shipped in the core 0.17.0*
      (`SpriteStackClip.events` + `SpriteStackAnimator.onEvent`):
      `events: {2: 'footstep', 5: 'attackHit'}` per
      clip, fired once per pass even when `dt` skips several frames (walk the
      frames crossed instead of only reporting the landing frame).
- [x] **Playback controls** — *shipped in the core 0.17.0* (`.speed`,
      `.reverse`): speed multiplier and reverse in the animator
      itself (`reverse: true` is a sign flip in the clock), so both renderers
      inherit it.
- [ ] **Blending**: out of scope for now. Two sprite stacks cannot cross-fade
      by interpolation without drawing both; if it is ever needed it is a
      cross-fade of opacity for one or two frames, not a blend of frames.

Acceptance: unit tests headless (the animator's tests live in the core); the
hero demo drives `idle`/`run` through the state machine instead of calling
`play` by hand.

## Then — 1.0 closeout

- [x] **Perspective ground texture in scene mode** (0.9.3) — a 48 px
      screen-space mesh built like the CPU scene's (ray-cast corners, world uv),
      `GroundQuadBatch`, `ground.vert`/`ground.frag`, and
      `prepareGroundTexture(image)` for the async upload. The example's **Field**
      mode is the acceptance demo.
- [x] **Groups in `renderScene`** (0.10.0) — a prop carries
      `SpriteStackSceneObject(group: ...)` with its parent in `stack`; the core
      scene projects, culls, picks and paints the group
      (`SpriteStackGroup.boundsFor` / `render`), and the GPU hands it to
      `addGroup` / `addGroupInk` / `addGroupFootprint` in one depth band. The
      example's Drive car is the chassis group with steering wheels.
- [ ] **Device parity test** — render the same scene with the CPU scene and
      the GPU renderer on a device and diff the frames (guided by the core's
      software rasteriser as the reference); not possible on CI.
- [ ] **Device benchmark numbers in the repo** — the baseline above, after the
      wave, with device/Flutter/GPU written down.
- [ ] **API freeze review** + docs pass.
- [ ] **Flutter matrix**: 3.47.x and 3.50.3 (CI runs 3.50.3 today).
- [ ] **Publish workflow** (`gpu-v*`) with trusted publishing, now that the
      package exists on pub.dev.

      *GPU releases are published by hand until this exists (0.13.0, 0.14.0).*

Demo that proved the textured floor: the example's **Field** mode — a grass
tile under a perspective floor, 48 grass-tuft stacks swaying with `StackMotion`
(wind phase from the tuft's world position) and the hero from the core example
running through it.

## Later

- **Particles** (proposal 3.4) — *shipped in 0.12.0*: `scene.particles` is
  drawn by `renderScene`, pixel particles as one solid quad each in a stream
  after the bodies and stack particles as tiny props in the body stream, both
  depth-sorted against the props with no per-particle draw call. Still open
  from the proposal: an allocation-free projection (the GPU path takes a
  `particleAt` snapshot per particle).
- **Chunks / tilemap / hierarchical culling** (3.6, 4.4): world chunks with
  cached batches, bounds and colliders baked per chunk; hierarchy culling
  inside the chunk. Ground patches already cover streets and lawns; this is
  for worlds that outgrow one scene.
- **Outline and shadow cost** (4.5): the ink stream is one quad per slice since
  0.9.8 (the four shifted copies are four draws with a direction uniform), so
  the Dart-side vertex work is a quarter of what the 0.9.7 bench measured —
  re-measure before going further. Note the GPU still runs the same vertex and
  fragment work (four draws over the same stream), so the 0.9.8 win is on the
  CPU side only and four draws replace one; if a release-mode bench shows that
  costing more than it saves, the alternative is the shader edge below, which
  changes the ring's look. What is left of ink is the four-fold fragment work and
  the extra draws; a shader edge (sample the atlas neighbours) or a pre-computed
  outline texture per stack would collapse it to one draw, and static shadows
  could be baked per prop.
- **Adaptive LOD / quality governor on the GPU path** (4.7): the core has a
  `SpriteStackQualityGovernor` for the CPU scene; the GPU path only has
  `sliceLod` + `minimumProjectedPixels` today.
- **Multi-page atlas / streaming** (4.8): the single atlas is capped by device
  texture size; a page set keyed by load distance is the next step for big
  worlds.
- **Adaptive target resolution** (4.9): the target is already art-sized by
  design (256 px in the example); a scaled target for slow devices is a knob,
  not a rewrite.
- **Profiler overlay** (5.1): the example already prints fps / Dart ms /
  stats; a small toggleable panel is the polish.

## Explicit non-goals for now

- **A studio / authoring tool, and the VectorForge Studio integration** —
  interesting later for asset production, but it is a product of its own and
  not a renderer feature. Not planned here.
- **Scene / animation editors and an asset pipeline UI** — the generators live
  in `example/sprites/*` and the skills; a visual tool is out of scope.
- **A full engine**: ECS framework, physics engine, netcode. The core guides
  a character and collides boxes; that stays small.
- **Dynamic lighting / normal maps** (proposal 3.5) and **skeletal
  animation** — the sprite-stack look is baked shading and discrete frames;
  neither is on the table before a concrete game asks for it.
- **A formal CPU/GPU renderer interface** (proposal 6): the core
  `SpriteStackScene` already is the shared model the GPU renderer consumes;
  a second backend is the only reason to abstract it.
