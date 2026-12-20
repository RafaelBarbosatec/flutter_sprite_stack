#version 320 es

uniform FrameInfo {
  vec2 viewport;
}
frame_info;

// Declared colour-first so the vec4 starts at offset 0 and the vec2s and the
// floats follow with no alignment hole: the vertex stream is the same 40 bytes
// whether the layout packs inputs sequentially or aligns each attribute.
// The matching Dart layout is in `SliceQuadBatch`.
in vec4 color;
in vec2 position;
in vec2 uv;
in float depth;
in float cut;

out vec4 v_color;
out vec2 v_uv;
out float v_cut;

void main() {
  v_color = color;
  v_uv = uv;
  v_cut = cut;
  vec2 clip = vec2(
    (position.x / frame_info.viewport.x) * 2.0 - 1.0,
    1.0 - (position.y / frame_info.viewport.y) * 2.0
  );
  gl_Position = vec4(clip, depth, 1.0);
}
