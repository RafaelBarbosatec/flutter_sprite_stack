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

The game is split by *what a file knows about*, not by file type. `race/track/`
is the only place that knows a circuit is a spline; `race/car/` is the only
place that knows cars have wheels; `garage/` owns what a car *is*.

| Path | What it does |
| --- | --- |
| `lib/home/home_screen.dart` | Race-poster home: primary action, the circuit card |
| `lib/garage/car_spec.dart` | The roster, the three ratings and the physics derived from them |
| `lib/garage/livery.dart` | Palette swap for the paint chips |
| `lib/garage/car_select_screen.dart` | The garage: pick a car, pick a colour |
| `lib/race/race_screen.dart` | Bonfire game: camera, grid, overlays, input |
| `lib/race/race_state.dart` | Lap clock, standings and the finish rule |
| `lib/race/race_entry.dart` | One car's laps and progress |
| `lib/race/difficulty.dart` | The easy/normal/hard presets and `kBotDifficulty` |
| `lib/race/start_lights.dart` | The five-light gantry, counted inside the game loop |
| `lib/race/touch_controls.dart` | Steering pad and pedals for mobile |
| `lib/race/car/f1_car.dart` | The car component: physics, brake, skid and smoke |
| `lib/race/car/car_controller.dart` | The three numbers a car asks its driver for |
| `lib/race/car/bot_controller.dart` | Stanley opponent with a braking-limited speed profile |
| `lib/race/car/car_collision.dart` | Car-to-car contact: separates and trades momentum |
| `lib/race/track/track_layout.dart` | `TrackLayout` + `TrackPalette`: a circuit as data |
| `lib/race/track/interlagos.dart` | The Interlagos route |
| `lib/race/track/spa.dart` | The Spa-Francorchamps route |
| `lib/race/track/tracks.dart` | `kTracks`: the circuits the game ships with, in carousel order |
| `lib/race/track/upcoming_corner.dart` | The next corner: direction, tightness and distance |
| `lib/race/track/track.dart` | Centreline, barriers, kerbs and lap progress for a layout |
| `lib/race/track/track_ground.dart` | The circuit painted once into a `Picture` |
| `lib/race/track/track_tileset.dart` | The grass bed under the circuit |
| `lib/race/hud/race_hud.dart` | Position/lap pill, standings, corner sign and the speed + gear dash |
| `lib/race/hud/telemetry.dart` | Acceleration trace and automatic gearbox |
| `lib/race/world/scenery.dart` | Trees, houses and the grandstand row |
| `lib/race/world/helicopter.dart` | Pad, flight cycle and cached rotor frames |
| `lib/race/fx/skid_marks.dart` | Black tyre marks under braking, one draw call |
| `lib/race/fx/smoke.dart` | Tyre smoke under braking, pooled |
| `lib/race/render/stack_prop.dart` | A stack placed in the world with a footprint |

The sprites are baked once into textures by the package's turntables —
`SpriteStackImageTurntable` for the scenery and the cars. The game only decides
the pose each frame.

## Adding a circuit

A track is data, not code. Create one file next to `interlagos.dart`:

```dart
const TrackLayout myTrack = TrackLayout(
  id: 'my-track',
  name: 'My Track',
  officialName: 'Circuito de Teste',
  country: 'Brasil',
  countryCode: 'BR',
  startIndex: 4,          // route vertex where the start line sits
  route: [ (0, 0), (120, 0), /* ... metres, +y down */ ],
  palette: TrackPalette(grassA: Color(0xFFD9C48A)), // optional
);
```

then add it to `kTracks` in `tracks.dart`. The track picker card (outline and
the length/corners stats are computed from the route), the loading screen that
traces it, the race screen, the ground painter, the grass, the barriers, the
run-off, the bots and the HUD all read the layout — there is nothing else to
wire.

## Cars

The garage shows three stats per car; everything else is derived from them
(`lib/garage/car_spec.dart`). A 10 in a stat is exactly the hand-tuned value the
single car used before the garage existed.

| Car | Aceleração | Curvas | Velocidade | Slices |
| --- | :---: | :---: | :---: | :---: |
| F1 (vermelho/prata) | 10 | 10 | 10 | 15 |
| Ferrari 458 (vermelho) | 9.2 | 9.1 | 9.0 | 19 |
| Audi R8 GT (verde) | 9.0 | 8.8 | 8.8 | 19 |
| Corvette Z06 (laranja) | 8.8 | 8.3 | 8.9 | 19 |
| Mustang Boss 302 (amarelo) | 8.3 | 7.4 | 8.0 | 19 |
| BMW 1M (azul) | 7.7 | 9.2 | 7.4 | 19 |

Adding a car is one const in `CarSpec.roster` plus a horizontal slice strip
(one cell per slice) declared in `pubspec.yaml`. The five road cars are 19-slice
strips (30 px cells) and scale 1; the F1 is the original 15-slice strip at 0.8.
Every car's 30 px footprint is what keeps them level on the grid.

The road strips arrived from the art pass with duplicated paints, so three of
them are recoloured by `sprites/car/recolor.py` (Audi green, BMW blue, Mustang
yellow) — the script documents the rule; the F1, Ferrari and Corvette are the
original colours.

### Pintura

The garage also picks a paint per car. `lib/garage/livery.dart` recolours the
strip before it is baked: every pixel whose hue is inside a window around the
car's own paint hue is rotated to the chosen hue, keeping its saturation and
brightness — so highlights, shadows and panel lines survive, while white,
glass, tyres and black stay untouched. `applyPalette` does the same with an
exact ARGB colour map, for art authored with marker colours.

## Bots

