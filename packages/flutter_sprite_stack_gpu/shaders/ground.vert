#version 320 es

uniform FrameInfo {
  vec2 viewport;
}
frame_info;

// Declared colour-first so the vec4 starts at offset 0 and the vec2s and the
// float follow with no alignment hole: the vertex stream is the same 36 bytes
// whether the layout packs inputs sequentially or aligns each attribute.
// The matching Dart layout is in `GroundQuadBatch` (r, g, b, a, x, y, u, v,
// depth).
in vec4 color;
in vec2 position;
in vec2 uv;
in float depth;

out vec4 v_color;
out vec2 v_uv;

void main() {
  v_color = color;
  v_uv = uv;
  vec2 clip = vec2(
    (position.x / frame_info.viewport.x) * 2.0 - 1.0,
    1.0 - (position.y / frame_info.viewport.y) * 2.0
  );
  gl_Position = vec4(clip, depth, 1.0);
}
