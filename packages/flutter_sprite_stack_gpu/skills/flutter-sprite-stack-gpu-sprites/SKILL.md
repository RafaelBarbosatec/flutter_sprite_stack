---
name: flutter-sprite-stack-gpu-sprites
description: Create sprite-stack art for flutter_sprite_stack_gpu — turn four orthographic views (top, side, front, back) into a visual-hull carved strip of cross-sections, choose the right density, gate the sheet before carving, validate strips and frame atlases with validate_stack.py, pack animation frames with make_frame_atlas.py, and decide between frame atlases, StackMotion, SliceCut and groups. Use when someone asks for a rotatable pixel-art prop, sprite stacking, stacked slices, a fake-3D pixel turntable, or when a stack renders with gaps, floats, wobbles or jitters.
license: MIT
metadata:
  package: flutter_sprite_stack_gpu
  version: "0.10.0"
---

# Sprite-stack art

A sprite stack is one PNG with the **horizontal cross-sections** of a prop,
ordered **bottom to top** — slice 0 is the ground contact on the left, the roof
is on the right. The GPU renderer draws the slices bottom-up with a vertical
lift (and a pitch squash) and rotates them for free: one strip gives every angle.

```
one frame (a "strip"):  slice 0 = ground, slice N-1 = top
 ┌────┬────┬────┬────┬────┐
 │ z0 │ z1 │ z2 │ …  │ zN │   each cell is the prop cut at that height
 └────┴────┴────┴────┴────┘

a frame atlas (animation): frame 0 on top, frame 1 below it, …
 row 0  [z0][z1][z2] … [zN]
 row 1  [z0][z1][z2] … [zN]
```

- `sliceCount` = number of cells (`sliceWidth = imageWidth / sliceCount`).
- `frameCount` = number of rows (`sliceHeight = imageHeight / frameCount`).
- Background **transparent**, alpha **hard** (0 or 255). The renderer keeps the
  stepped silhouette with nearest filtering — anti-aliased edges read as a halo.
- **The renderer draws the outline and the shadow**, not the art: the ink ring
  is one quad per slice shifted one pixel in the four screen directions (the
  vertex shader does the shift; the stream holds one copy) and the shadow is
  the union of the slices' alpha. Do **not** outline each slice; carve with the views' 1 px
  outline stripped (the carver below does that).

## Decide what the prop needs

| The prop… | Use | Cost |
| --- | --- | --- |
| is rigid (crate, car, house, rock) | one strip | baseline |
| flexes (tree, flag, grass, banner) | one strip + `StackMotion` at runtime | none, no extra art |
| opens up (roof off, chest) | one strip + `SliceCut` at runtime | none, no extra art |
| changes silhouette (walk cycle, rotor turn, wing flap) | frame atlas | `frameCount ×` atlas area |
| has a part that moves on its own (steering wheels, turret, rotor) | `SpriteStackGroup` + child stacks | one strip per part |

Author frames **only** when the silhouette changes. Sway, breathing, bobbing or
leaning is `StackMotion` (the GPU applies it per slice, pinned at the ground).

## Workflow

### 1. Get a four-view sheet

**TOP, SIDE, FRONT, BACK**, in one row (or 2×2 grid), same scale, on a flat
background with clear gaps. TOP looks straight down (front pointing down), SIDE
has the front pointing left.

If an image generator is available, use this prompt and swap the subject:

```
Chunky pixel art orthographic model sheet of [SUBJECT] with rich 3-tone
hue-shifted pixel shading (cool deep shadows, saturated midtones, warm
highlights), bold 3-4px stripes/accents, crisp specular pixels. Four views in
one clean 1x4 horizontal row on a flat solid white background:
1. TOP view looking straight down, front pointing DOWN.
2. SIDE view, front pointing LEFT.
3. FRONT view.
4. BACK view.
Strictly orthographic: zero perspective, zero tilt, zero 3/4 angle. Identical
scale across all four views. Bold 1px dark outline around each view, solid flat
colour clusters, zero anti-aliasing, zero soft edges, zero ground shadows, zero
grid lines, zero text, generous empty space between views.
```

No generator? Draw the four views yourself at native resolution (one pixel per
art pixel — a short Python script with `ImageDraw`, or our `png_rw.py`
helpers), with the same rules: 1 px dark outline per view, identical length /
width / height across views, upscaled 8× with nearest neighbour, pasted in one
row with ≥ 40 px gaps.

Pick density from the **closest shot**, not the file size:

