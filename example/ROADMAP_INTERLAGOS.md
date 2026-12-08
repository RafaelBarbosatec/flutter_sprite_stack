# Interlagos scenery roadmap

Sprite-stack props for the Interlagos example (`lib/interlagos_screen.dart`).
The circuit itself is baked into one ground texture; everything below is
geometry that stands on it and needs a sprite stack, a collider and a place in
the scene.

Status legend: `[ ]` not started · `[~]` in progress · `[x]` in the game.

## Technical constraints (settled before the first asset)

- **Billboard modules, never one long sprite.** A stack is a plane rotated by
  yaw; a 500 m wall as a single sprite collapses when seen from the side or the
  end. Everything is built as a repeatable module (12–24 m) and instanced along
  the track with the module's yaw matching the track direction.
- **Art density: 1 voxel = 0.20 m.** The car sprite is 0.27 m/px and the camera
  zooms 4.8 px per metre, so 0.20 m/px puts one art pixel on ~1 screen pixel at
  the default zoom. Finer than that is downscaled and turns to mush; coarser
  loses the fence detail.
- **`scale` is metres per art pixel.** A 120 px module × `scale: 0.2` = 24 m
  long; `sliceCount` × `spacing` × `scale` = height (14 slices → 2.8 m).
- **Yaw convention.** At `yaw: 0` the slice's **x** axis maps to world +x, and
  the slice's height (its `y`) is depth. Assets drawn with their length along
  x use `yaw = atan2(dir.dy, dir.dx)`. (The car is drawn along y, which is why
  the car uses `heading - pi/2`.)
- **Collision** comes from `const SpriteStackCollider()` — the footprint is
  derived from the stack volume, so a 120×3 slice collides as a 24 m × 0.6 m
  wall with no extra data.
- **Never ship a stack you have not looked at.** The pipeline renders a check
  sheet and an HTML turntable; the human approves the look, not the script.

## Pipeline

The venv exists because this host's `python3` has no pip:

```bash
~/venvs/sprite-stacking/bin/python <generator>.py          # writes example/sprites/<name>/slices.png
```

Two authoring routes:

1. **VoxelVolume (used for architecture).** Build boxes and call
   `export_part()` from `scripts/articulate.py`. Best for walls, fences, kerbs,
   barriers, grandstand steps — anything made of prisms. Writes a real slice
   strip, ground slice first, which is exactly what `SpriteStack.load` expects.
2. **Four orthographic views + `views_to_slices.py`.** Best for organic or
   sculpted subjects (trees, crowd, cars). Caveat: the slicer drops any view
   whose bounding box is under 14% of the biggest one, so a *thin* wall cannot
   be carved this way — its front view is too small. That is why walls use
   route 1.

Register every asset in `example/pubspec.yaml` under `flutter: assets:`, then:

```dart
final wall = await _cache.load('sprites/pit_wall/slices.png', sliceCount: 14);
```

## Round 1 — pit straight and pits

| # | Element | Module | Slices | Collider | Status |
| --- | --- | --- | --- | --- | --- |
| 1 | Pit wall (fence over concrete) | 24 × 0.6 × 2.8 m | 14 | wall | `[~]` in the game, awaiting a visual check |
| 2 | Grandstand | 48 × 14 × 11 m | 44 | solid | `[ ]` |
| 3 | Pit building | 120 × 18 × 12 m | 48 | solid | `[ ]` |
| 4 | Start gantry | 36 m span × 7 m | 28 | posts | `[ ]` |
| 5 | Advertising boards | 8 × 1.2 m | 12 | none | `[ ]` |

## Round 2 — protection and marshalling

| # | Element | Module | Slices | Collider | Status |
| --- | --- | --- | --- | --- | --- |
| 6 | Catch fence (tall wire) | 8 × 4 m | 32 | wall | `[ ]` |
| 7 | Tyre barrier | 2.4 × 0.9 m | 9 | low wall | `[ ]` |
| 8 | Guard rail / Tecpro | 6 × 1 m | 10 | wall | `[ ]` |
| 9 | Marshal post | 6 × 4 × 3 m | 18 | solid | `[ ]` |
| 10 | Timing tower | 12 × 10 × 22 m | 44 | solid | `[ ]` |

## Round 3 — atmosphere

| # | Element | Module | Slices | Collider | Status |
| --- | --- | --- | --- | --- | --- |
| 11 | Floodlight pylon | 30 m tall | 30 | post | `[ ]` |
| 12 | Hospitality tents | 20 × 15 m | 26 | solid | `[ ]` |
| 13 | Palm cluster | `palmeira/slices.png` exists | — | trunk | `[ ]` |
| 14 | Tree line | `tree/slices.png` exists | — | trunk | `[ ]` |
| 15 | Big screen | 10 × 6 m | 16 | posts | `[ ]` |

## Placement notes

- The baked ground already draws the pit lane at 26 m and its wall line at
  34 m from the centreline of the pit straight (`route[4]` → `route[6]`), on the
  `inward` side. Props go on those same lines so the 3D geometry and the
  painted texture agree.
- The straight is ~555 m, so a 24 m module gives 23 instances. Each module is
  one stack of 14 slices: keep that in mind before shrinking the module.
- `shadow: false` for long linear props (walls, rails, fences): 23 baked drop
  shadows read as a grey smear along the straight.
