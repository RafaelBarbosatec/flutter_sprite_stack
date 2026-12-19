#version 320 es

uniform sampler2D tex;

in vec4 v_color;
in vec2 v_uv;
out vec4 frag_color;

void main() {
  // Outline quad: the silhouette comes from the texel's alpha, the colour from
  // the vertex (the prop's `outlineColor`), and the texel's own colour is
  // ignored — ink is flat paint, like the CPU rasteriser's ring.
  float coverage = texture(tex, v_uv).a * v_color.a;
  if (coverage == 0.0) {
    discard;
  }
  frag_color = vec4(v_color.rgb, coverage);
}
