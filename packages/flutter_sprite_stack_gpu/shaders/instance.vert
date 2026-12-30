#version 320 es

uniform FrameInfo {
  vec2 viewport;
}
frame_info;

uniform InkShift { vec2 dir; } ink_shift;

// Shared quad selector, followed by 11 vec4 attributes per slice.
in vec2 corner;
in vec4 topLeft;
in vec4 topRight;
in vec4 bottomRight;
in vec4 bottomLeft;
in vec4 artTop;
in vec4 artBottom;
in vec4 color;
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
  bool rightSide = corner.x > 0.5;
  bool bottom = corner.y > 0.5;
  vec4 point = bottom ? (rightSide ? bottomRight : bottomLeft)
                      : (rightSide ? topRight : topLeft);
  vec2 art = bottom ? (rightSide ? artBottom.xy : artBottom.zw)
                    : (rightSide ? artTop.zw : artTop.xy);
  // Local bounds, UV endpoints, projected axes and translation occupy
  // the four corner attributes for unrolled pixel-snapped slices.
  if (artGrid.w > 0.5) {
    vec2 local = mix(topLeft.xy, topLeft.zw, corner);
    vec2 screen = bottomLeft.xy + vec2(dot(local, bottomRight.xy),
                                        dot(local, bottomRight.zw));
    point = vec4(screen, mix(topRight.xy, topRight.zw, corner));
    art = screen;
  }
  v_color = color;
  v_uv = point.zw;
  v_cut = layer.y;
  v_screen = artGrid.z > 0.0 ? art : point.xy;
  v_gradient = uvGradient;
  v_bounds = uvBounds;
  v_grid = artGrid;
  vec2 p = point.xy + ink_shift.dir * layer.z;
  vec2 clip = vec2(
    (p.x / frame_info.viewport.x) * 2.0 - 1.0,
    1.0 - (p.y / frame_info.viewport.y) * 2.0
  );
  float depth = depthPlane.w > 0.5
      ? dot(depthPlane.xyz, vec3(point.xy, 1.0)) : layer.x;
  gl_Position = vec4(clip, depth, 1.0);
}
