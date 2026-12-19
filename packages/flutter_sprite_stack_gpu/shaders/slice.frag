uniform sampler2D tex;

in vec2 v_uv;
out vec4 frag_color;

void main() {
  vec4 c = texture(tex, v_uv);
  // Hardware nearest filtering, no blending bleed: a transparent texel leaves
  // the target untouched (including depth).
  if (c.a == 0.0) {
    discard;
  }
  frag_color = c;
}