Two opponents join the race, built from the garage roster minus the player's
car. They are ordinary `F1Car`s: same physics, same barriers, same off-track
penalty — the only difference is that [car_controller.dart](lib/race/car/car_controller.dart)
asks a `BotController` for throttle and steering instead of the keyboard.

The bot is a Stanley controller on the centreline the track already stores:

* it measures the **heading error** against a tangent 20–60 px ahead (the
  preview smooths the polyline) and the **lateral error** from the line,
  including the car's own `lane` offset;
* steering is `headingError + atan(k · crossTrack / (v + softening))`, divided
  by the angle that maps to full lock and rate-limited so the wheel does not
  snap from lock to lock in one frame;
* it brakes for the tightest `radiusAt` in the next 260 px, using
  `v = sqrt(a · r)` as the tyre model;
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

## Corrida

The flow is short: the home is a poster with a single **Jogar** button; the
garage picks the car (only the centred card's button selects — tapping the card
used to quit by accident while choosing a paint); one screen then picks the
circuit and the lap count (2, 3 or 5) and starts the race. The last picks are
remembered for the next run.

Both pickers are horizontal `PageCarousel`s: the centred card is the selection
and is drawn larger than the neighbours, which sit beside it — smaller, never
behind it. On screens too narrow for three readable cards only the centre one
is on stage and the neighbours wait just outside. Side cards are focus-only —
tapping one brings it to the centre instead of pressing its buttons — and the
circuit card is the same one the home screen used to show, with the outline
drawn from the real route and the three stats. Cards keep their state across
focus changes (keyed, stable tree), so the car preview does not reload and
flash when you swipe.

The race opens on a dark loading screen that traces the circuit from the
start/finish line and fades out over the first frames once the Bonfire world is
ready — the world itself is built one frame after the loading screen paints, so
the first thing on screen is never a blank frame. The fade only starts after the
pen has closed one full lap (`RaceLoading.lapDuration`, 2.6 s); if the world is
still loading when the lap ends, the pen goes around again. The start lights
wait for that moment too, so the countdown never runs behind the loading
screen.

The race ends when the player crosses the line on the last lap, or when every
opponent has finished. The result overlay shows the classification: position,
laps completed, best lap and total time (gap to the winner after first place).
A car's lap clock starts when it first crosses the line, so the grid behind the
line does not count as a lap.

The whole app is landscape-only on mobile (`SystemChrome.setPreferredOrientations`
in `main.dart`), and the home and garage layouts switch to compact/two-column
variants on landscape phones.

## HUD

The overlay lives on the edges, never over the car:

* **top centre** — position, lap, race time, and last/best lap underneath;
* **top right** — the running order, one row per car;
* **bottom centre** — speed, gear and the acceleration trace, in the gap
  between the steering pad and the pedals (the dash shrinks under 700 px so it
  cannot slide under a thumb);
* **top left, under the back button** — the corner sign;
* **bottom left** — the keyboard legend, desktop only.

Nothing is drawn in the middle: the camera follows the player car there, and
every panel is translucent.

### Corner sign

While a corner is within 150 m, a small sign shows which way it turns (an
arrow, mirrored for left-handers), how tight it is and how far away it is:
the word `ABERTA` / `MÉDIA` / `FECHADA` and the distance in metres. Tightness
comes from the corner's tightest radius (`< 45 m`, `< 90 m`, otherwise open).
It is the same curvature the bots brake for, so the sign cannot disagree with
the track, and it disappears when no corner is close.

## Dificuldade dos bots

`lib/race/difficulty.dart` has one enum with the whole opponent setup, and one
constant that picks the level:

```dart
// lib/race/difficulty.dart
const BotDifficulty kBotDifficulty = BotDifficulty.normal;
```

| preset | quickSkill | slowSkill | pace | rubberBand |
| --- | --- | --- | --- | --- |
| `relaxed` (Fácil) | 0.60 | 0.45 | 0.90 | 0.5 |
| `normal` (Normal) | **0.85** | **0.68** | **1.0** | **1.0** |
| `hard` (Difícil) | 0.95 | 0.82 | 1.0 | 1.0 |

`normal` is the tuning the race shipped with — the values in bold are exactly
the hard-coded ones it used before. `skill` changes how tidy and how late the
bot brakes; `pace` scales the whole corner-speed profile (it can never go above
1, because a car cannot out-brake its own tyres); `rubberBand` scales the
catch-up window, so an easy opponent will not hunt you down.

To add a level, add one enum entry. To let the player choose, pass the value
through — the plumbing already exists:

```dart
RaceScreen(car: car, laps: laps, difficulty: BotDifficulty.hard)
```

## Contato entre carros

Cars have **no blocking hitboxes**. Bonfire's version stopped both cars dead on
contact and scrubbed 40% of their speed every frame, which reads as a wall.
`CarCollisions` runs after the cars move and, for every pair that overlaps:

1. separates them by half the overlap each (clamped to the barriers);
2. trades momentum along the contact normal with restitution `0.35` — a
   rear-end pushes the car in front and slows the one behind, while a side-by-side
   rub exchanges almost nothing;
3. scrubs 2% of speed per contact frame so trading paint costs something.

Cars only carry a scalar speed along their heading, so the impulse is projected
onto that heading; the lateral part of a hit becomes the positional push.

## Roadmap

- [x] Drivable Interlagos with variable run-off and kerbs only at corners
- [x] Tyre marks under braking
- [x] Garage: rotating preview and acceleration / cornering / top speed per car
- [x] Helicopter that takes off from a trackside pad, patrols and lands again
- [x] Two bot opponents on the grid, with a timing board in the HUD
- [x] Race weekend: lap count picker, classification with best laps
- [ ] Overtaking and car-to-car avoidance
