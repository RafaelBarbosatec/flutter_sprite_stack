# flutter_sprite_stack_example

Demo app for the `flutter_sprite_stack` package.

## Screens

| Screen | What it shows |
| --- | --- |
| Turntable (`lib/main.dart`) | One prop at a time, drag to rotate, sliders for yaw / pitch / scale / spacing, mobile layout with a scrollable control panel. |
| Helicopter (`lib/helicopter_screen.dart`) | Animated military helicopter: rotor frame atlas, RPM slider, hover, phone-first layout that auto-fits the prop. |
| Hero (`lib/hero_screen.dart`) | Animated character on one sheet, two clips: idle (frames 0–3) and run (frames 4–11) played by a `SpriteStackAnimator` with `SpriteStackClip` frame ranges. Runs back and forth along the plate, faces the camera when stopped; drag to orbit. |
| F1 game (`lib/f1_game/`) | Bonfire-based race using stacked props. |
| Group screen (`lib/group_screen.dart`) | `SpriteStackGroup`: the F1 chassis with two steerable front-wheel children merged into one strip. |

## Sprites

Each folder under `sprites/` is a self-contained model: a Python script builds a
voxel volume and writes `slices.png` (the strip the app loads), plus
`views.png`, `check.png` and `turntable.gif` proof sheets.

| Folder | Model | Slices | Slice size |
| --- | --- | --- | --- |
| `car/` | Formula 1 car | 15 | 38×72 |

`car/` also ships `f1_chassis.png` (the same strip with the front tyres cut
out; the rear pair stays painted in) and `wheel_front_left.png` /
`wheel_front_right.png`, built by `make_wheels.py` for the group demo. The
left and right wheels are two separate crops, not a mirror: each tyre carries
its yellow band on the outer edge.
| `house/` | Cottage with porch and fence | 29 | 48×48 |
| `tree/` | Leafy tree | 43 | 33×33 |
| `spaceship/` | Star-Wars-style starfighter (X-Wing) | 21 | 45×65 |
| `palmeira/` | Imperial palm (trunk, arching fronds, coconuts) | 26 | 25×25 |
| `helicopter/` | Animated attack helicopter (main + tail rotors, ordnance) | 24 | 68×76 |
| `hero/` | Animated hero: 12-frame atlas (4 idle + 8 run frames of one strip) | 30 | 24×24 |
| `field/` | Grass floor: tileable 64×64 grass tile + 8-slice grass tuft (for the GPU example's Field mode) | 8 | 16×16 |

Regenerate a model with:

```bash
cd sprites/palmeira   # or car, house, tree, spaceship
python3 make_volume.py

cd sprites/helicopter # animated: main + tail rotors, 8-frame atlas
python3 make_frames.py

cd sprites/hero       # animated: 4 idle + 8 run frames of one strip
python3 make_frames.py

cd sprites/field      # tileable grass tile + grass tuft strip (GPU example)
python3 make_field.py
```

`hero/make_frames.py` is self-contained (only Pillow and NumPy): it rigs the
character from boxes and an ellipsoid, poses the limbs per frame and slices the
voxels from the ground up, writing `frames.png`, `slices.png` and a
`preview.png` contact sheet.

`field/make_field.py` writes `grass_tile.png` (seamless: whole-frequency
sinusoid noise plus blade strokes that wrap with modulo) and `tuft_stack.png`
(7 thin blades over a small dark clump at ground level). Copy both into
`packages/flutter_sprite_stack_gpu/example/assets/` after regenerating.

Requires Python 3 with Pillow and NumPy. The palm script reads its export
helpers from `sprites/_stack_export.py`, which in turn uses the slicer helpers
from the sprite-stacking skill folder (`views_to_slices.py`); adjust `SLICER`
there if your skill lives elsewhere.

Remember to register any new strip in `pubspec.yaml` under `flutter: assets:`.
