## 0.9.5

- Declared Android, iOS and desktop platform support explicitly (Flutter GPU is
  not available on the web), so package analysis can recognize the supported
  native targets.
- The shader build hook now registers its output as a required Flutter
  DataAsset (`ShaderBundleAssetMode.dataAssetsRequired`) instead of referencing
  a generated file that does not exist during static package analysis. The
  bundle is loaded from `flutter_gpu_shaders/shaderbundles/sprite_stack.shaderbundle`
  and the minimum Flutter version is now 3.47.6.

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

