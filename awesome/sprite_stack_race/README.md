# Sprite Stack Race

A racing game built on top of [`flutter_sprite_stack`](../../) and
[Bonfire](https://pub.dev/packages/bonfire). The car, the trees, the houses and
the helicopter are sprite stacks: dozens of 2D slices drawn back to front to
fake a 3D volume.

## Running

```bash
flutter pub get
flutter run -d chrome     # or an Android device
```

The engine is a path dependency (`../../`), so changes to the package are
picked up by this project without publishing anything.

## What is in here

| Path | What it does |
| --- | --- |
| `lib/home/home_screen.dart` | Race-poster home: primary action, Interlagos card |
| `lib/race/track.dart` | Interlagos centreline, barriers, kerbs, lap progress |
| `lib/race/race_screen.dart` | Bonfire game: camera, HUD, overlays, input |
| `lib/race/f1_car.dart` | Player component: physics, brake, skid emission |
| `lib/race/track_ground.dart` | The whole circuit painted once into a `Picture` |
| `lib/race/scenery.dart` | Trees, houses and the grandstand row on the start straight |
| `lib/race/baked_stack_image.dart` | Sprite stacks rasterised into textures: one draw call per prop |
| `lib/race/helicopter.dart` | Animated helicopter: pad, flight cycle, cached rotor frames |
| `lib/race/telemetry.dart` | Acceleration trace and automatic gearbox for the HUD |
| `lib/race/skid_marks.dart` | Black tyre marks under braking, one draw call |

## Cars

The garage shows three stats per car; everything else is derived from them
(`lib/race/car_spec.dart`). A 10 in a stat is exactly the hand-tuned value the
single car used before the garage existed.

| Car | Aceleração | Curvas | Velocidade | Slices |
| --- | :---: | :---: | :---: | :---: |
| F1 (vermelho/prata) | 10 | 10 | 10 | 15 |
| White (branco/vermelho) | 9 | 6 | 9 | 18 |
| Blue (azul/branco) | 6 | 9 | 8 | 15 |

Adding a car is one const in `CarSpec.roster` plus a horizontal slice strip
(one cell per slice) declared in `pubspec.yaml`.

### Pintura

The garage also picks a paint per car. `lib/race/livery.dart` recolours the
strip before it is baked: every pixel whose hue is inside a window around the
car's own paint hue is rotated to the chosen hue, keeping its saturation and
brightness — so highlights, shadows and panel lines survive, while white,
glass, tyres and black stay untouched. `applyPalette` does the same with an
exact ARGB colour map, for art authored with marker colours.

## Roadmap

- [x] Drivable Interlagos with variable run-off and kerbs only at corners
- [x] Tyre marks under braking
- [x] Garage: rotating preview and acceleration / cornering / top speed per car
- [x] Helicopter that takes off from a trackside pad, patrols and lands again
- [ ] Race weekend (grid, laps, best lap)
