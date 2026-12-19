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
  spacing / slice-step sliders.
