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
  // Outline quad: the silhouette comes from the texel's alpha, the colour from
  // the vertex (the prop's `outlineColor`), and the texel's own colour is
  // ignored — ink is flat paint, like the CPU rasteriser's ring. The same
  // pipeline draws the ground shadow: the mask is the footprint there.
  float coverage = texture(tex, v_uv).a * v_color.a;
  if (v_cut > 0.0) {
    // The prop stands between the camera and the cutout's subject: its ink
    // (and its shadow) is cut with it, like the layer the CPU punches.
    float keep = cutout.mode > 0.5
        ? cutout.fadeOpacity
        : cutout_keep(
            distance(gl_FragCoord.xy, cutout.center) / max(cutout.radius, 0.0001),
            cutout.inner);
    coverage *= mix(1.0, keep, v_cut);
  }
  if (coverage <= 0.0) {
    discard;
  }
  frag_color = vec4(v_color.rgb, coverage);
}
