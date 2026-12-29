#version 320 es

uniform sampler2D tex;

// The scene's cutout window, in target pixels (`SpriteStackSceneCutout`).
// `mode` 0 punches a disc out of the prop, 1 fades it; `inner` is the fraction
// of the radius where the soft edge starts (1 for a hard circle). `style` 0
// writes the soft gradient and 1 the pixel Bayer dither on `cell`-pixel cells.
// A vertex with `v_cut == 0` ignores it, and the caller neutralises the whole
// block when the scene has no cutout.
uniform Cutout {
  vec2 center;
  float radius;
  float inner;
  float fadeOpacity;
  float mode;
  float style;
  float cell;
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

// The 4x4 Bayer matrix the CPU rasteriser uses (`bayer4x4` in the core's
// `slice_cut.dart`), evaluated with float arithmetic: Impeller recompiles the
// bundle to GLSL ES 1.00 on GLES, which forbids array constructors.
float bayer2(float a, float b) {
  return 2.0 * a + 3.0 * b - 4.0 * a * b;
}

// (entry + 0.5) / 16 for the cell (x, y), the threshold `bayerAllows` uses.
float bayerThreshold(float x, float y) {
  float cx = mod(x, 4.0);
  float cy = mod(y, 4.0);
  float low = bayer2(mod(cx, 2.0), mod(cy, 2.0));
  float high = bayer2(floor(cx / 2.0), floor(cy / 2.0));
  return (low * 4.0 + high + 0.5) / 16.0;
}

// The hole's mask at `frag`: with the pixel dither on, the cell that owns the
// fragment is decided whole — cut when its share `1 - keep` beats the Bayer
// threshold, like the CPU's `bayerAllows`.
float cutout_mask_keep(vec2 frag, float keep, float style, float cell) {
  if (style < 0.5 || keep >= 1.0) {
    return keep;
  }
  float cx = floor(frag.x / cell + 0.5);
  float cy = floor(frag.y / cell + 0.5);
  return (1.0 - keep) > bayerThreshold(cx, cy) ? 0.0 : 1.0;
}

// Evaluate the source at the same integer art coordinate as the core's
// software rasteriser. Bounds prevent sampling neighbouring atlas slices.
in vec2 v_screen;
in vec4 v_gradient;
in vec4 v_bounds;
in vec4 v_grid;

vec2 art_uv() {
  if (v_grid.z <= 0.0) return v_uv;
  vec2 snapped = v_grid.xy +
      floor((v_screen - v_grid.xy) / v_grid.z + vec2(0.0001)) * v_grid.z;
  vec2 delta = snapped - v_screen;
  vec2 sampleUv = v_uv + v_gradient.xy * delta.x + v_gradient.zw * delta.y;
  if (sampleUv.x < v_bounds.x || sampleUv.y < v_bounds.y ||
      sampleUv.x >= v_bounds.z || sampleUv.y >= v_bounds.w) {
    discard;
  }
  return sampleUv;
}

void main() {
  // Outline quad: the silhouette comes from the texel's alpha, the colour from
  // the vertex (the prop's `outlineColor`), and the texel's own colour is
  // ignored — ink is flat paint, like the CPU rasteriser's ring. The same
  // pipeline draws the ground shadow: the mask is the footprint there.
  float coverage = texture(tex, art_uv()).a * v_color.a;
  if (v_cut > 0.0) {
    // The prop stands between the camera and the cutout's subject: its ink
    // (and its shadow) is cut with it, like the layer the CPU punches.
    float keep = cutout.mode > 0.5
        ? cutout.fadeOpacity
        : cutout_mask_keep(
            gl_FragCoord.xy,
            cutout_keep(
                distance(gl_FragCoord.xy, cutout.center) /
                    max(cutout.radius, 0.0001),
                cutout.inner),
            cutout.style,
            max(cutout.cell, 1.0));
    coverage *= mix(1.0, keep, v_cut);
  }
  if (coverage <= 0.0) {
    discard;
  }
  frag_color = vec4(v_color.rgb, coverage);
}
