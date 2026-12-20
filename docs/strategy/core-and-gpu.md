# Strategy: CPU core + GPU scene package (dec/2026)

Agreed direction after the Canvas quad-path experiment (PR #81 / #82 / #83).

## Decision

| package | renderer | platforms | what it owns |
| --- | --- | --- | --- |
| `flutter_sprite_stack` (this repo) | Dart / `Canvas` | everywhere, incl. web | the **simple CPU approach** used by the race game: `SpriteStack` software rasterizer, `SpriteStackGroup`, turntables (single and group), `StackMotion`, `SliceCut`, `sliceStep`, footprint masks, bounds geometry |
| `flutter_sprite_stack_gpu` (`packages/` here) | `flutter_gpu` + Impeller | mobile / desktop, **no web** | the 3D scene and the mass-props path: instancing, depth by lift, per-art-pixel shader, 2D atlas, low-res `GpuImageSurface` + nearest blit, `SpriteStackScene` (camera, ground, sky, picking, cutout, LOD) |

Rationale: the CPU scene layer does not scale to a crowd of props — it costs
O(props × pixels × slices) in Dart per frame, and the pieces that fix that
(depth, instancing, one atlas, no per-pixel Dart loop) are exactly what
`flutter_gpu` provides. Keeping the CPU path small keeps the package
engine-agnostic, web-capable and testable headless in CI, which is the identity
that made it usable from Flame and from the race game.

Goal on the horizon: a sprite-stack **mini GTA** — many props, third-person
camera, world interaction — rendered by the GPU package.

## Division of code

Stays in the core (reused by the GPU package):

- strip format (`SpriteStack.load/decode`, `ui.Image`, `sliceCount`, `frameCount`)
- geometry: `squashFor(pitch)`, `lift`, anchors, `boundsFor`, `SpriteStackBounds`
- `SpriteStackGroup` (sockets, children, height ordering, `SpriteStackPart`)
- `StackMotion` (sway), `SliceCut` (dither), `sliceStep` (LOD), `frames`
- footprint masks / ground shadow defaults (black 33%), outline offsets and
  ring widths, the software rasterizer as the pixel-exact reference
- a small public API to be opened (no breaking change, additive only):
  `opaqueBounds` per slice, `footprintMasks` / `footprintImage`, raw pixels or
  volume access — so the GPU renderer can emit tight quads and build masks
- a new `SpriteStackAtlas` packer (data only, web-safe): one texture for many
  strips → one instanced draw for the whole scene, and no 4096 px texture limit
  (the 70-slice grandstand is 8400 px)
- the renderer seam: a tiny `SpriteStackRenderer` interface (`footprint`,
  `paintBounds`, `draw`) that a scene object talks to — the same shape as the
  `StackVisual` tried in the reverted #82

New in the GPU package (no reuse possible — different mechanism):

- GLSL shaders (slice per art pixel: `floor`, `textureLoad`, `discard`),
  instanced slice quads, depth = slice lift (`GreaterEqual`), pipeline setup
- `GpuImageSurface`: one low-res art-pixel target per frame, outline and
  shadows as passes on that buffer, one nearest upscale blit
- the scene itself: camera/projection/sorting/culling/picking/cutout/LOD
  (logic is portable; the paint is rewritten as GPU passes — the CPU scene is
  Canvas-specific with `saveLayer`, `drawVertices`, gradients)
- optional Susuki-style volume features later: normals, AO, emissive, snow/rain

Discarded: the Canvas quad path (`renderQuads`, `renderCompositeQuads`,
`group.renderQuads`, `scene.gpuQuads`, `stepped`). It is unreleased (0.9.0 was
published 2026-12-15, before #81 landed), so dropping it before the next release
is free. The benchmark numbers stay recorded below.

## Build order

1. **Core cleanup (now)**: revert the Canvas quad path; open the small public
   API the GPU renderer needs; add `SpriteStackAtlas`. No removals of the scene
   yet.
2. **GPU package skeleton**: renderer + one stack on screen + frame-time
   benchmark on a real device (step 0 of the scene).
3. **Scene port**: camera, ground, sky, cutout, picking, LOD/culling.
4. **Mass props**: atlas + instancing + culling/LOD → thousands of slices.
5. **Optional**: volume/lighting/weather.
6. **Later, breaking**: when the GPU scene covers the use case, remove
   `SpriteStackScene` from the core in 1.0 and move the orbit example to the GPU
   package. Open question: keep a "small scenes / web" CPU scene in the core, or
   drop 3D scenes from the core entirely (that is a product call; the package
   GPU's `flutter_gpu` dependency means it does not build for web).

### Status (dec/2026)

1. done — `SpriteStackAtlas` (#86), pixels/masks accessors (#85), clip helpers
   exported (0.2.0 of the GPU package).
2. done — package skeleton, `flutter_gpu` API of 3.47+, example on a 256 px
   target.
3. in progress — camera/projection, culling, slice LOD and picking are shared
   with the core scene; sky and ground landed in 0.2, the outline (ink pass) in
   0.3. Shadow, cutout, roll, cut and motion still missing.

## Constraints and risks

- `flutter_gpu` is early preview: API unstable, requires Impeller, native-assets
  shader build, docs suggest the master channel. The GPU package starts 0.x and
  the core never imports it. Flutter 3.41.2 stable already ships it as an SDK
  package, without `GpuImageSurface` — a render target is presented with
  `Texture.asImage()`.
- The GPU package lives in `packages/flutter_sprite_stack_gpu/` in this repo
  (same monorepo). Since core 0.11.0 it depends on the **published** core
  (`flutter_sprite_stack: ^0.11.0`), not on the path — the CPU half is on
  pub.dev, so a normal `flutter pub add flutter_sprite_stack` works next to it.
- The pixel-a-pixel tests live in the core against the software rasterizer; GPU
  parity tests will need a device/Impeller integration test, not plain
  `flutter test`.
- Style requirement: the **staircase silhouette** is mandatory. The GPU path
  must produce it (per-art-pixel shader on a low-res target does; smooth
  device-pixel quads do not).
- One pixel grid for everything (objects, ground, skid marks, smoke, weather) is
  the Susuki design that makes the low-res target coherent — the game's
  pipeline would have to follow it.

## Reference numbers (PR #83, Dart on CI, F1: 15-slice chassis + 2×12-slice wheels, scale 0.8)

| path | Dart / frame | software 200×200 | memory | note |
| --- | ---: | ---: | ---: | --- |
| turntable 90×5 | 0.001 ms | 0.004 ms | 9.3 MB | bake 427 ms (450 imgs) |
| software `group.render` | 0.343 ms | — | 0 | exact staircase, no alloc |
| Canvas quads, smooth | 0.135 ms | 0.92 ms | 0 | loses the staircase |
| Canvas quads, `stepped` | 1.08 ms | 1.12 ms | 0 | 1 offscreen per prop per frame |
| 3 cars in one art-res tile | 3.14 ms | 3.43 ms | 0 | Susuki-style; `toImageSync` scales with area |

Susuki reference (`Baylel-Games/susuki`, Rust + WebGPU): 118k slices in ~2 ms on
a desktop GPU — depth per slice, instanced quads, per-texel `discard` in the
fragment shader, one low-res frame target, outline as a post-pass, nearest
upscale. That is what `flutter_gpu` would enable in Flutter.
