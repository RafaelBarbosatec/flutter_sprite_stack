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
| `lib/race/car_controller.dart` | The three numbers a car asks its driver for: throttle, steering, handbrake |
| `lib/race/bot_controller.dart` | Pure-pursuit opponent: aims ahead on the centreline and brakes for the next corner |
| `lib/race/race_entry.dart` | One car's laps and progress, and the ordering behind the timing board |
| `lib/race/start_lights.dart` | The five-light gantry: counts down inside the game loop and starts the race |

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

## Bots

Two opponents join the race, built from the garage roster minus the player's
car. They are ordinary `F1Car`s: same physics, same barriers, same off-track
penalty — the only difference is that [car_controller.dart](lib/race/car_controller.dart)
asks a `BotController` for throttle and steering instead of the keyboard.

The bot is pure pursuit on the centreline the track already stores:

* it aims at `track.pointAt(nearest.s + lookAhead)`, with the lookahead growing
  with speed (45–150 px) so it does not saw at the wheel;
* it steers proportionally to the heading error and brakes for the tightest
  `radiusAt` in the next 260 px, using `v = sqrt(a · r)` as the tyre model;
* `skill` (0..1) moves the lateral grip and the top-speed cap, so the two bots
  are not clones;
* `lane` gives each bot its own offset from the centreline, or they drive in
  single file;
* a gentle rubber band (±12%) nudges the top-speed target from the gap to the
  player, so the race stays close without touching the physics.

Bots bake only 24 yaw buckets instead of the player's 90.

## Largada

The grid is a proper three-car start, all of it behind the line and 30 px
(~7.5 m) between rows, alternating sides of the centreline. The player lines up
**last**: the two bots are right in front, and the first lap is the overtake.

`StartLights` runs the Formula 1 sequence inside the Bonfire loop — five red
lights, 0.6 s apart, a 1.2 s hold with all five on, then everything goes out and
`RaceState.startRace()` fires. Every car has `holdOnGrid: true`, so nobody
creeps before the lights; the countdown starts on `onReady`, once the sprites
are baked, and cannot outlive the screen because it is a `GameComponent`, not a
`Timer`.

## Roadmap

- [x] Drivable Interlagos with variable run-off and kerbs only at corners
- [x] Tyre marks under braking
- [x] Garage: rotating preview and acceleration / cornering / top speed per car
- [x] Helicopter that takes off from a trackside pad, patrols and lands again
- [x] Two bot opponents on the grid, with a timing board in the HUD
- [ ] Race weekend (grid, laps, best lap)
