---
name: flutter-sprite-stack-runtime
description: Use the flutter_sprite_stack package in Flutter and any canvas-based engine — loading strips and frame atlases, drawing with CustomPainter, turning props with yaw, attaching child stacks with SpriteStackGroup, animating frames, adding wind/sway with StackMotion, opening roofs with SliceCut, choosing between live render, bake, turntable and cache, extracting the voxel volume and greedy mesh, placing props in an orbit-camera 3D scene, walking a character with ground-plane collision, drawing the collision proxies, and picking a detail tier from frame times.
license: MIT
metadata:
  package: flutter_sprite_stack
  version: "0.12.0"
---

# Sprite-stack runtime

`flutter_sprite_stack` draws a horizontal strip of cross-sections as a solid
prop and lets you rotate it for free: `yaw` shears the slices, `pitch` squashes
them, and everything else is the same `sliceCount` draws.

```dart
final stack = await SpriteStack.load('assets/cottage.png', sliceCount: 48);
stack.render(canvas, position: groundPoint, yaw: 0.6, scale: 4);
```

## Pick the integration

| Situation | Use |
| --- | --- |
| one-off draw inside a `CustomPainter` | `stack.render(...)` |
| prop inside a game loop (Flame, Bonfire, custom) | call `stack.render(...)` from your own component |
| prop whose frames animate | `SpriteStackAnimation` + `render(frame:)` |
| character with several animations (idle, run, attack) | `SpriteStackAnimator` + `SpriteStackClip`, draw `stack`/`frame` |
| character whose clips change by state (idle → run → attack and back) | `SpriteStackStateMachine` over the animator: `addState`, `addTransition(when/onTrigger/onComplete)`, `setParameter`, `trigger`, `update(dt)` |
| scenery drawn every frame, never deforms | `stack.bake(...)` → `BakedSpriteStack` |
| the same prop repeated many times | `stack.bakeImage(...)` → `BakedSpriteStackImage` |
| prop spins constantly | `SpriteStackTurntable` (Pictures) / `SpriteStackImageTurntable` (textures) |
| recolour art at runtime (paint, team, damage) | `withPalette` / `withHueShift` |
| a part that moves on its own (steering wheels, turret) | `SpriteStackGroup` + `SpriteStackChild` |
| many instances of the same asset | `SpriteStackCache` |
| prop needs volume for a 3D scene or collision | `stack.toVolume()` + `SpriteStackMesher` |
| rotating 3D diorama over a ground plane | `SpriteStackScene` + `SpriteStackCamera` |

## CustomPainter

```dart
class StackPainter extends CustomPainter {
  StackPainter(this.stack, this.yaw);

  final SpriteStack stack;
  final double yaw;

  @override
  void paint(Canvas canvas, Size size) {
    stack.render(
      canvas,
      position: Offset(size.width / 2, size.height * 0.75),
      yaw: yaw,
      scale: 4,
    );
  }

  @override
  bool shouldRepaint(StackPainter old) =>
      old.stack != stack || old.yaw != yaw;
}
```

`position` is the **ground contact point**, not the top-left corner.

## Game engines (Flame, Bonfire, custom loop)

The package ships no engine component on purpose: it only needs a `Canvas`. In
Flame or Bonfire, wrap it in any component that exposes `render(Canvas)` and
size it from `boundsFor`:

```dart
class StackProp extends PositionComponent {
  StackProp({required this.stack, required Vector2 ground, this.yaw = 0})
      : super(position: ground, size: Vector2.zero()) {
    final b = stack.boundsFor(yaw: yaw, scale: 4);
    size = Vector2(b.size.width, b.size.height);
  }

  final SpriteStack stack;
  final double yaw;

  @override
  void render(Canvas canvas) {
    stack.render(canvas, position: Offset(size.x / 2, size.y), yaw: yaw, scale: 4);
  }
}
```

