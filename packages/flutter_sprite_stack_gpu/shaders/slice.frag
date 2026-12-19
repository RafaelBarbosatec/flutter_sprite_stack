#version 320 es

uniform sampler2D tex;

in vec4 v_color;
in vec2 v_uv;
out vec4 frag_color;

// 4x4 Bayer threshold matrix, row-major, the same one the CPU rasteriser uses
// (`bayer4x4` in the core's slice_cut.dart).
const int kBayer[16] = int[16](
  0, 8, 2, 10,
  12, 4, 14, 6,
  3, 11, 1, 9,
  15, 7, 13, 5
);

void main() {
  vec4 texel = texture(tex, v_uv);
  float coverage = texel.a * v_color.a;
  // Hardware nearest filtering, no blending bleed: a transparent texel leaves
  // the target untouched (including depth).
  if (coverage == 0.0) {
    discard;
  }
  // A slice cut by `SliceCut` carries its visibility in the tint's alpha: the
  // boundary slice is dissolved on the Bayer matrix instead of being faded, so
  // the pixel grid stays hard (the CPU rasteriser dithers the same way, on its
  // art-pixel buffer).
  if (v_color.a < 1.0) {
    int x = int(mod(gl_FragCoord.x, 4.0));
    int y = int(mod(gl_FragCoord.y, 4.0));
    float threshold = (float(kBayer[y * 4 + x]) + 0.5) / 16.0;
    if (v_color.a <= threshold) {
      discard;
    }
  }
  frag_color = vec4(texel.rgb * v_color.rgb, texel.a);
}
