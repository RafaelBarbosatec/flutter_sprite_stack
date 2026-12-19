#version 320 es

in vec4 v_color;
out vec4 frag_color;

void main() {
  // Flat-coloured geometry: the vertex colour is the pixel (the sky ramp and
  // the ground read as solid paint, never textured).
  frag_color = v_color;
}
