# Strategy: CPU core + GPU scene package (dec/2026)

Agreed direction after the Canvas quad-path experiment (PR #81 / #82 / #83).

## Decision

| package | renderer | platforms | what it owns |
| --- | --- | --- | --- |
| `flutter_sprite_stack` (this repo) | Dart / `Canvas` | everywhere, incl. web | the **simple CPU approach** used by the race game: `SpriteStack` software rasterizer, `SpriteStackGroup`, turntables (single and group), `StackMotion`, `SliceCut`, `sliceStep`, footprint masks, bounds geometry |
| `flutter_sprite_stack_gpu` (`packages/` here) | Scene Core + Flutter Scene | mobile / desktop (Impeller), web (WebGL2) | the 3D scene and the mass-props path: instancing, depth by lift, per-art-pixel shader, 2D atlas, low-resolution render targets and nearest sampling, `SpriteStackScene` (camera, ground, sky, picking, cutout, LOD) |

Rationale: the CPU scene layer does not scale to a crowd of props — it costs
O(props × pixels × slices) in Dart per frame, and the pieces that fix that
(depth, instancing, one atlas, no per-pixel Dart loop) are exactly what
the GPU backend provides. Keeping the CPU path small keeps the package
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
- slice bounds, RGBA pixels and the shared `SpriteStackAtlas` packer
- scene model, camera, projection, picking, draw ordering and LOD

The GPU package owns GLSL shaders, device buffers, footprint atlases,
instanced batches and presentation through `SpriteStackGpuFrame`.

Discarded: the Canvas quad path (`renderQuads`, `renderCompositeQuads`,
`group.renderQuads`, `scene.gpuQuads`, `stepped`). It is unreleased (0.9.0 was
published 2026-12-15, before #81 landed), so dropping it before the next release
is free. The benchmark numbers stay recorded below.

## Status in GPU 0.20.0

The GPU renderer consumes the published core package (^0.22.0).
Camera and scene semantics remain shared. The GPU path supports groups,
cutouts, motion, textured ground, outlines, shadows and particles.
Instancing, retained geometry and tighter effects are enabled by default.

## Constraints and risks

- Native apps need Impeller and Flutter GPU. Web builds need WebGL2.
  The Scene Core adapter uses internal APIs, so upgrade Scene Core and
  Flutter Scene together and rerun browser and native pixel checks.
- Web snapshots and native texture-backed frames have different lifetimes.
  Check resize, disposal and moving camera workloads on target devices.
- See the [GPU guide](../guide/gpu.mdx) and
  [measurements](../../packages/flutter_sprite_stack_gpu/validation/persistent.md).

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
