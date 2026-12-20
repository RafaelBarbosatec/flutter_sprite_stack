#version 320 es

uniform sampler2D tex;

// The scene's cutout window, in target pixels (`SpriteStackSceneCutout`).
// `mode` 0 punches a disc out of the prop, 1 fades it; `inner` is the fraction
// of the radius where the soft edge starts (1 for a hard circle). A vertex
// with `v_cut == 0` ignores it, and the caller neutralises the whole block when
// the scene has no cutout.
uniform Cutout {
  vec2 center;
  float radius;
  float inner;
  float fadeOpacity;
  float mode;
}
cutout;

in vec4 v_color;
in vec2 v_uv;
in float v_cut;
out vec4 frag_color;

// 4x4 Bayer threshold matrix, row-major, the same one the CPU rasteriser uses
// (`bayer4x4` in the core's slice_cut.dart).
const int kBayer[16] = int[16](
  0, 8, 2, 10,
  12, 4, 14, 6,
  3, 11, 1, 9,
  15, 7, 13, 5
);

// Shares of the prop kept at normalized distance `d` from the window centre:
// 1 outside the disc, 0 inside the core, a linear ramp across the feather —
// the CPU's radial gradient, which fades alpha linearly between its stops.
float cutout_keep(float d, float inner) {
  if (d >= 1.0) {
    return 1.0;
  }
  if (inner >= 0.999) {
    return 0.0;
  }
  return clamp((d - inner) / (1.0 - inner), 0.0, 1.0);
}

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
  float alpha = texel.a;
  if (v_cut > 0.0) {
    // The prop stands between the camera and the cutout's subject: punch the
    // window out of it (the background and the props behind were already
    // drawn, so the discarded pixels show them) or fade it as a whole.
    float keep = cutout.mode > 0.5
        ? cutout.fadeOpacity
        : cutout_keep(
            distance(gl_FragCoord.xy, cutout.center) / max(cutout.radius, 0.0001),
            cutout.inner);
    alpha *= mix(1.0, keep, v_cut);
    if (alpha <= 0.0) {
      discard;
    }
  }
  frag_color = vec4(texel.rgb * v_color.rgb, alpha);
}
