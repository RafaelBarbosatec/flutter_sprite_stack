#version 320 es

uniform FrameInfo {
  vec2 viewport;
}
frame_info;

in vec2 position;
in vec2 uv;
in float depth;

out vec2 v_uv;

void main() {
  v_uv = uv;
  vec2 clip = vec2(
    (position.x / frame_info.viewport.x) * 2.0 - 1.0,
    1.0 - (position.y / frame_info.viewport.y) * 2.0
  );
  gl_Position = vec4(clip, depth, 1.0);
}
