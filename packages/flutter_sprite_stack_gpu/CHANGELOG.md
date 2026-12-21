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

