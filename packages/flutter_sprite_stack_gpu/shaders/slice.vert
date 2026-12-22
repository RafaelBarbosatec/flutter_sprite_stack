#version 320 es

uniform FrameInfo {
  vec2 viewport;
}
frame_info;

// The direction of the outline pass's copy. The renderer draws the ink stream
// four times, once per screen axis direction, and the vertex's `shift`
// attribute (0 for the body and the shadows) moves the quad — the same four
// shifted copies the pass used to emit, at a quarter of the vertices.
uniform InkShift {
  vec2 dir;
}
ink_shift;

// Declared colour-first so the vec4 starts at offset 0 and the vec2s and the
// floats follow with no alignment hole: the vertex stream is the same 44 bytes
// whether the layout packs inputs sequentially or aligns each attribute.
// The matching Dart layout is in `SliceQuadBatch` (r, g, b, a, x, y, u, v,
// depth, cut, shift).
in vec4 color;
in vec2 position;
in vec2 uv;
in float depth;
in float cut;
in float shift;

out vec4 v_color;
out vec2 v_uv;
out float v_cut;

void main() {
  v_color = color;
  v_uv = uv;
  v_cut = cut;
  vec2 p = position + ink_shift.dir * shift;
  vec2 clip = vec2(
    (p.x / frame_info.viewport.x) * 2.0 - 1.0,
    1.0 - (p.y / frame_info.viewport.y) * 2.0
  );
  gl_Position = vec4(clip, depth, 1.0);
}