- **Chunky retro** — 15–20 slices, ~25×48 px cells. Bold silhouettes, 3–4 px
  stripes, shown at 8–10×.
- **Detailed hi-bit** — 26–44 slices, 36×72 to 46×107 px. Vents, logos, windows,
  trim.
- **Hero / showcase** — 36–56 slices, up to ~148 px; more slices avoid noisy
  stepping when the prop fills the screen.

### 2. Gate the sheet before carving

1. **Orientation** — TOP front points down; SIDE front points left (else pass
   `--side-nose right`).
2. **Proportions** — TOP length = SIDE length, TOP width = FRONT/BACK width,
   SIDE height = FRONT/BACK height.
3. **Hard edges** — flat fills, crisp outlines. Soft airbrush or 1 px internal
   lines smear when the slices rotate; redraw instead of salvaging.
4. **Holes** — overhangs that show daylight in a side view survive carving;
   cavities hidden from all four silhouettes fill solid (fix by hand after
   carving).
5. **Thin parts** — posts, ropes, antennas must be ≥ 2 px wide, otherwise they
   blink in and out as the stack turns.
6. **Centred** — the stack spins about the middle of its bounding box; an
   off-centre base makes it orbit off-axis.

### 3. Carve views → slices

Use the upstream carver from `danielwh2/sprite-stacking` (Python 3 + NumPy +
Pillow, on the dev machine):

```bash
pip install pillow numpy
npx skills add danielwh2/sprite-stacking    # fetches SKILL.md + its scripts

python3 skills/sprite-stacking/scripts/views_to_slices.py views.png slices.png \
  --slices 24 --shade 0.2 --preview check.png
```

Flags that matter: `--slices` (the SIDE view's native height including its
outline, so the slices land on your pixels), `--round` (ellipse-clip each slice
for towers, pots, balloons, round canopies), `--side-nose left|right`,
`--colours N` (one shared palette across the four views).

Do **not** re-implement the carver in Dart — it is a one-off authoring step;
the package only consumes the strip. Look at `--preview` (or the viewer the
carver writes) before shipping — **never ship a stack you have not seen
rendered**.

### 4. Validate the strip

```bash
python3 scripts/validate_stack.py slices.png --slices 32
python3 scripts/validate_stack.py atlas.png  --slices 14 --frames 5
python3 scripts/validate_stack.py slices.png --slices 32 --strict   # CI
```

It catches what a PNG viewer hides: dimensions that do not split into whole
slices/frames, an opaque background, empty slices (gaps), slices whose content
wanders sideways (wobble), frame-to-frame pivot drift (jitter), semi-transparent
edges (halo). Exit code 0 = usable, 1 = errors. Fix errors before touching
Flutter.

One warning an animated clip is allowed to keep: **headroom**. A bounce or jump
leaves the top slices empty on the frames where the body sits low, and
`--strict` flags that ("harmless but wasted memory"). It is real headroom when
the clip moves the body vertically — the example's hero does this (the run
drops onto the planted foot) — so check that the *lowest* frame still fills the
canvas, run the validator without `--strict` for those assets and say why in
the PR. The other warnings (empty bottom slices = the prop floats, pivot drift,
semi-transparent edges) are always errors to fix.

### 5. Animate (frame atlas)

Render every frame on the **same canvas with the same pivot** — a smaller frame
shifts the pivot and makes the animation jump:

```bash
python3 scripts/make_frame_atlas.py torch.png \
  frames/f00.png frames/f01.png frames/f02.png frames/f03.png \
  --slices 14 --force
python3 scripts/validate_stack.py torch.png --slices 14 --frames 4
```

Keep frames few (2–8): memory is `width × height × 4 × frames` and the whole
atlas is one texture shared by every prop (`SpriteStackAtlas.pack`). Leave
**headroom slices** above the rest pose when wings/rotors/flags move up, and
give articulated props extra slices so motion never clips the top slice.

### 6. Load it

```yaml
flutter:
  assets:
    - assets/torch.png
```

```dart
final torch = await SpriteStack.load(
  'assets/torch.png', sliceCount: 32, frameCount: 8);
```

Every stack (and every frame, and every group child) must be in the list passed
to `SpriteStackAtlas.pack([...])`; pass the same list to
`SpriteStackFootprintAtlas.pack([...])` for the shadows (groups via `groups:`).

### 7. Groups: articulated parts

A part that moves on its own is a child stack of a `SpriteStackGroup` (flat
render path). Its anchor is an art-pixel offset from the **centre of the
parent's ground slice**, or a named socket:

