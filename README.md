# flutter_sprite_stack

[![pub package](https://img.shields.io/pub/v/flutter_sprite_stack.svg)](https://pub.dev/packages/flutter_sprite_stack)
[![license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-%E2%89%A53.22-02569B?logo=flutter)](https://flutter.dev)
[![docs](https://img.shields.io/badge/docs-docs.page-6FA0FF)](https://docs.page/RafaelBarbosatec/flutter_sprite_stack)

📖 **Documentation:** https://docs.page/RafaelBarbosatec/flutter_sprite_stack

Render **sprite-stacking** props in Flutter with free turntable rotation.

A sprite stack is a set of horizontal cross-sections of a 3D shape. Drawing
them bottom-up — each one rotated and vertically squashed — produces a fake-3D
billboard you can spin in any direction. It is the same trick pixel-art games
have used since the 90s, with a **1x art-pixel software rasterizer** and no 3D
pipeline.

For GPU rendering with depth testing and instancing, see the
[GPU package guide](https://docs.page/RafaelBarbosatec/flutter_sprite_stack/guide/gpu).
It covers native Impeller apps and WebGL2 browsers.

![Turntable of the example F1 car](https://raw.githubusercontent.com/RafaelBarbosatec/flutter_sprite_stack/32573314f88fc7c9f1e936ae54706f03b7c9e67f/doc/turntable.gif)

*The example F1 car spinning at runtime — four arbitrary angles of a 15-slice
strip, not 8 pre-baked directions.*

```
slices (ground slice on the left)
┌────┬────┬────┬────┬────┐
│ 0  │ 1  │ 2  │ …  │ 23 │   each slice: top-down cross-section
└────┴────┴────┴────┴────┘
        ↓ render bottom-up
      ╱▔▔╲        yaw     → rotation around the vertical axis
     │    │       pitch   → camera tilt (0 = edge-on, π/2 = top-down)
      ╲__╱        spacing → lift between slices
```

## Features

- **Free rotation**, not 8 or 16 baked directions: any `yaw` at runtime.
- **Cheap**: one texture, a 1x art-pixel software rasterizer, nearest-neighbour filtering.
- **Cheap to repeat**: bake a prop into a texture and draw it with one
  `drawImageRect`, or bake a turntable of textures for a spinning prop.
- **Runtime recolouring**: swap exact ARGB marker colours or rotate a hue
  window, once per variant.
- **Groups**: attach child stacks to a parent (wheels, turrets, rotors) and
  give each its own offset, height, local yaw, scale and frame.
- **Pixel-art finish**: crisp 1 px ink outline and a projected ground shadow,
  matching the reference `viewer.html` look.
- **Tiny API**: load a strip, call `render`.
- **Gameplay queries included**: collision identity and contact events, picking,
  tap-to-ground, 3D rays, line of sight and field of view — all against the same
  proxy boxes.
- **Flutter and any canvas-based engine**: `CustomPainter` for plain canvases;
  in Flame, Bonfire or a custom loop, call `render` from your own component.
- **No 3D engine, no shaders, no platform channels** — it is just `Canvas`.

## Installation

```bash
flutter pub add flutter_sprite_stack
```

Or add it manually:

```yaml
dependencies:
  flutter_sprite_stack: ^0.12.0
```

Requires Flutter 3.22+ and Dart 3.5+. Works on every platform Flutter supports,
including web.

## Quick start

```dart
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

final robot = await SpriteStack.load(
  'assets/robot_stack.png',
  sliceCount: 24, // must divide the image width exactly
);

// Any Canvas: bottom-centre is the ground contact point.
robot.render(
  canvas,
  position: const Offset(160, 240),
  yaw: 0.6,                        // radians
  pitch: SpriteStack.defaultPitch, // asin(0.75), the reference 0.75 squash
  scale: 6,                        // integer scale keeps pixels crisp
  spacing: 1,                      // lift per slice, in source pixels
  roll: 0,                         // screen-space tilt (bank/lean), radians
  rollPivot: 0,                    // 0 = feet planted, 0.5 = body middle
  outline: true,                   // crisp 1 px ink outline around the stack
  shadow: SpriteStackShadowMode.cast, // none / cast / only
);
```

`yaw` and `pitch` pick the viewpoint; `roll` tilts the finished sprite in screen
space, like the pitch squash: a drawing effect, not a re-projection. It rotates
the silhouette without revealing a new side of the prop — for that, turn `yaw`.
Pivot it at the feet (`0`, a grounded lean) or at the body middle (`0.5`, a
banked aircraft). `boundsFor` accounts for it, so culling stays correct.

`shadow` paints the projected ground shadow as a black tint at 33% alpha;
`shadowColor` and `outlineColor` override the two passes when the ground calls
for something else — the example app asks for a light grey, because its cards
are pale. `shadowOffset` (art pixels, default `(2, 3)`) is where the light
throws that shadow: turn it to move the sun, and nothing else on the prop
moves. It is a translation, not a stretch — a few pixels each way reads as a
light direction, a long one leaves the shadow floating. `shadow` is a
`SpriteStackShadowMode`: `cast` (the default) draws the prop with its shadow,
`none` draws the prop alone, and `only` draws just the shadow and no slices —
the primitive a game uses to keep a shadow on the floor while the body is drawn
somewhere above.

### Plain Flutter

```dart
CustomPaint(
  size: const Size(320, 320),
  painter: SpriteStackPainter(
    stack: robot,
    yaw: 0.6,
    scale: 6,
  ),
)
```

`SpriteStackPainter` anchors the stack at the bottom centre of the canvas and
re-paints when `yaw`, `pitch`, `scale`, `spacing`, `offset`, `outline`,
`shadow`, their colors or `stackPaint` change.

### Game engines (Flame, Bonfire, custom loop)

The package deliberately ships no engine component: it only needs a `Canvas`,
so it stays free of engine version constraints. In Flame or Bonfire, wrap it in
any component that exposes `render(Canvas)` and size it from the projected
bounds:

```dart
class StackProp extends PositionComponent {
  StackProp({required this.stack, required Vector2 ground, this.yaw = 0})
      : super(position: ground, size: Vector2.zero()) {
    final bounds = stack.boundsFor(yaw: yaw, scale: 4);
    size = Vector2(bounds.size.width, bounds.size.height);
  }

  final SpriteStack stack;
  final double yaw;

  @override
  void render(Canvas canvas) {
    stack.render(
      canvas,
      position: Offset(size.x / 2, size.y), // ground point
      yaw: yaw,
      scale: 4,
    );
  }
}
```

`boundsFor` gives the **projected** bounds — rotated footprint, outline and
shadow — so hit boxes, camera culling and Y sorting match what is drawn. `yaw`
spins the prop; it does **not** touch the component's own `angle`, and the
drawing stays anchored by its feet while the bounds change.

## Orbit scene (3D camera)

`SpriteStackScene` places stacks in a world with an orbiting camera — no engine
required. It projects each prop's ground point with perspective and draws far
to near. By default props stay **world-aligned**: the scene derives each prop's
visible yaw and pitch from the camera's orientation, so every prop follows the
projected ground grid and reads as a fixed object on the map while the camera
moves — orbiting turns it with the world, while a camera that only travels past
it does not rotate it. Set `billboard: true` for a true billboard that keeps a
fixed screen-space facing instead.

```dart
final scene = SpriteStackScene(
  camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6, distance: 900),
  zoom: 2.4,                       // art pixels per world unit at the target
  sky: const SpriteStackSky(
    top: Color(0xFF070D16),
    horizon: Color(0xFF27435E),
    bottom: Color(0xFF16232F),     // matches the ground's fadeColor
  ),
  ground: const SpriteStackGround(
    extent: 700,
    step: 70,
    cellSize: 70,
    checker: [Color(0xFF142430), Color(0xFF1D303D)],
    fadeColor: Color(0xFF16232F),
    fadeDistance: 2400,
  ),
  objects: [
    SpriteStackSceneObject(
      stack: house,
      position: const SpriteStackPoint(-230, -40, 0), // x, y, z (z is up)
      yaw: 0.5,
    ),
  ],
);
```

From a `Ticker` + `CustomPainter`, once per frame:

```dart
scene.camera.yaw += dt * 0.2;
scene.paint(canvas, size);
```

World units are art pixels, so a 48 px wide house is 48 units wide. `zoom` is
the scale at the camera's target plane; objects closer to the camera grow.

| Piece | Meaning |
| --- | --- |
| `SpriteStackCamera.orbit(yaw:, pitch:, distance:, target:)` | Camera on a sphere around `target`; `pitch` is clamped just short of top-down |
| `SpriteStackScene(camera:, zoom:, background:, sky:, ground:, cutout:, objects:)` | Projects, depth-sorts and draws the props; `sky` wins over the flat `background` |
| `SpriteStackSceneObject(stack:, position:, yaw:, billboard:, scale:, frame:, cut:, motion:, collider:)` | A prop; `position` is the centre of its footprint. `yaw` is its world facing by default (`billboard: false`); set `billboard: true` for a fixed screen facing. `collider` makes it block movement |
| `SpriteStackSky(top:, horizon:, bottom:, horizonFraction:)` | Gradient backdrop anchored to the ground plane's vanishing line |
| `SpriteStackGround(extent:, step:, color:, axisColor:, cellSize:, fill:, checker:, colorAt:, fadeColor:, fadeDistance:)` | Ground plane + grid; painted cells, procedural colors and distance fade |
| `scene.projectObject(object, size)` | Screen footprint centre, depth, scale, render yaw, render pitch and bounds |
| `SpriteStackFollowCamera(positionRate:, yawRate:, lookAhead:, height:, deadZone:)` | Third-person follow with exponential lag |
| `scene.stats` | `drawn` / `culled` / `behindCamera` / `tooSmall` from the last paint |
| `scene.horizonY(size)` | Screen y of the horizon; can fall outside the canvas |

**Sky and horizon.** `SpriteStackSky` paints a vertical gradient behind
everything, anchored to the horizon — the vanishing line of the ground plane,
the same line `scene.horizonY(size)` reports. It follows the camera pitch, so
orbiting leaves it still and only tilting moves it. Above the horizon it blends
`top` → `horizon`; below it, `bottom` shows wherever the ground does not reach.
Set the ground's `fadeColor` to `bottom` so distant cells dissolve into the
backdrop instead of ending on a hard edge. `horizonFraction` pins the horizon to
a fraction of the canvas instead of deriving it from the camera.

With this projection the horizon only enters the frame at a shallow pitch: a
top-down-ish orbit fills the screen with ground, and there is no sky to see.

**Painting the ground.** The floor is drawn as projected cells clipped against
the near plane: `fill` paints a solid base, `checker` alternates colors by
`(ix + iy)`, and `colorAt(x, y)` returns a color per cell centre for procedural
floors (roads, grass, water, noise) — it is only called for cells that survive
the near-plane and off-canvas reject. `fadeColor` + `fadeDistance` blend distant
cells into the horizon, and `step: 0` hides the grid lines. Cells are flat
colors, not textures — a texture would need subdivision or a textured
rasterizer to be perspective-correct.

Sorting is per object (painter's algorithm), so two intersecting props cannot
resolve per pixel. The volume/mesh is not drawn; `SpriteStackCollider` uses the
volume for collision (below), and `SpriteStackMesher` is there when you need the
exact geometry.

**Following a moving prop.** `SpriteStackFollowCamera` aims at a point
`lookAhead` units in front of a subject and swings the camera yaw towards the
subject's facing, both with exponential, frame-rate independent smoothing
(`1 - exp(-rate * dt)`; a rate of `3` is roughly a 330 ms time constant).

```dart
final follow = SpriteStackFollowCamera(lookAhead: 60, yawRate: 3);

// per frame
follow.update(scene.camera, subject: car.position, yaw: car.yaw,
    velocity: velocity, dt: dt);
```

The lag is the point. The subject is world-aligned (the default), so the scene
derives its sprite yaw from the camera's yaw relative to the subject's own: a
camera that copied the car's yaw instantly would keep that difference at zero
and the car would never appear to rotate — the world would just spin around a
locked sprite. Trailing the subject by a fraction of a second exposes the turn.
`distance` and `pitch` stay in the caller's hands.

**Scene cutout.** When a house or a tree sits between the camera and the
avatar, pulling the camera in is one answer; the other — the one isometric and
open-world games use — is to keep the camera and cut a window through the prop.
`SpriteStackSceneCutout` follows a prop and, every frame, draws each prop in
front of it that touches the window inside its own layer:

```dart
scene.cutout = SpriteStackSceneCutout(
  subject: player,   // the window follows this prop
  radius: 84,        // device pixels
  feather: 0.45,     // soft rim
  // mode: SpriteStackCutoutMode.fade, fadeOpacity: 0.25,
);
```

`SpriteStackCutoutMode.hole` punches a soft disc out of the prop with
`BlendMode.dstOut`, revealing everything drawn behind it — the avatar, props
between the two and the floor. `SpriteStackCutoutMode.fade` drops the whole prop
to `fadeOpacity` instead, which keeps the building's silhouette readable on a
busy street. Props behind the subject are never touched, and
`scene.stats.cutouts` reports how many layers the last frame paid for: one or
two is free, ten is a fill-rate conversation.

For pixel art, `style: SpriteStackCutoutStyle.pixel` writes the same radial
ramp as an **ordered dither** on the 4×4 Bayer matrix `SliceCut` already uses:
`pixelSize` is the cell side in device pixels, every cell is either fully cut or
fully kept, and the grid snaps to the screen so the pattern stays put on the
prop while the subject walks. `feather` still decides how much of the radius
thins out, so `0.55` gives a solid core and a checkerboard rim.

**Shadows that stay on the ground.** A prop's `position.z` lifts the whole
sprite, shadow included. Set `shadowAnchor: SpriteStackShadowAnchor.ground` and
the shadow is cast at the prop's ground point while the body keeps its height,
with `shadowHeightSpread` widening and fading it as it climbs:

```dart
final heli = SpriteStackSceneObject(
  stack: helicopter,
  position: SpriteStackPoint(x, y, altitude),
  shadowAnchor: SpriteStackShadowAnchor.ground,
  shadowHeightSpread: 0.01,   // wider and lighter as z grows
);
```

**Culling.** Props behind the near plane, props whose projected bounds miss the
canvas and props smaller than `minimumProjectedPixels` (default `0.5`) never
reach `SpriteStack.render`. `scene.stats` reports what happened —
`drawn`, `culled`, `behindCamera`, `tooSmall` — which is the number to watch
when a scene gets heavy. There is no occlusion culling: a prop hidden behind
another is still drawn.

**Collision.** Give a prop a `collider` and it blocks movement; leave it `null`
and it stays walk-through scenery. The proxy is a box on the ground plane sized
from the stack volume — never from the sprite pixels — so a transparent margin
in the art does not make a prop passable, and the box turns with `object.yaw`.
`scene.move` sweeps a ground circle, pushes it out along the contact normal
(which is what makes it slide along a wall instead of stopping dead) and
returns where it ended up.

```dart
final house = SpriteStackSceneObject(
  stack: houseStack,
  position: const SpriteStackPoint(120, 40, 0),
  collider: const SpriteStackCollider(), // footprint from the volume
);

// per frame
final result = scene.move(
  player.position,
  delta: Offset(vx * dt, vy * dt),
  radius: 12,
  ignore: player,
  stepHeight: 6, // walk over anything shorter than this
);
player.position = result.position;
```

`collisionBodies()` and `blocks(position, radius: 12)` expose the same test for
spawn checks. Stacks built with `SpriteStack.fromImage` have no pixels to read,
so give them an explicit `SpriteStackCollider(size: Size(w, d), height: h)`. No
slopes, ramps or vertical movement: collision is the ground plane only.

**Capsule sweep.** A long body — a car, a desk, a boss — should not collide
with a circle that only matches its middle. Pass `capsuleAxis`, the vector
between the two cap centres: the centre line then runs from
`position - capsuleAxis / 2` to `position + capsuleAxis / 2`, rounded by
`radius` at both ends, and both ends hit and slide like a circle does.
`forward * (length - 2 * radius)` makes the capsule exactly `length` long and
`2 * radius` wide along `forward`.

```dart
// A car 72 long and 30 wide: radius 15, capsule axis 42 along its heading.
final moved = scene.move(
  car.position,
  delta: forward * speed * dt,
  radius: 15,
  capsuleAxis: forward * 42,
  ignore: car,
);
car.position = moved.position;
if (moved.collided) speed *= 0.4; // the nose, the tail or a flank hit
```

### Knowing what you hit

Every body the scene resolves carries the prop it came from, so a hit is not
just a box:

```dart
final move = scene.move(
  player.position,
  delta: step,
  radius: 12,
  ignore: player,
);
player.position = move.position;

for (final body in move.hits) {
  final prop = body.object;               // SpriteStackSceneObject?
  final door = prop?.userData;            // whatever you attached
  if (door is Door) door.open();
}
```

`SpriteStackSceneObject.userData` is a free slot for your model, entity or id.
`SpriteStackMoveResult.hitObjects` deduplicates the props and `firstHit` is the
first contact.

For standing overlap — "what am I inside of right now" — use
`collisionsAt(position, radius: 12)` instead of `blocks()`: same test, but it
returns the bodies (and their objects) instead of a `bool`.

Enter/stay/exit events come from feeding those bodies to a tracker once per
frame:

```dart
final contacts = SpriteStackCollisionTracker();

// in update()
final report = contacts.updateMove(move);   // or contacts.updateAt(scene, position)
for (final prop in report.entered) { /* started touching */ }
for (final prop in report.stayed)  { /* still touching */ }
for (final prop in report.exited)  { /* stopped touching */ }
```

The tracker remembers only the set of props touched in the previous update, so
it costs one set per character and no per-prop work. Bodies built by hand carry
no `object` and are ignored.

### Triggers

A collider blocks. `SpriteStackCollider(trigger: true)` only **reports**: `move`,
`blocks`, `raycast`, `raycastGround` and `hasLineOfSight` pass straight through
it, while `collisionsAt` and the tracker (`updateAt`) see it. That is a
checkpoint, a boost pad or a damage zone without a second collision system.

```dart
final pad = SpriteStackSceneObject(
  stack: padStack,
  position: SpriteStackPoint(0, 0, 0),
  collider: const SpriteStackCollider(size: Size(64, 64), trigger: true),
);

// per frame, after moving the car
final report = contacts.updateAt(scene, car.position, radius: 12);
for (final prop in report.entered) {
  if (prop.collider?.trigger ?? false) boost();
}
```

Triggers ignore `stepHeight` — a low pad still reports to a character walking
over it — and `collisionsAt` returns walls and triggers together, so read
`body.trigger` when the handling differs.

**Layers.** Every collider carries a `layer` bitmask (default `1`) and every
query takes a `mask`: a body is considered when `(mask & layer) != 0`. With no
mask a query sees every body, so a scene that never sets a layer behaves as
before. `const wall = 1 << 0, enemy = 1 << 1;` then
`SpriteStackCollider(layer: enemy)` and `scene.raycast(eye, aim, mask: enemy)`
— a shot that flies over the scenery and stops on enemies. `mask` is accepted
by `move`, `blocks`, `collisionsAt`, `raycast`, `raycastGround`,
`hasLineOfSight`, `collisionBodies` and `SpriteStackCollisionTracker.updateAt`;
a layer of `0` belongs to nothing.

### Scene clock

`scene.update(dt)` does the per-frame upkeep: it accumulates `scene.time`, adds
`dt` to every prop's `time` (which drives `StackMotion` sway) and steps each
prop's `animation`, copying its frame into `object.frame`. Set
`object.animation` and one call per frame is all a scene needs to stay alive.

### Pointing and tapping

Three queries turn a pointer into something the game can act on. They share the
same camera and colliders as everything above, so what you can click is what the
character can bump into.

```dart
GestureDetector(
  onTapDown: (tap) {
    // A prop under the finger — nearest to the camera wins.
    final prop = scene.objectAt(tap.localPosition, size);
    if (prop?.userData case final Npc npc) npc.talk();

    // Or a spot on the ground to walk to (null above the horizon).
    final target = scene.groundPointAt(tap.localPosition, size);
    if (target != null) walkTowards(target);
  },
)
```

```dart
// Melee reach, interaction range, aggro radius or line of sight.
final hit = scene.raycastGround(
  player.position,
  SpriteStackFollowCamera.forwardOf(player.yaw), // +Y is the prop's front
  maxDistance: 64,
  ignore: player,          // otherwise you hit yourself at distance 0
  stepHeight: 4,           // ignore curbs the character can step over
);
if (hit?.object case final Door door) door.open();
```

`groundPointAt` is the inverse of `projectPoint` on the ground plane; `objectAt`
samples the stack's own pixels (transparent corners do not block); `raycastGround` does an
exact slab test against the oriented boxes. All three are O(props with a
collider) and meant to run on input or a throttled AI tick, not per prop per
frame.

The hit area is the sprite's drawn shape, so it is only as good as the art.
Widen it in art pixels, per prop or per call — negative shrinks, and both scale
with the prop so the target feels the same at any zoom:

```dart
car.pickPadding = -2;   // wide sprite, thin wheels
coin.pickPadding = 4;   // small prop, thumb-sized target

final hit = scene.objectAt(tap.localPosition, size, padding: 6); // all props
```

### Vision

The same boxes answer "can I see it": `raycast` keeps the ray's height,
`hasLineOfSight` wraps it for a point, and `inFieldOfView` is the cone.

```dart
final eye = guard.position + const SpriteStackPoint(0, 0, 40);
final target = player.position + const SpriteStackPoint(0, 0, 20);

final inCone = scene.inFieldOfView(
  guard.position,
  SpriteStackFollowCamera.forwardOf(guard.yaw),
  player.position,
  halfAngle: 0.7,   // 80-degree cone
  maxDistance: 300,
);
final clear = scene.hasLineOfSight(
  eye,
  target,
  ignore: guard,        // the observer
  ignoreAll: [player],  // its own body would stop the line at its surface
);

final aggro = inCone && clear;
```

A body is a box from `z = 0` up to its height, so an eye above a low wall sees
over it and a shot can clear a crate — no extra colliders. `raycast` returns the
impact point with its real `z`; `hit.offset` drops it when you need the ground
position. All three are pure queries: they allocate one body list per call and
are meant for a throttled AI tick, not per prop per frame.

## Animation

Animation is a **frame atlas**: the same horizontal strips stacked vertically,
frame `0` on top. Nothing else changes — the slice format, bounds and outline
are per row.

```
frame 0  [z0][z1][z2] … [zN]   ← sliceCount per row
frame 1  [z0][z1][z2] … [zN]
…
frame 7  [z0][z1][z2] … [zN]
```

```dart
final torch = await SpriteStackAnimation.load(
  'sprites/torch.png',
  sliceCount: 32,
  frameCount: 8,
  frameDuration: 0.13,
  loop: true,
);

// In your update loop:
torch.update(dt);

// In your draw call:
stack.render(canvas, position: ground, frame: torch.frame);
```

`SpriteStackAnimation` handles timing, looping, ping-pong, `play`/`stop`/`reset`
and `onComplete`. The rendering cost does not change: an 8-frame torch still
draws `sliceCount` slices per frame. Drive `dt` through your own multiplier to
sync playback with movement or RPM.

A character with several animations — idle, run, attack — is a
`SpriteStackAnimator`: a map of named `SpriteStackClip`s, each a stack of its
own (or a frame range of one shared sheet) with its own timing:

```dart
final hero = SpriteStackAnimator({
  'idle': SpriteStackClip(idleStack, frameDuration: 0.14),
  'run': SpriteStackClip(runStack, frameDuration: 0.07),
  'attack': SpriteStackClip(attackStack, frameDuration: 0.05, loop: false),
});
hero.onComplete = (clip) {
  if (clip == 'attack') hero.play('idle');
};

// Every tick:
hero.update(dt);
hero.play(moving ? 'run' : 'idle'); // same clip: keeps its clock
hero.stack.render(canvas, position: ground, frame: hero.frame);
```

`hero.play(name)` switches clips, starting the new one at its first frame;
calling `play` with the clip already running keeps its clock, `restart: true`
rewinds, and a finished non-looping clip restarts. `hero.stacks` lists the
distinct strips, ready for `SpriteStackAtlas.pack`. In a
`SpriteStackScene`, assign `object.animation = hero` and `scene.update(dt)`
steps it, copies `frame` and switches `object.stack` when the clip changed
stacks.

Clips can name frames (`events: {2: 'attackHit'}`) and the animator reports
them through `onEvent`, walking every frame a long `dt` skipped; `speed` is a
rate multiplier and `reverse` plays the clip backwards. To move between clips
by state instead of calling `play` yourself, put a `SpriteStackStateMachine`
on top:

```dart
final machine = SpriteStackStateMachine(hero)
  ..addState('idle')
  ..addState('run')
  ..addState('attack', speed: 1.4)
  ..addTransition('idle', 'run', when: (m) => m.isTrue('moving'))
  ..addTransition('run', 'idle', when: (m) => !m.isTrue('moving'))
  ..addTransition('idle', 'attack', onTrigger: 'attack')
  ..addTransition('attack', 'idle', onComplete: true);

machine.setParameter('moving', walking);
machine.trigger('attack');          // one-shot
object.animation = machine;         // scene.update(dt) steps it from here
```

Transitions are checked after the clip advances, first match in declaration
order wins, and a trigger is cleared at the end of the update whether or not a
transition took it. The machine implements `SpriteStackFramePlayer`, so the
scene — or the GPU renderer's flat path — works with it exactly like with the
animator.

Animate transforms too when it fits better: a spinning coin, a bobbing item or a
pulsing warning light does not need frames at all.

## Motion (sway and lean)

`StackMotion` offsets each slice with a quadratic falloff from the ground, so the
base stays planted and the tip moves. It needs no extra frames — one strip is
enough for a tree, banner, kelp, grass or cape.

```dart
final motion = StackMotion(
  sway: 2.5,    // amplitude at the tip, in source pixels
  speed: 1.8,   // radians per second
  wave: 0.7,    // phase lag per slice: the motion travels up as a wave
  phase: 0,     // desync props that share the same strip
  lean: Offset.zero, // constant bend, e.g. prevailing wind (+y is down)
);

// Any Canvas:
robot.render(canvas, position: ground, motion: motion, time: elapsed);
```

Advance `time` yourself in your game loop; the package does not own a clock.

The sway is `sin(time * speed - slice * wave + phase) * sway * (slice / (n-1))²`.
The squared falloff is what pins slice `0` — it is the formula recommended by
`danielwh2/sprite-stacking`, and it is why the base does not slide.

The software rasterizer works at 1x art-pixel resolution, so motion shifts
slices in whole art pixels. That is the native grid of pixel art; for sub-pixel
smoothness at high display scales, animate the component position instead.

## Particles

`SpriteStackParticleSystem` is a pooled simulation the scene paints with its
props: `scene.particles = system`, `scene.update(dt)` advances it and the paint
depth-sorts every particle against the props, so smoke behind a house stays
behind it.

```dart
final smoke = SpriteStackParticleSystem(
  capacity: 256,
  gravity: const SpriteStackPoint(0, 0, 26), // it rises, so gravity is up
  drag: 0.6,
);
scene.particles = smoke;

// A continuous emitter is emit() in an accumulator:
var carry = 0.0;
void tick(double dt) {
  carry += 30 * dt;
  while (carry >= 1) {
    carry -= 1;
    smoke.emit(
      position: campfire,
      velocity: const SpriteStackPoint(10, 0, 0),
      scatter: 8, spread: 0.5,
      color: const Color(0xFFBFB4A8), endColor: const Color(0x009A9088),
      size: 3, endSize: 6,
      life: 1.8, fadeOut: 0.5,
    );
  }
  scene.update(dt);
}

// A burst is one call:
smoke.emit(position: hit, count: 40, scatter: 70, spread: math.pi,
    size: 2, color: const Color(0xFFFFD45A), life: 0.6);
```

Two kinds of particle share the pool:

| kind | what it draws | use for |
| --- | --- | --- |
| pixel (default) | a square of `size` art pixels, tinted by `color` → `endColor`, snapped to the art-pixel grid | sparks, dust, embers, rain — no atlas needed |
| stack (`stack: myStack`) | a `SpriteStack` + `frame`, drawn like a tiny prop at the camera's yaw, `size`/`endSize` as the art scale | leaves, petals, puffs built from a 2–4 slice stack |

`emit` takes the cone (`velocity` as the axis, `scatter` its top speed, `spread`
its half-angle in radians — `math.pi` is a sphere), `radius` for a ground-disc
spawn, jitter fractions (`lifeJitter`, `speedJitter`, `sizeJitter`,
`spinJitter`), the size ramp (`size` → `endSize`), the colour ramp
(`color` → `endColor`) and `fadeIn`/`fadeOut` as fractions of the lifetime.
`spin` rotates a pixel particle in screen space and turns a stack particle
around the vertical.

A stack particle ignores the colour ramp and dissolves from its top slice
during the fade-out (`SliceCut`) instead of lowering an alpha, so the pixel grid
survives. `paused` freezes the simulation, `clear()` empties the pool, a full
pool recycles its oldest slots round-robin, and `seed` makes a run repeatable
(the tests rely on it). `scene.stats.particles` reports how many the last frame
drew; the still-frame cache hashes the system's `revision`, so a paused system
still caches and a moving one never replays a stale frame.

## Cutaways (roof off)

`SliceCut` hides slices above (or below) a continuous frontier. Hide a house's
roof and what remains are the wall cross-sections — a dollhouse view with the
player inside.

```dart
final roof = SliceCut(top: 19);       // slices 0..18, roof gone

// Animate it: `top` is continuous, so the roof disappears slice by slice.
final roof = SliceCut(top: sliceCount * (1 - progress));

house.render(canvas, position: ground, cut: roof);
```

In a game loop, feed the cut to the draw call and recompute the bounds so
culling and hit boxes shrink with the roof:

```dart
final cut = SliceCut(top: 19);
house.render(canvas, position: ground, cut: cut);
final bounds = house.boundsFor(yaw: yaw, scale: 4, cut: cut);
```

The slice sitting at the cut is dissolved with a 4×4 Bayer dither, so the pixel
grid stays intact instead of blending the whole prop. Bounds follow the cut.

See `example/lib/cutaway_screen.dart` — the **Roof cutaway** demo in the example
app — for the house strip with presets at 29 (closed), 17 (roof off) and 7
(floor plan) slices, a free slider and a slice meter.

## Baking and spinning

The software rasterizer is CPU-bound: it rebuilds a 1x art-pixel buffer on
every call. For scenery that does not change every frame, bake it once and
replay a `Picture`:

```dart
final baked = robot.bake(scale: 4, yaw: 0.6);
baked.draw(canvas, groundPosition); // one drawPicture
// ...
baked.dispose();
```

A prop that spins should use `SpriteStackTurntable`: it bakes one frame per yaw
bucket, lazily, and quantises the angle for you. Pixel art hides the stepping,
so 48–72 buckets read as continuous rotation:

```dart
final turntable = SpriteStackTurntable(tree, buckets: 72, scale: 4);
turntable.warmUp(); // pay the cost up front

// Per frame:
turntable.draw(canvas, groundPosition, yaw);
```

Loading the same asset once per prop is wasted work too — `SpriteStackCache`
shares the decoded strip (image, RGBA read-back and footprint mask):

```dart
final stacks = SpriteStackCache();
final tree = await stacks.load('sprites/tree.png', sliceCount: 43);
final house = await stacks.load('sprites/house.png', sliceCount: 29);
```

### Textures, not display lists

A `Picture` is a **display list**: replaying it re-executes one op per palette
colour, so a row of buildings multiplies the work every frame. When the same
prop appears many times, rasterise it once into a texture instead. `bakeImage`
returns a `BakedSpriteStackImage`, and drawing it is a single `drawImageRect`
regardless of slice or colour count:

```dart
final frame = await house.bakeImage(yaw: 0.6, scale: 4);
frame.draw(canvas, groundPosition); // one drawImageRect
// ...
frame.dispose();
```

`SpriteStackImageTurntable` is the texture counterpart of
`SpriteStackTurntable`: one image per yaw bucket, baked in `warmUp()`, and a
live-render fallback until a bucket is ready.

```dart
final turntable = SpriteStackImageTurntable(tree, buckets: 72, scale: 4);
await turntable.warmUp();

// Per frame: a texture lookup, one drawImageRect.
turntable.draw(canvas, groundPosition, yaw);
```

## Palette swap

Sprite-stack art can reserve colours as **keys**. `withPalette` replaces exact
`0xAARRGGBB` values, so one strip yields every paint job, team colour or season
without re-exporting anything:

```dart
final repainted = await car.withPalette({
  0xFFFF00FF: 0xFF1E90FF, // marker magenta -> dodger blue
  0xFF00FFFF: 0xFFFFD700, // marker cyan    -> gold trim
});
```

For art without marker colours, `withHueShift` rotates a hue window instead,
keeping each pixel's saturation and brightness — highlights, shadows and panel
lines survive instead of flattening into a sticker:

```dart
final blue = await car.withHueShift(fromHue: 0, toHue: 212);
```

Both return a **new** stack and leave the source untouched. Do it once per
variant, at load time, and bake the result if the prop is drawn every frame.

See `example/lib/palette_screen.dart` — the **Palette swap** demo in the
example app — for the same car repainted by exact keys and by hue window, with
every variant cached.

## Groups (children)

A stack is one art strip, so every slice turns with the same `yaw`.
`SpriteStackGroup` adds **children**: other stacks attached to the parent, each
with its own offset, height, local yaw, scale and frame. Wheels steer, a turret
aims, a rotor spins — and only the children that move need a stack of their
own; the parts that never move relative to the body stay painted in the parent.

```dart
// 1. Load the strips once (loading screen, `onLoad`, …).
final chassis = await SpriteStack.load('sprites/car/f1_chassis.png', sliceCount: 15);
final wheelL = await SpriteStack.load('sprites/car/wheel_front_left.png', sliceCount: 12);
final wheelR = await SpriteStack.load('sprites/car/wheel_front_right.png', sliceCount: 12);

// 2. Build the group. Children are named, so they can be found by name.
final car = SpriteStackGroup(
  chassis, // the car with its front tyres erased; the rear pair stays in the art
  children: [
    SpriteStackChild(
      name: 'wheelFL',
      stack: wheelL,
      offset: const Offset(-12, 18.5), // parent art px, from the ground centre
    ),
    SpriteStackChild(
      name: 'wheelFR',
      stack: wheelR,
      offset: const Offset(12, 18.5),
    ),
  ],
);

// 3. Per frame: steer the front pair, leave everything else alone.
car.child('wheelFL')!.yaw = steer;
car.child('wheelFR')!.yaw = steer;
car.render(canvas, position: ground, yaw: heading, scale: 4);
```

### Adding, removing and reaching children

`children` is a plain, **mutable** list, read on every `render` — no
invalidate step, no rebuild:

```dart
// Add a part at runtime (a turret that pops up, a roof rack that falls off).
car.children.add(SpriteStackChild(
  name: 'turret',
  stack: turret,
  offset: const Offset(0, -4),
  elevation: 6,        // 6 parent slices above the ground plane
  yaw: aim,            // its own rotation, on top of the parent's
));

// Reach it later — by name, by index, or keep your own reference.
car.child('turret')?.yaw += 0.1;
car.children[0].visible = false; // hide without touching the list

// Remove it: drop the entry (the stack is yours to dispose, not the group's).
final turret = car.child('turret');
car.children.remove(turret);
car.children.clear();            // every child
```

A child rides the parent's projection — same `pitch` squash, same `spacing`
lift, same `scale` — and adds its own `elevation` and `yaw`. The group does not
paint the children on top of the parent: every slice of every child is sorted
into the parent's slice order and rasterised into **one** buffer, with one
outline and one shadow, so the group occludes exactly like a single strip. A
tall wheel on the far side stays visible above the body's low slices instead of
disappearing behind the whole body. Cost is one buffer for the group, plus the
children's slices — not a second sprite per child.

### Groups in a scene

A `SpriteStackSceneObject` takes the group in `group` and its parent in `stack`
(`SpriteStackSceneObject(stack: chassis, group: car, ...)`). The scene projects,
culls, picks, cuts out and paints the group as one prop using
`SpriteStackGroup.boundsFor`, keeping the children inside the prop's box. The
outline is one ring, the shadow one union mask. `scene.update(dt)` does not swap
the stack of a grouped prop, and the collider comes from the parent stack —
give the prop a `SpriteStackCollider.size` when the children should block
movement. On the GPU the same prop goes through `renderScene`; the group needs
to be in the footprint atlas (`SpriteStackFootprintAtlas.pack(..., groups: [car])`).

### Sockets (named attach points)

A `SpriteStackSocket` names a point on the parent, in the same units a child's
`offset` and `elevation` use. A child can be attached to a socket instead of
carrying the numbers, and the group can project the socket for you:

```dart
final car = SpriteStackGroup(
  chassis,
  sockets: const {
    'wheelFL': SpriteStackSocket(offset: Offset(-12, 18.5)),
    'wheelFR': SpriteStackSocket(offset: Offset(12, 18.5)),
    'exhaust': SpriteStackSocket(offset: Offset(2, -21), elevation: 3),
  },
  children: [
    SpriteStackChild(name: 'wheelFL', stack: wheelL, socket: 'wheelFL'),
    SpriteStackChild(name: 'wheelFR', stack: wheelR, socket: 'wheelFR'),
  ],
);

// Where does the exhaust land, with the camera the frame is about to draw?
final smokeAt = ground + car.socketPosition('exhaust', yaw: heading, scale: 4);
// ... hang smoke, a muzzle flash, a dust ring or a damage number there.
```

`socketPosition` runs the same projection as `render` — `yaw`, `pitch`,
`scale`, `spacing`, `anchor`, `roll` — and returns screen pixels relative to
the `position` you pass to `render`. A child with a `socket` ignores its own
`offset` and `elevation`; a name that is not in `sockets` trips an assertion in
debug builds (and falls back to the child's own `offset` in release).

See `example/lib/group_screen.dart` and `example/sprites/car/make_wheels.py`:
the demo cuts the **front** tyres out of `slices.png` into `f1_chassis.png`
(which keeps the rear pair) plus `wheel_front_left.png` /
`wheel_front_right.png` — two crops rather than a mirror, because each tyre
carries its yellow band on the outer edge — then steers only those two. Both
tyres attach by **socket**, and the **Sockets** toggle draws every projected
socket so the markers sit on the tyres and the rear wing as the car turns.

### Baking a group (steered wheels at one draw call)

Merging the slices every frame is fine for a demo and too much for a grid of
twenty cars. `SpriteStackGroupImageTurntable` bakes the group once per **pose**
— body yaw × steering — into textures, and `draw` is then a single
`drawImageRect`:

```dart
final car = SpriteStackGroup(chassis, sockets: {...}, children: [wheelFL, wheelFR]);
final poses = SpriteStackGroupImageTurntable(
  car,
  buckets: 90,      // body yaws
  steerBuckets: 5,  // full left .. straight .. full right (odd)
  steerLock: 0.5,   // radians at the outermost bucket
  scale: 4,
);
await poses.warmUp();                            // onLoad / loading screen

// Per frame — the steer input is -1..1:
poses.draw(canvas, groundPoint, heading, steer);
```

Both axes are quantised: a few degrees of yaw and half-locks of steering are
invisible on pixel art, and every pose is one texture. `warmUp` is shared
(calling it twice is a no-op), an unbaked pose falls back to a live
`group.render` so the car is never missing mid-load, and `paintBounds(yaw,
steer)` returns the box that pose paints — for culling against the body, not
the footprint. The children's `yaw` is set to each steering bucket while
baking and left straight afterwards, so hand the group to the cache while it
is in use.

## Projected bounds

`size` used to ignore yaw, so a 45° prop drew ~40% wider than its hit box.
`boundsFor` returns the real projected `size` plus the `ground` point, which is
what the component uses for culling and hit testing:

```dart
final bounds = stack.boundsFor(yaw: yaw, scale: 4);
final rect = bounds.rectAt(groundPosition); // ready for Rect.contains
```

## Volume and mesh (3D groundwork)

A strip is a stack of cross-sections, so it also describes the prop's **volume**.
`toVolume()` rebuilds it as an occupancy grid, and `SpriteStackMesher` turns that
grid into the smallest set of axis-aligned quads (greedy meshing). A scene can
use the result to size, cull, collide and depth-sort a prop.

```dart
final volume = stack.toVolume();               // x = column, y = depth, z = slice
final mesh = const SpriteStackMesher().build(volume);

volume.solidVoxelCount;                        // 14 716 for the example car
volume.bounds;                                 // tight box, transparent padding trimmed
mesh.quadCount;                                // 830
mesh.triangleCount;                            // 1 660
```

Faces carry **no colour and no UV**: the mesh is geometry only, because the
sprite stack keeps the drawing job. Coplanar exposed faces are merged, and faces
between two solid voxels are skipped.

| Asset | Grid (x × y × z) | Solid voxels | Quads | Triangles |
| --- | --- | --- | --- | --- |
| `car` | 38 × 72 × 15 | 14 716 | 830 | 1 660 |
| `house` | 48 × 48 × 29 | 18 091 | 1 724 | 3 448 |
| `tree` | 33 × 33 × 43 | 19 903 | 1 435 | 2 870 |

`alphaThreshold` (default `128`) decides what counts as solid, so anti-aliased
slices do not grow a skin of semi-transparent voxels. Volumes are built per
frame, and only stacks loaded with `load`/`decode` keep the raw pixels —
`fromImage` throws a `StateError`.

The scene consumes this geometry through `SpriteStackCollider`, which projects
the volume's tight bounds onto the ground plane for movement (see
[Orbit scene](#orbit-scene-3d-camera)); the mesh is available for anything that
needs the surface itself.

## Asset format

- One **horizontal strip** PNG, every slice the same size.
- **Ground slice first** (left), top slice last (right).
- `sliceCount` is required at load time: the PNG carries no metadata.
  `sliceWidth = imageWidth / sliceCount`, `sliceHeight = imageHeight`.
- Transparent background, hard edges, no anti-aliasing.
- The front of the prop points **+Y (down)** in the source images; when driving
  it from a velocity, `yaw = atan2(vy, vx) - pi / 2`.

The strip can come from any voxel editor (MagicaVoxel layer export works) or
from four orthographic views.

## Creating assets

### Four-view pipeline (recommended)

The authoring workflow and the carving tool come from
**[danielwh2/sprite-stacking](https://github.com/danielwh2/sprite-stacking)**
(MIT) — this package exists because that project proved how well the technique
reads in motion, and it implements the same math and the same strip format.

Draw or generate four orthographic views — **TOP, SIDE, FRONT, BACK** — on a
flat background, all at the same scale, then carve them into slices:

```bash
pip install pillow numpy

python3 skills/sprite-stacking/scripts/views_to_slices.py views.png slices.png \
  --slices 24 \
  --shade 0.2 \
  --preview check.png
```

Useful flags:

| Flag | What it does |
| --- | --- |
| `--slices N` | Slice count. 15–20 chunky, 26–44 detailed, 36–56 showcase |
| `--round` | Clips each slice to the ellipse its side/front spans describe (towers, pots, balloons) |
| `--side-nose left\|right` | Which way the SIDE view faces |
| `--order auto\|reading` | Detect the four views by proportions, or trust reading order |
| `--shade 0..1` | Bakes side shading into the slices |
| `--colours N` | One shared palette across the four views |
| `--preview check.png` | Writes a contact sheet so you can inspect the result |

The same folder ships `viewer.html`, a standalone turntable/exploded/slice-scan
viewer that opens any strip you drop on it — handy for checking an asset before
wiring it into the game.

### For AI agents (skill / MCP)

The upstream repository ships an **agent skill** that teaches an assistant the
whole authoring loop: pick a tier, produce or draw a valid four-view sheet,
carve it, inspect the result, then integrate the strip. It works with Claude
Code, Codex, Cursor, OpenCode, Gemini CLI and any agent that can read a
`SKILL.md`:

```bash
npx skills add danielwh2/sprite-stacking
```

Manual installation:

| Agent | Folder |
| --- | --- |
| Claude Code | `~/.claude/skills/` |
| Codex, Cursor, OpenCode, Gemini CLI, Pi | `~/.agents/skills/` |

The skill includes `SKILL.md`, `references/engines.md` (Web/Godot/Unity/Phaser
recipes), `scripts/views_to_slices.py` and `scripts/viewer.html`. Agents that
support MCP can expose that workflow as tools by wrapping the script; the
output format is exactly what `SpriteStack.load` consumes.

### Agent skills (AI coding assistants)

Two skills ship inside the package, following the
[Dart package skills](https://dart.dev/ai/package-skills) convention. They give
your coding agent the real API, the asset math and the failure modes of this
package instead of a plausible guess.

| Skill | What it teaches |
| --- | --- |
| `flutter-sprite-stack-assets` | turning four views into a strip, building frame atlases, and the `validate_atlas.py` / `make_atlas.py` scripts |
| `flutter-sprite-stack-runtime` | `render`, `boundsFor`, components, animation, `StackMotion`, `SliceCut`, bake/turntable/cache, image bake and palette swap |

#### 1. Install them in your app

```bash
# run inside your Flutter project, with flutter_sprite_stack as a dependency
dart run skills@ get -p flutter_sprite_stack
```

An interactive picker lists both skills; press <kbd>Enter</kbd> to install them
into your agent's skills directory. Non-interactive variants:

```bash
dart run skills@ get -p flutter_sprite_stack --all
dart run skills@ get -p flutter_sprite_stack -s flutter-sprite-stack-runtime
```

> `skills@` is resolved by `dart run` on first use, so there is nothing to
> install globally. Requires the Dart SDK that ships with Flutter.

#### 2. Where they land

```text
your_app/
├── .agents/skills/
│   ├── flutter-sprite-stack-assets/
│   │   ├── SKILL.md
│   │   ├── references/
│   │   └── scripts/
│   └── flutter-sprite-stack-runtime/
│       ├── SKILL.md
│       └── references/
└── .config/dart_skills/      # install/update tracking
```

Commit both, or ignore both. If you ignore `.agents/skills/`, add
`.config/dart_skills/` to `.gitignore` too — the CLI needs it to detect local
edits on the next `get`.

#### 3. Ask your agent

With the skills installed, prompts like these produce code that compiles:

```text
Slice this four-view sheet into a 24-slice stack and validate it.
Add a 5-frame walk atlas to my game and drive it from the player speed.
Make this tree sway in the wind without adding frames.
Drop the cottage roof when the player walks in, and keep the bounds correct.
Why does my prop wobble while it rotates?
```

#### 4. Update and remove

```bash
dart run skills@ get -p flutter_sprite_stack   # update after a package bump
dart run skills@ list                          # what is installed
dart run skills@ remove -p flutter_sprite_stack
dart run skills@ prune                         # drop skills of removed deps
```

The CLI tracks the installed files: if you edited a skill locally, `get` asks
whether to keep your version or take the upstream one.

#### What you actually gain

| Task | Without the skill | With the skill |
| --- | --- | --- |
| Loading an asset | agent guesses `sliceCount`, invents parameters | knows `load(path, sliceCount:, frameCount:)` and that the numbers are not stored in the PNG |
| Sizing / hit box | `sliceWidth * sliceCount` | `boundsFor(yaw:, scale:)` with the projected rect |
| Animation | invents a sprite-sheet API | `SpriteStackAnimation`, `render(frame:)`, frame atlas layout |
| Sway | authors 6 extra frames | `StackMotion(sway:, speed:, wave:)` |
| Roof cutaway | hides the whole sprite | `SliceCut(top:)`, dither at the frontier, bounds follow the cut |
| Broken asset | trial and error in game | `validate_atlas.py` reports the gap, pivot drift or opaque background |
| Performance | one `load` per entity | `SpriteStackCache`, `bake`, `SpriteStackTurntable` |

#### Version note

The skills travel with the package version, so `-p flutter_sprite_stack` needs a
published `0.12.0` or newer. To track the repository's `main` instead, install
them straight from the repository:

```bash
dart run skills@ add https://github.com/RafaelBarbosatec/flutter_sprite_stack
```

The skills are linted in CI with
[`skills_lint`](https://pub.dev/packages/skills_lint), so a malformed
`SKILL.md` fails the build. Full walkthrough: **Agent Skills** in the
[docs](https://docs.page/RafaelBarbosatec/flutter_sprite_stack/guide/agent-skills).

**Credit:** the four-view carving pipeline, the skill and the viewer are by
Daniel White ([danielwh2/sprite-stacking](https://github.com/danielwh2/sprite-stacking),
MIT). This package is the Flutter runtime for the strips that pipeline
produces.

## API

| Member | Meaning |
| --- | --- |
| `SpriteStack.load(path, sliceCount:)` | Loads a strip from a Flutter asset |
| `SpriteStack.decode(bytes, sliceCount:)` | Decodes a strip from memory |
| `SpriteStack.fromImage(image, sliceCount:)` | Wraps an already decoded `ui.Image` |
| `render(canvas, position:, yaw:, pitch:, roll:, rollPivot:, scale:, spacing:, paint:, outline:, shadow:, pixelSnap:, outlineColor:, shadowColor:, shadowOffset:)` | Draws the stack |
| `boundsFor(yaw:, pitch:, roll:, rollPivot:, scale:, spacing:, outline:, shadow:, shadowOffset:)` | Projected `size` + `ground` point |
| `toVolume(frame:, alphaThreshold:)` | Rebuilds the voxel volume from the slices |
| `SpriteStackVolume.fromPixels(...)` / `fromVoxels(...)` | Occupancy grid (`x` column, `y` depth, `z` slice) |
| `SpriteStackVolume.isSolid(x, y, z)` / `solidVoxelCount` / `bounds` | Occupancy queries and tight occupied box |
| `SpriteStackMesher().build(volume)` | Greedy-meshed, colourless surface quads |
| `SpriteStackMesh` / `SpriteStackQuad` | Quad/triangle counts, corners, normals |
| `SpriteStackScene(...)` / `paint(canvas, size)` | Projects, depth-sorts and draws stacks with an orbit camera |
| `SpriteStackCamera.orbit(...)` / `eye` / `basis` | 3D camera; `pitch` is clamped just short of top-down |
| `SpriteStackSceneObject(...)` | Stack + world position, yaw, scale, frame, cut, motion and `userData` |
| `projectObject(object, size)` | Screen point, depth, scale, render yaw, render pitch and projected bounds |
| `horizonY(size)` | Screen y of the ground plane's vanishing line |
| `SpriteStackFollowCamera(...)` / `update(camera, subject:, yaw:, velocity:, dt:)` | Third-person follow with exponential lag |
| `scene.fitCamera(points, size, yaw:, pitch:, margin:, distance:)` | Frames a whole scene like a diorama: a far (parallel-reading) distance, a target pan and the zoom that fits the points; sets and returns the zoom |
| `SpriteStackSceneCutout(...)` / `scene.cutout` | Cuts a `hole` (soft gradient or pixel Bayer dither) or `fade`s the whole prop through props between the camera and a subject |
| `SpriteStackSceneStats` / `scene.stats` | `drawn`, `culled`, `behindCamera`, `tooSmall`, `cutouts`, `slicesDrawn`, `slicesTotal` |
| `SpriteStackCollider(padding:, size:, offset:, height:, alphaThreshold:)` | Collision proxy on `object.collider`; grows from the volume or an explicit size |
| `scene.collisionBodyOf(object)` / `collisionBodies(ignore:, stepHeight:)` | Resolve one or every blocking prop to a world-space box |
| `scene.blocks(position, radius:, capsuleAxis:, ignore:, stepHeight:)` | Circle or capsule overlap test against the blocking props |
| `scene.collisionsAt(position, radius:, ignore:, stepHeight:)` | Same test, returning the bodies (and their props) instead of a `bool` |
| `SpriteStackCollisionTracker` / `SpriteStackCollisionReport` | Enter/stay/exit events from `updateMove`/`updateAt` |
| `scene.move(position, delta:, radius:, capsuleAxis:, ignore:, stepHeight:, maxSubsteps:)` | Swept, sliding movement of a circle or capsule; returns `SpriteStackMoveResult` |
| `scene.paintCollisionDebug(canvas, size, ...)` | Outlines every resolved collision box (and a character circle) over the frame |
| `scene.projectPoint(point, size)` | Projects any world point to screen; `null` behind the camera |
| `SpriteStackParticleSystem(capacity:, seed:, gravity:, drag:)` | Pooled particle simulation: `emit(...)` for a particle or a burst, `update(dt)`, `paused`, `clear()` |
| `scene.particles` | The system painted in depth order with the props; `scene.stats.particles` counts the last frame |
| `SpriteStackCollisionBody` / `SpriteStackMoveResult` | Resolved box (`overlaps`, `resolve`, `resolveCapsule`, `bounds`) and move outcome (`position`, `applied`, `hits`) |
| `SpriteStackSceneDetail` | Detail preset: cull size, ink/shadow size floors, the two passes and the slice LOD budget |
| `scene.applyDetail(detail)` | Applies a preset to the scene |
| `scene.cacheStillFrames` / `scene.stillFrameHits` | Replays the last frame while nothing changes; `clearStillCache()` drops it |
| `scene.sliceLod` / `scene.sliceLodPixels` | Drops cross-sections that land under a device pixel; per-object `sliceStep` overrides it |
| `SpriteStackQualityGovernor` | Picks a detail level from frame gaps, with motion-wait and backoff |
| `SpriteStackSky(top:, horizon:, bottom:, horizonFraction:)` | Gradient backdrop anchored to the horizon |
| `SpriteStackGround(...)` | Optional ground plane and grid on `z = 0` |
| `SpriteStackPoint` | World point/vector; one unit per art pixel and per slice |
| `bake(yaw:, pitch:, scale:, spacing:, ...)` | Renders once into a `BakedSpriteStack` (a `Picture`) |
| `bakeImage(yaw:, pitch:, scale:, spacing:, ...)` | Rasterises once into a `BakedSpriteStackImage` (a `ui.Image` texture) |
| `withPalette({argb: argb})` | New stack with exact ARGB colour substitutions |
| `withHueShift(fromHue:, toHue:)` | New stack with a hue window rotated |
| `SpriteStackTurntable(stack, buckets:, ...)` | Lazily baked yaw frames |
| `SpriteStackImageTurntable(stack, buckets:, ...)` | Lazily baked yaw textures |
| `SpriteStackAtlas.pack(stacks, maxWidth:, maxHeight:, padding:)` | Packs every slice of the set into one texture (`sliceRect(stack, slice:, frame:)`) |
| `SpriteStackCache()` | Shares decoded stacks by asset path |
| `SpriteStackAnimation.load(path, sliceCount:, frameCount:, ...)` | Loads and plays a frame atlas |
| `SpriteStackAnimation` | Timing, loop, ping-pong, `play`/`stop`/`reset` |
| `SpriteStackClip(stack, firstFrame:, frameCount:, frameDuration:, loop:, pingPong:, events:)` | One clip: a stack or a frame range of it, with its timing and named frame events |
| `SpriteStackAnimator({name: SpriteStackClip, ...}, clip:, autoPlay:, speed:, reverse:)` | Named clips of one character: `play(name)`, `update(dt)`, `stack`, `frame`, `onEvent(name)` |
| `SpriteStackStateMachine(animator, {initial})` | States (`addState`) and guarded transitions (`addTransition` with `when` / `onTrigger` / `onComplete`), `setParameter`, `trigger`, `update(dt)`; implements `SpriteStackFramePlayer` |
| `SpriteStackFramePlayer` | What `object.animation` takes: `SpriteStackAnimation`, `SpriteStackAnimator` or `SpriteStackStateMachine` |
| `render(..., frame:)` / `SpriteStackPainter.frame` | Draws a specific atlas frame |
| `StackMotion(sway:, speed:, wave:, phase:, lean:)` | Per-slice sway/lean, no extra frames |
| `SliceCut(top:, bottom:)` | Hides slices above/below a frontier (roof cutaway) |
| `sliceWidth`, `sliceHeight`, `sliceSize`, `sliceCount` | Strip geometry |
| `heightFor(pitch:, spacing:)` | Rendered height in source pixels |
| `SpriteStack.defaultPitch` | `asin(0.75)` rad (~49°) |
| `dispose()` | Releases the decoded image |
| `SpriteStackGroup(stack, {children, sockets})` / `render(...)` / `boundsFor(...)` | Parent stack with child stacks merged into one strip |
| `SpriteStackChild(name:, stack:, socket:, offset:, elevation:, yaw:, scale:, frame:, visible:)` | One child; mutable pose, placed by `offset` or by `socket` |
| `SpriteStackSocket(offset:, elevation:)` / `group.socket(name)` / `group.socketPosition(name, ...)` | Named attach point on the parent, and where it lands on screen |
| `renderComposite(canvas, position:, parts:)` / `SpriteStackPart(...)` | Engine behind the group: every slice of every part in one buffer |
| `SpriteStackPainter(...)` | `CustomPainter` for plain Flutter |

`pitch` is clamped to `0..π/2` and its squash to `0.08..1`, so the stack never
collapses to nothing.

## Performance

- The software rasterizer renders into a 1x art-pixel buffer with nearest
  inverse sampling, then draws the opaque pixels grouped by color as integer
  squares. Cost scales with the source art area times the number of slices —
  **not** with the size on screen, because the buffer is built at 1:1 and only
  scaled when it is blitted. That is why a prop drawn tiny still costs a full
  rasterisation pass, and why slice LOD below pays off.
- The `fromImage` fallback keeps the old per-slice `drawImageRect` path (one
  draw per slice, plus four outline passes when enabled).
- If a scene gets heavy, bake it: `stack.bake(...)` replays a `Picture` with a
  single draw call, and `SpriteStackTurntable` bakes a whole rotation lazily.
- Cache the `SpriteStack` (and therefore the `ui.Image` and the RGBA buffer)
  per asset with `SpriteStackCache`, not per instance.
- `pixelSnap` (on by default) rounds the ground anchor to whole pixels, so a
  moving prop does not shimmer between pixel rows.
- Keep `scale` at an integer value and filtering at nearest for crisp pixels.
- Y-sort whole stacks by their ground point; never interleave slices of two
  props.
- Build the volume and the mesh **once per asset and frame**, not per frame of
  gameplay. They are static data; a volume is a byte per voxel and a mesh is
  just a list of quads.
- A `SpriteStackScene` projects and depth-sorts per object, then draws each one
  with the same per-slice cost as a standalone stack. Share decoded stacks via
  `SpriteStackCache`, and `projectObject(...)` already gives you the projected
  bounds for culling.
- Collision is lazy: the volume behind a `SpriteStackCollider` is built once
  per object and cached, and `scene.move` rejects the whole sweep against the
  bodies' world AABBs before running any substep. Walking in open space costs
  one pass over the blocking props.
- **Detail LOD by size.** Ink and the ground shadow are each a full sweep of
  the rasterizer's buffer. `outlineMinimumPixels` and `shadowMinimumPixels`
  drop them for props only a few pixels across, where the 1 px ring is most of
  the prop and reads as a blot; `drawOutlines` / `drawShadows` turn a pass off
  for the whole scene. `SpriteStackSceneDetail` has ready presets.
- **Slice LOD by distance.** When a prop is drawn below 1:1, its cross-sections
  land closer together than a device pixel and the downscale merges them.
  `SpriteStackScene.sliceLod` (on by default) then draws every `N`th slice, each
  one still at its true height, so the silhouette does not move and the
  rasterizer skips work the screen could not show. Drawn slices stay within
  `sliceLodPixels` device pixels of each other (default `1`);
  `SpriteStackSceneObject.sliceStep` overrides it for one prop and
  `sliceLod = false` turns it off. `scene.stats.slicesDrawn` / `slicesTotal`
  report the saving.
- **A still frame is one draw call.** With `cacheStillFrames = true` the scene
  records its frame and replays a `Picture` while nothing that affects the
  picture changes. A moving camera pays only a hash per frame; a still diorama
  stops re-rasterising every prop, which is the biggest saving this renderer
  has. Off by default: the cache cannot see a `colorAt` that reads captured
  state (call `clearStillCache` if you swap a stack image).
- **Let the frames pick the detail.** `SpriteStackQualityGovernor` takes the
  gap between frames and returns a `SpriteStackSceneDetail` when the level
  should change. It judges windows (median plus share of long frames), waits
  for the camera to move so the change does not pop, and backs off
  exponentially so it cannot flicker between two levels. Apply it with
  `scene.applyDetail`. Stepping down also loosens the slice LOD budget (`1`,
  `1.5`, `2`, `3` device pixels), so distant props thin their cross-sections
  along with the ink and shadows.

## Limitations

- **Painter's algorithm**: props that intersect each other cannot resolve per
  voxel. Two overlapping stacks draw in `priority` order.
- **Scene sorting is per object too**: `SpriteStackScene` orders props by the
  camera depth of their ground point, not per pixel.
- **No per-voxel lighting or reflections.** The built-in shadow is a flat
  projected ground shadow; shading has to be baked into the slices — the
  carving script does that with `--shade`.
- **The volume/mesh does not render.** It is geometry for sizing, culling,
  collision and depth sorting; `SpriteStack` still draws every pixel.
- **Collision is a box on the ground plane.** The proxy is the volume's tight
  bounds projected down, so an L-shaped or diagonal prop collides as one
  rectangle and can block empty corners. There are no slopes, ramps, step-up
  onto props or vertical movement; `stepHeight` only ignores short bodies
  entirely. Props never push each other.
- **Vision uses the same boxes.** `raycast`, `hasLineOfSight` and `inFieldOfView`
  test the proxy box in 3D, with no per-voxel silhouette: a tall thin wall
  blocks its whole rectangle and an L-shaped prop blocks its bounding footprint.
- **Uniform slices only**: `sliceCount` must match the asset and divide its
  width exactly.
- A very large `scale` plus many slices costs fill rate; cache or pre-bake if
  it shows up in a profile.

## Example

```bash
cd example
flutter run -d chrome
```

The demo ships a Formula 1 car, a cottage and a leafy green tree carved
with the sprite-stacking skill (`example/sprites/car/slices.png`,
`example/sprites/house/slices.png` and `example/sprites/tree/slices.png`) plus
the generated `robot_stack.png`, with sliders for yaw, pitch, scale and spacing
plus toggles for auto-spin, the 1 px outline and the ground shadow.

The scene demos are in the app bar: **orbit**, **walk with collision**, chase
camera, banked flight, helicopter and the F1 game. The walk demo drags a robot
between props with a collider on every one, and has a switch to turn collision
off and walk through them for comparison.

## Roadmap

The 3D scene work is ordered in [ROADMAP.md](ROADMAP.md): the environment, then
walking around it, then collision. The scene, collision, world bounds, the
follow camera, groups and the scene cutout are shipped; camera helpers and
occlusion are next.

## Contributing

Issues and pull requests are welcome at
[RafaelBarbosatec/flutter_sprite_stack](https://github.com/RafaelBarbosatec/flutter_sprite_stack).

## License

MIT — see [LICENSE](LICENSE).

The sprite-stacking authoring pipeline and skill referenced above are MIT,
Copyright (c) 2026 Daniel White.
