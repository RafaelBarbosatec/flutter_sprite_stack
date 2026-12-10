# Sprite Stack Race

A racing game built on top of [`flutter_sprite_stack`](../../) and
[Bonfire](https://pub.dev/packages/bonfire). The car, the trees and the houses
are sprite stacks: dozens of 2D slices drawn back to front to fake a 3D volume.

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
| `lib/race/scenery.dart` | Trees and houses placed behind the barriers |
| `lib/race/skid_marks.dart` | Black tyre marks under braking, one draw call |

## Roadmap

- [x] Drivable Interlagos with variable run-off and kerbs only at corners
- [x] Tyre marks under braking
- [ ] Car selection screen: each car with its own acceleration, cornering and
      top speed
- [ ] Race weekend (grid, laps, best lap)
