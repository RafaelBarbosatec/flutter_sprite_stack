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

// The stream is six vec4-aligned groups. The last three describe the
// per-slice UV transform, UV bounds and the screen-space art-pixel grid.
in vec4 color;
in vec2 position;
in vec2 uv;
in vec4 layer;
in vec4 uvGradient;
in vec4 uvBounds;
in vec4 artGrid;
// Affine inverse-camera-depth plane for the scene, or zero for flat draws.
in vec4 depthPlane;

out vec4 v_color;
out vec2 v_uv;
out float v_cut;
out vec2 v_screen;
out vec4 v_gradient;
out vec4 v_bounds;
out vec4 v_grid;

void main() {
  v_color = color;
  v_uv = uv;
  v_cut = layer.y;
  // Interpolate the pre-roll position so the art grid rotates with the prop.
  v_screen = artGrid.z > 0.0 ? vec2(layer.w, artGrid.w) : position;
  v_gradient = uvGradient;
  v_bounds = uvBounds;
  v_grid = artGrid;
  vec2 p = position + ink_shift.dir * layer.z;
  vec2 clip = vec2(
    (p.x / frame_info.viewport.x) * 2.0 - 1.0,
    1.0 - (p.y / frame_info.viewport.y) * 2.0
  );
  float depth = depthPlane.w > 0.5
      ? dot(depthPlane.xyz, vec3(position, 1.0)) : layer.x;
  gl_Position = vec4(clip, depth, 1.0);
}