```dart
final car = SpriteStackGroup(
  chassis,
  sockets: const {'wheelFL': SpriteStackSocket(offset: Offset(-12, 18.5))},
  children: [
    SpriteStackChild(name: 'wheelFL', stack: wheelLeft, socket: 'wheelFL'),
  ],
);
car.child('wheelFL')?.yaw = steer;
```

- The child strip is authored **around its own centre** (a wheel is one stack
  centred on its hub — the offset places it).
- Do **not** bake a moving part into the parent art (tires baked onto a car
  look rigid the moment the car steers).
- `StackMotion`, `SliceCut`, `sliceStep`, `frame` apply to the parent only.

## Rules

1. **Slice 0 is the ground contact.** An empty slice 0 makes the prop float.
2. **A slice is a filled cross-section**, not an outline. Hollow interiors are
   what a `SliceCut` reveals; do not paint the inside on every slice.
3. **One cell width for the whole strip.** Never crop slices to their content:
   each slice would be re-centred and the prop wobbles while turning.
4. **Transparent background, alpha 0 or 255.** No anti-aliasing, no soft shadow
   baked into the strip.
5. **Cell ~ square.** 16–32 px per side is a good default; tall props (cars,
   trees) use taller cells. Very wide cells waste fill rate on transparent
   pixels.
6. **Keep the frame count and slice count honest.** 43 slices × 8 frames × a
   48×48 cell is ~3 MB of atlas for one prop — and every prop of the scene
   shares one `SpriteStackAtlas` (≤ 4096 px a side).
7. **No per-slice outline or shadow in the art** — the renderer adds both.

## Continuous surfaces and wall details

- On large flat surfaces, keep the color of a material consistent through the
  visible thickness. Lighting every interior voxel differently can reveal
  repeated bands as the stack rotates. Keep deliberate highlights on caps,
  edges and other exposed faces.
- For painted windows, signs and framed pictures, extend each color of the
  motif through the visible thickness of the wall. A one-voxel decal over a
  differently colored interior can reveal thin strips at oblique angles.
  Retain a separate exterior layer when the back should look different.
- Use real depth for details that need visible relief or overhangs. Check
  these details from both sides before flattening them.
- Preview at several yaw angles, low and high pitch, and fractional zoom.
  Compare the core and GPU renders to distinguish art banding from sampling
  artifacts. Check the actual device as well as the strip preview.
- Prefer continuous color regions over adding slices solely to hide bands.
  This improves visual continuity without increasing the slice count or
  atlas dimensions. Measure frame time separately when optimizing speed.

## Diagnose a broken render

| Symptom | Cause | Fix |
| --- | --- | --- |
| gaps between cross-sections | empty slice inside the stack | fill it, or carve more slices |
| prop floats above its shadow | slice 0 empty | move the prop down in the volume before carving |
| wobbles while rotating | slices cropped/re-centred individually | re-carve with one shared cell width |
| animation jitters | frames rendered with different pivots or canvas sizes | re-render on an identical canvas; `validate_stack.py` |
| top clips when the part moves | no headroom slices | add empty slices above the rest pose |
| whole cell painted, including background | opaque background | export with alpha |
| translucent / halo edges | semi-transparent pixels | flatten alpha to 0 or 255 |
| `ArgumentError: Image WxH does not split…` | `sliceCount`/`frameCount` do not divide the image | run the validator, pass the right numbers |
| thin posts blink while turning | < 2 px parts | redraw ≥ 2 px wide |

## Scripts

Pure Python 3 standard library — no `pip install`, no Pillow, no NumPy:

```bash
# strip or frame atlas: dimensions, gaps, pivot drift, alpha hygiene
python3 scripts/validate_stack.py <png> --slices N [--frames M] [--strict] [--json]

# pack same-sized frame strips into an atlas, optionally validating
python3 scripts/make_frame_atlas.py <out.png> f0.png f1.png … --slices N [--force]
```

`png_rw.py` is the stdlib PNG reader/writer both use (handy for your own
authoring scripts).

## More

- `references/authoring-rules.md` — the upstream skill's lessons distilled,
  mapped to this pipeline (tiers, gate, carving traps, animation).
- Upstream: https://github.com/danielwh2/sprite-stacking — the carver and its
  HTML viewer live there; use them as-is.
- `flutter-sprite-stack-gpu-runtime` (this package) — the renderer API;
  `flutter-sprite-stack-gpu-world` — budgets and scene planning.
