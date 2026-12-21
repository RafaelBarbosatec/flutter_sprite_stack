#version 320 es

uniform sampler2D tex;

// 1 when the ground texture tiles past its edges, 0 when it is a decal and a
// sample outside 0..1 must leave the floor (and its depth) untouched.
uniform GroundInfo {
  float tiles;
}
ground_info;

in vec4 v_color;
in vec2 v_uv;
out vec4 frag_color;

void main() {
  vec2 uv = v_uv;
  if (ground_info.tiles < 0.5) {
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
      discard;
    }
  } else {
    // `uv` is in tile units (world position / tileSize), so it can be large in
    // the distance: wrap it here where the value is fresh per pixel instead of
    // leaning on the sampler's repeat at a big coordinate.
    uv = fract(uv);
  }
  vec4 texel = texture(tex, uv);
  float alpha = texel.a * v_color.a;
  // Hardware sampling with a transparent texel leaves the target (and depth)
  // untouched, like the slice pass: what is behind the hole stays visible.
  if (alpha <= 0.0) {
    discard;
  }
  frag_color = vec4(texel.rgb * v_color.rgb, alpha);
}
