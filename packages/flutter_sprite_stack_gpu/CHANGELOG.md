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