Use `priority` (or Bonfire's Y-sort) to place props behind/in front of actors.
For many props of the same asset, pre-render with `stack.bake(...)` or
`SpriteStackTurntable` and replay the `Picture` instead of rasterizing per
frame.

## Orbit scene (3D camera)

`SpriteStackScene` puts stacks in a world with an orbiting camera, still with no
engine dependency. It projects each ground point with perspective, subtracts the
camera yaw from the prop yaw, scales by depth and paints far to near.

```dart
final scene = SpriteStackScene(
  camera: SpriteStackCamera.orbit(yaw: 0.8, pitch: 0.6, distance: 900),
  zoom: 2.4,                     // art pixels per world unit at the target
  sky: const SpriteStackSky(
    top: Color(0xFF070D16),
    horizon: Color(0xFF27435E),
    bottom: Color(0xFF16232F),   // match the ground's fadeColor
  ),
  ground: const SpriteStackGround(extent: 700, step: 70),
  objects: [
    SpriteStackSceneObject(
      stack: house,
      position: const SpriteStackPoint(-230, -40, 0), // z is up
      yaw: 0.5,
    ),
  ],
);

// per frame, from a Ticker/CustomPainter
scene.camera.yaw += dt * 0.2;
scene.paint(canvas, size);
```

World units are art pixels, so a 48 px wide house is 48 units wide. `zoom` is
the scale at the camera's target plane; closer props grow. `pitch` is clamped
just short of straight down.

- `scene.projectObject(object, size)` → `position`, `depth`, `scale`, `yaw`,
  `bounds`; use `isVisibleIn(size)` to cull.
- `SpriteStackSceneObject(stack: parent, group: car)` draws a `SpriteStackGroup`
  as one prop: group bounds for culling/picking, one outline ring, one shadow.
- `SpriteStackSky` paints a gradient backdrop anchored to the ground plane's
  vanishing line (`scene.horizonY(size)`): `top` → `horizon` above the line,
  `bottom` below it. It follows the camera pitch, so orbiting keeps it still.
  Set `bottom` to the ground's `fadeColor` to hide the edge of the floor;
  `horizonFraction` pins the line for stylised backdrops. It wins over the flat
  `background`.
- `SpriteStackGround` paints the floor as near-clipped projected cells: `fill`,
  `checker` (alternates by `(ix + iy)`), `colorAt(x, y)` for procedural floors,
  `texture` for a mosaic sampled per cell, and `fadeColor`/`fadeDistance` to
  blend into the horizon. `step: 0` hides the grid lines. The texture is
  sampled, never stretched: detail is capped by `cellSize`.
- `SpriteStackFollowCamera` follows a subject: `target` chases a point
  `lookAhead` units ahead, `yaw` follows the subject's facing on the shortest
  arc, both with `1 - exp(-rate * dt)`. The lag is what makes a turn visible:
  the prop is drawn at `object.yaw - camera.yaw`, so a camera that copies the
  yaw instantly shows a sprite that never rotates.
- `scene.stats` counts `drawn` / `culled` / `behindCamera` / `tooSmall` after
  each paint; `minimumProjectedPixels` (default `0.5`) culls sub-pixel props
  before the rasterizer. No occlusion culling.
- Sorting is **per object** (painter's algorithm); intersecting props cannot
  resolve per pixel.
- The volume/mesh is not drawn — pair it with `toVolume()` for collision or
  exact bounds.
- `scene.update(dt)` runs the clock: it accumulates `scene.time`, advances every
  prop's `time` (for `StackMotion` sway) and steps `object.animation` into
  `object.frame`.

### Walking: collision, debug and quality

- `object.collider = const SpriteStackCollider()` makes a prop blocking; the
  proxy is an oriented box derived from the volume's solid footprint. No
  collider means walk-through.
- `SpriteStackCollider(layer: 1 << n)` puts the body on a layer; every query
  (`move`, `blocks`, `collisionsAt`, the rays, `hasLineOfSight`) takes `mask:`
  and only sees bodies where `(mask & layer) != 0`. No mask = every body, as
  before 0.17.
- `scene.move(position, delta:, radius:, ignore:, stepHeight:)` sweeps the
  character circle, pushes out on contact and slides; it returns a
  `SpriteStackMoveResult` (`position`, `applied`, `hits`, `collided`).
- A long body is a **capsule**: pass `capsuleAxis:` — the vector between the two
  cap centres, `forward * (length - 2 * radius)` — and the sweep uses the body's
  real length, so the nose and the tail hit while the middle is clear (a car
  should not collide with a circle that only matches its middle). `blocks` takes
  the same `capsuleAxis:`.
- Add `bounds:` (`SpriteStackWorldBounds.rect` / `.circle` with a `softMargin`)
  to keep the body in a playable region: the move is only clamped past the soft
  margin, and `result.bounds` reports `penetration`, `pushDirection`, `outside`
  and `clamped` for friction, damage or a warning.
- `scene.paintCollisionDebug(canvas, size, ...)` draws the same box `move`
  resolves, with corner posts for the height and an optional character circle.
  Turn it on before tuning a collider: it is the fastest way to see that a
  sprite and its box disagree.
- `SpriteStackSceneDetail` presets (`sharp`, `balanced`, `fast`, `minimal`) plus
  `SpriteStackQualityGovernor.frame(gapMs, moving:)` pick the detail tier from
  frame times. `applyDetail` also raises `sliceLodPixels`, so distant props draw
  fewer cross-sections as the level drops.

## Animation (frame atlas)

A frame atlas is several strips stacked vertically; `frameCount` says how many.

```dart
final torch = await SpriteStackAnimation.load(
  'assets/torch.png',
  sliceCount: 32,
  frameCount: 8,
  frameDuration: 0.12,
  loop: true,
);

// In your update loop:
torch.update(dt);

// In your draw call:
torch.stack.render(canvas, position: ground, yaw: yaw, scale: 4, frame: torch.frame);
```

Rendering cost is unchanged: `sliceCount` draws per frame.

```dart
torch.pingPong = true;         // 0→4→0 instead of wrapping
torch.onComplete = () { … };   // called once when loop == false finishes
torch.onFrame = (frame) { … }; // one call per update that changes frame
torch.play(); torch.stop(); torch.reset();
```

## Motion (sway, lean — no extra frames)

```dart
stack.render(
  canvas,
  position: ground,
  yaw: yaw,
  scale: 4,
  motion: const StackMotion(sway: 2.5, speed: 1.8, wave: 0.7),
  time: elapsedSeconds,
);
```

`StackMotion` offsets each slice by `sin(time · speed − z · wave + phase) · sway
· (z / (n−1))²`. The square pins slice 0 to the ground and moves the tip by
exactly `sway` source pixels. `lean` is a constant bend for wind direction.
Advance `time` yourself in your game loop.

## Cutaway (`SliceCut`) — roof off, interior visible

```dart
// Keep slices 0..29, drop the roof.
stack.render(canvas, position: ground, yaw: yaw, scale: 4,
  cut: const SliceCut(top: 30));

// Animate the roof off when the player walks in:
final top = 30 + 18 * (1 - roofProgress);
stack.render(..., cut: SliceCut(top: top));
```

`top` and `bottom` are in **slices**, and may be fractional. The slice sitting
exactly on the frontier dissolves with a 4×4 Bayer dither, so the pixel grid
survives. `boundsFor(cut:)` shrinks with the cut, so culling stays correct.
The default `top: double.infinity` keeps everything.

**Draw order matters.** A single stack cannot put the player *between* the front
and back walls. What works with one asset:

1. draw the house first, cut the roof;
2. draw the player after — it draws over the remaining cross-sections, reading
   as "inside" in a top-down/dollhouse camera.

If the front wall must occlude the player, split the cottage into two assets
(back walls + front walls) and draw: back, player, front.

## Particles (`SpriteStackParticleSystem`)

```dart
final smoke = SpriteStackParticleSystem(
  capacity: 256,                 // fixed pool in typed arrays
  gravity: const SpriteStackPoint(0, 0, 26), // rises: gravity is up
  drag: 0.6,
);
scene.particles = smoke;         // painted depth-sorted with the props

// Burst: one call. Continuous: emit() in an accumulator.
smoke.emit(position: hit, count: 40, scatter: 70, spread: math.pi,
    size: 2, color: const Color(0xFFFFD45A), life: 0.6);
```

- **Pixel particles** (default) are squares of `size` art pixels tinted by
  `color` → `endColor` (no atlas); `fadeIn`/`fadeOut` are fractions of `life`.
- **Stack particles** pass `stack:` (+ `frame:`): a `SpriteStack` drawn like a
  tiny prop at the camera's yaw, `size`/`endSize` as art scale, and they
  dissolve slice by slice (`SliceCut`) on fade-out instead of alpha.
- `velocity` is the cone axis (up when zero), `scatter` its top kick speed,
  `spread` its half-angle in radians; `radius` scatters the spawn over a ground
  disc; `lifeJitter` / `speedJitter` / `sizeJitter` / `spinJitter` are fractions.
- `paused`, `clear()`, `update(dt)`; the scene advances it too, and
  `scene.stats.particles` counts the last frame.
- Deterministic: `seed` replays a run exactly (the tests use it). A full pool
  recycles the oldest slot round-robin.

## Groups — children that move on their own

A strip turns as one; a group adds stacks that move by themselves (steering
wheels, a turret, a rotor). Every child slice is merged into the parent's z
order, so the group still occludes like one strip.

```dart
final car = SpriteStackGroup(
  chassis, // the strip with the front tyres cut out; the rear pair stays in
  children: [
    SpriteStackChild(name: 'wheelFL', stack: wheelL, offset: const Offset(-12, 18.5)),
    SpriteStackChild(name: 'wheelFR', stack: wheelR, offset: const Offset(12, 18.5)),
  ],
);

car.child('wheelFL')!.yaw = steer;         // per frame, by name
car.children[0].yaw = steer;               // by index
car.children.add(SpriteStackChild(         // add at runtime — plain growable list
  name: 'turret', stack: turret, offset: const Offset(0, -4), elevation: 6));
car.children.removeWhere((c) => c.name == 'turret');
car.children[0].visible = false;           // hide without removing

car.render(canvas, position: ground, yaw: heading, scale: 4);
```

- `offset` is in the parent's art px from the ground slice centre; `elevation`
  is the **parent slice the child starts on** (a turret on a roof: `elevation:
  6`); `yaw` is local, added to the parent's; `scale` multiplies the parent's;
  `frame` picks the child's atlas row.
- Only moving parts need to be children. Anything that never moves relative to
  the body is cheaper painted into the parent strip.
- `group.boundsFor(...)` is the union of parent + visible children; use it for
  culling and picking.
- **Sockets** (`sockets: {'wheelFL': SpriteStackSocket(offset: Offset(-12, 18.5))}`):
  a child takes `socket: 'wheelFL'` instead of `offset`/`elevation` (don't set
  both — asserted), and `group.socketPosition(name, yaw:, pitch:, scale:,
  spacing:, roll:, anchor:)` returns where it lands on screen, relative to the
  `render` position — use it to spawn exhaust, muzzle flashes or damage numbers
  on the part they belong to. Unknown socket name → assertion in debug.
- One buffer, one outline, one shadow for the whole group — the children cost
  their slices, not a second sprite each. Outline and shadow are group-level.
- Children with `SpriteStack.fromImage` keep no raw pixels: the group falls
  back to drawing parent then children on top, one at a time.

## Bake, turntable, cache

```dart
final baked = stack.bake(yaw: 0.6, scale: 4);   // one drawPicture
baked.draw(canvas, groundPoint);
baked.dispose();                                 // required

final turntable = SpriteStackTurntable(stack, buckets: 72, scale: 4);
turntable.warmUp();                              // bake before gameplay
turntable.draw(canvas, groundPoint, yaw);
turntable.dispose();

final stacks = SpriteStackCache.instance;
final a = await stacks.load('assets/crate.png', sliceCount: 20);
final b = await stacks.load('assets/crate.png', sliceCount: 20); // same object
```

Bake kills per-slice work but **freezes** camera, frame and motion: a baked prop
cannot sway, animate or change `yaw` continuously. Use it for scenery; use
`SpriteStackTurntable` when the scenery rotates.

A `Picture` is a **display list**: every replay re-executes one op per palette
colour. When a scene repeats a prop (a row of houses, traffic, trees), bake a
**texture** instead — one `drawImageRect` per prop, whatever the slice count:

```dart
final frame = await house.bakeImage(yaw: 0.6, scale: 4);
frame.draw(canvas, groundPoint);
frame.dispose();

final turntable = SpriteStackImageTurntable(tree, buckets: 72, scale: 4);
await turntable.warmUp();
turntable.draw(canvas, groundPoint, yaw); // one texture per draw
```

Palette variants are load-time work too. `withPalette` swaps exact ARGB marker
colours; `withHueShift` rotates a hue window while keeping saturation and
brightness. Both return a new stack (dispose it) and leave the source untouched:

```dart
final blueCar = await car.withPalette({0xFFFF00FF: 0xFF1E90FF});
final red = await car.withHueShift(fromHue: 212, toHue: 0);
```

## Bounds and hit testing

Never size a prop as `sliceWidth × sliceCount × spacing`: that ignores `yaw`,
`pitch`, the outline and the shadow.

```dart
final bounds = stack.boundsFor(yaw: yaw, scale: 4, cut: cut);
final rect = bounds.rectAt(groundPoint);  // place/hit-test with this
```

## Volume and mesh (3D groundwork)

The slices are cross-sections, so the strip also describes the prop's volume.
Use it to size, cull, collide and depth-sort props in a 3D scene. The mesh is
**not** drawn: the sprite stack keeps every pixel.

```dart
final volume = stack.toVolume();                    // load/decode only
final mesh = const SpriteStackMesher().build(volume);

volume.width; volume.depth; volume.height;          // grid, in art pixels
volume.isSolid(x, y, z);                            // out of range = false
volume.solidVoxelCount;
volume.bounds;                                      // tight box, or null
mesh.quadCount; mesh.triangleCount;
mesh.quads.first.corners;                           // voxel units, CCW from outside
mesh.quads.first.normal;
```

`x` is the slice column, `y` the slice row (depth) and `z` the slice index.
`alphaThreshold` (default `128`) decides solid vs empty; a volume is built per
frame. Stacks built with `fromImage` throw `StateError` because they keep no raw
pixels.

Faces have no colour or UV on purpose. Greedy meshing merges coplanar exposed
faces and skips faces between two solid voxels, so a solid `2×2×2` block is 6
quads (12 triangles) instead of 96. Build the volume and mesh once per asset and
frame — never every game frame.

## Pitfalls

| Symptom | Cause |
| --- | --- |
| prop is offset from where you placed it | `position` is the ground point, not top-left |
| blurry edges | non-integer `scale` with `pixelSnap: true`; use 2, 3, 4… |
| prop flickers behind other props | `priority` / Y-sort not set from the ground point |
| animation runs at fixed speed regardless of movement | drive `frame` from your own phase instead of `frameDuration` |
| baked prop never animates | `bake()` freezes frame, yaw and motion — use live render |
| bounds wrong after changing `cut` | recompute `boundsFor(cut: …)` whenever the cut moves |
| memory grows per instance | share one `SpriteStack` via `SpriteStackCache`, do not `load` per entity |
| many props and the frame drops | replaying `Picture`s re-executes per-colour ops — use `bakeImage` / `SpriteStackImageTurntable` |
| recolouring stutters | `withPalette` / `withHueShift` per frame — do it once per variant and cache the stack |
| `Picture` leaked | `BakedSpriteStack.dispose()` / `SpriteStackTurntable.dispose()` |
| texture leaked | `BakedSpriteStackImage.dispose()` / `SpriteStackImageTurntable.dispose()` |
| child ignores `StackMotion` / `SliceCut` / `sliceStep` | those apply to the parent's slices only — animate the part's own `frame`/`yaw` |
| group children drawn over the body instead of occluded | a child or the parent was built with `fromImage` (no pixels to merge) — load/decode it instead |
| "Cannot add to an unmodifiable list" on `children.add` | you passed a `const` list — leave `children` out or pass a growable list |

## More

- `references/api.md` — every parameter of every public API.
- `references/performance.md` — draw counts, memory, when to bake.
