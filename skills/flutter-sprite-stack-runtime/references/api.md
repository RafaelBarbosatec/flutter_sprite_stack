# API reference (0.12.0)

Everything is exported from `package:flutter_sprite_stack/flutter_sprite_stack.dart`.

## SpriteStack

| Member | Meaning |
| --- | --- |
| `SpriteStack.load(assetPath, {required sliceCount, frameCount = 1})` | Decodes a strip or atlas from a Flutter asset |
| `SpriteStack.decode(bytes, {required sliceCount, frameCount = 1})` | Same, from memory |
| `sliceWidth`, `sliceHeight`, `sliceCount`, `frameCount` | Cell geometry |
| `sliceSize` | `Size(sliceWidth, sliceHeight)` |
| `heightFor({pitch, spacing})` | Stack height in source pixels |
| `SpriteStack.squashFor(pitch)` | Vertical squash for a pitch angle |
| `SpriteStack.defaultPitch` | `0.848` rad — the reference viewer's 3/4 camera |
| `render(...)` | Draw one frame (see below) |
| `boundsFor(...)` | Projected `SpriteStackBounds` |
| `bake(...)` | Record into a `BakedSpriteStack` |
| `bakeImage({...})` | Rasterise into a `BakedSpriteStackImage` (a `ui.Image` texture) |
| `withPalette({argb: argb})` | New stack with exact ARGB colour substitutions |
| `withHueShift({fromHue:, toHue:, window:, minSaturation:})` | New stack with a hue window rotated |
| `footprintFor({frame = 0})` | Union of the opaque art of a frame, or `null` — the pivot `footprintCentre` uses |
| `anchorOffset(...)` | Screen-space shift the chosen `SpriteStackAnchor` applies |
| `SpriteStackAnchor` | `bottomCentre` (default, historical) or `footprintCentre` |
| `toVolume({frame = 0, alphaThreshold = 128})` | Rebuild the voxel volume (needs `load`/`decode`) |
| `dispose()` | Releases the decoded `ui.Image` |

### render

```dart
void render(
  Canvas canvas, {
  required Offset position,   // ground contact point
  double yaw = 0,             // radians around Y
  double pitch = defaultPitch,// 0 = edge-on, pi/2 = top-down
  double roll = 0,            // screen-space tilt, radians
  double rollPivot = 0,       // 0 = feet, 0.5 = body middle
  double scale = 1,           // keep it an integer for crisp pixels
  double spacing = 1,         // lift between slices, source pixels
  int frame = 0,              // atlas row, clamped
  StackMotion? motion,
  double time = 0,            // clock for motion, seconds
  SliceCut? cut,
  Paint? paint,               // forces the slice path (skips the software rasterizer)
  bool outline = true,        // crisp 1 px outer ring
  bool shadow = true,         // projected ground shadow
  Offset shadowOffset = const Offset(2, 3), // where the light throws it
  bool pixelSnap = true,
  SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
  Color outlineColor = const Color(0xFF181C24),
  Color shadowColor = const Color(0xFFBAC6D4),
})
```

### boundsFor

```dart
SpriteStackBounds boundsFor({
  double yaw = 0,
  double pitch = defaultPitch,
  double roll = 0,
  double rollPivot = 0,
  double scale = 1,
  double spacing = 1,
  SliceCut? cut,
  bool outline = true,
  bool shadow = true,
  SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
})
```

`roll` tilts the finished sprite in screen space around a pivot `rollPivot` of
the way up the body. Like `pitch` it is a drawing effect, not a re-projection:
the silhouette rotates, no new side appears. `boundsFor` returns the rotated
envelope.

`size` is the full projected size; `ground` is where the ground point sits
inside it. `rectAt(groundPosition)` places the rect in world space,
`localRect` is it relative to the ground point.

## SpriteStackGroup

A parent stack plus child stacks that move on their own — wheels that steer, a
turret that aims, a rotor that spins — all under one projection.

```dart
final car = SpriteStackGroup(
  chassis,
  children: [
    SpriteStackChild(stack: wheel, offset: const Offset(-14.5, -20)),
    SpriteStackChild(stack: wheel, offset: const Offset(14.5, -20)),
  ],
);

car.children[0].yaw = steer; // per frame; the other child is untouched
car.render(canvas, position: ground, yaw: heading, scale: 4);
```

| Member | Meaning |
| --- | --- |
| `SpriteStackGroup(stack, {children, sockets})` | Parent stack + list of children + named attach points |
| `group.children` / `group.child(name)` | Mutable list of children; the first child with that `name` |
| `group.sockets` / `group.socket(name)` | `SpriteStackSocket` map and lookup (`offset` + `elevation` on the parent) |
| `group.socketPosition(name, yaw:, pitch:, scale:, spacing:, roll:, anchor:)` | Where a socket lands on screen, relative to the `render` position |
| `group.render(canvas, position:, yaw:, pitch:, scale:, spacing:, roll:, ...)` | Draws the parent and every visible child as one strip |
| `group.boundsFor(...)` | Union of the parent and every visible child |
| `SpriteStackChild(name:, stack:, socket:, offset:, elevation:, yaw:, scale:, frame:, visible:)` | One child; `socket` takes the place of `offset`/`elevation` |
| `stack.renderComposite(canvas, position:, parts:)` / `SpriteStackPart(...)` | The engine: every slice of every part sorted by height into one buffer |

`offset` is in the parent's art pixels from the centre of its ground slice
(`+x` right, `+y` towards the camera at yaw 0); `elevation` lifts it in parent
slices; `yaw` is local, added to the parent's; `scale` multiplies the parent's.
Fields are mutable, so a loop can animate one child without rebuilding the
group. Children are **merged slice by slice** into the parent's z order, so the
group occludes like one strip: one buffer, one outline, one shadow, and a
part behind the body still shows above the body's lower slices.

## SpriteStackAnimation

```dart
SpriteStackAnimation.load(path, {
  required int sliceCount,
  required int frameCount,
  double frameDuration = 0.1,
  bool loop = true,
  bool pingPong = false,
  bool autoPlay = true,
})

SpriteStackAnimation(stack, {
  frameDuration = 0.1, loop = true, pingPong = false,
  onComplete, onFrame, startFrame = 0,
})
```

| Member | Meaning |
| --- | --- |
| `update(dt)` | Advance; no-op when stopped/finished |
| `frame` | Visible frame index (handles loop and ping-pong) |
| `elapsed` | Seconds of playback |
| `isPlaying`, `isFinished` | Playback state |
| `play()`, `stop()`, `reset()` | `reset()` rewinds **and pauses**; call `play()` after |
| `onComplete` | Once, when a non-looping animation reaches the last frame |
| `onFrame(int)` | After each update that changes the visible frame |

A single `update` with a long `dt` reports only the frame it lands on; skipped
frames do not fire `onFrame`.

## SpriteStackAnimator / SpriteStackClip

A character with several animations (`idle`, `run`, `attack`): named clips with
one active clock.

```dart
final hero = SpriteStackAnimator({
  'idle': SpriteStackClip(idleStack, frameDuration: 0.14),
  'run': SpriteStackClip(runStack, frameDuration: 0.07),
  'attack': SpriteStackClip(attackStack, frameDuration: 0.05, loop: false),
});
hero.onComplete = (clip) {
  if (clip == 'attack') hero.play('idle');
};
hero.update(dt);
hero.play(moving ? 'run' : 'idle'); // same clip keeps its clock
hero.stack.render(canvas, position: ground, frame: hero.frame);
```

A clip can also be a frame range of one sheet:
`SpriteStackClip(sheet, firstFrame: 4, frameCount: 8, frameDuration: 0.07)`.

| Member | Meaning |
| --- | --- |
| `SpriteStackAnimator(clips, {clip, autoPlay = true})` | Named `SpriteStackClip` map; `clip` picks the initial one (default: first key) |
| `play(name, {restart = false})` | Switch clip (starts at its first frame); same running clip resumes; a finished one-shot restarts |
| `stack`, `frame` | Active clip's stack and absolute frame — the pair to draw (`SpriteStackFramePlayer`) |
| `clip`, `current`, `frameCount` | Active clip name, descriptor, frames |
| `stop()`, `reset()`, `isPlaying`, `isFinished`, `elapsed` | Playback state |
| `onComplete(clip)`, `onFrame(frame)` | Finish of a non-looping clip; visible frame changes |
| `speed`, `reverse` | Rate multiplier (must be `> 0`) and playback direction; a reversed loop starts on frame 0 then walks back, a reversed one-shot starts on its last frame |
| `SpriteStackClip(..., events: {2: 'attackHit'})`, `onEvent(name)` | Named frame events (clip-local frame index), fired for every frame the update crossed — a long `dt` does not skip them |
| `stacks` | Distinct stacks the clips use, in clip order — `SpriteStackAtlas.pack(hero.stacks)` |

### SpriteStackStateMachine

States plus guarded transitions over an animator; implements
`SpriteStackFramePlayer`, so `object.animation = machine` lets `scene.update(dt)`
drive it.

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
machine.trigger('attack');   // one-shot, cleared at the end of the update
machine.update(dt);
```

- `addState(name, {clip, speed, reverse, restart})` — clip defaults to `name`;
  entering a state sets the animator's `speed`/`reverse` and calls `play`.
- `addTransition(from, to, {when, onTrigger, onComplete})` — at least one
  condition; first match in declaration order wins; one transition per update.
- `setParameter`/`isTrue`/`number`/`trigger`/`isTriggered`/`state`/`isIn`.
- Do not also set `animator.onComplete` or call `animator.update` when a
  machine drives the animator.

In a scene: `object.animation = hero`; `scene.update(dt)` steps it, copies
`frame` and — when the clip changed stacks — points the prop at `hero.stack`
(`SpriteStackSceneObject.stack` is mutable and drops the cached collision
volume). On the GPU flat path pass the pair:
`GpuSpriteStackDraw(stack: hero.stack, frame: hero.frame, position: ...)`.

## StackMotion

```dart
const StackMotion({
  double sway = 0,          // amplitude at the tip, source pixels
  double speed = 1.6,       // rad/s
  double wave = 0.8,        // phase lag per slice, rad
  double phase = 0,         // initial phase, rad
  Offset lean = Offset.zero // constant bend at the tip
})
```

`offsetAt(slice, sliceCount, time)` returns
`sin(time · speed − slice · wave + phase) · sway · (z/(n−1))² + lean · (z/(n−1))²`.
Slice 0 never moves. `isEmpty` is true when `sway == 0 && lean == Offset.zero`.
The software rasterizer rounds the offset to whole source pixels.

## SliceCut

```dart
const SliceCut({double top = double.infinity, double bottom = 0})
```

| Member | Meaning |
| --- | --- |
| `top` | Hide slices at or above this frontier (fractional allowed) |
| `bottom` | Hide slices below this frontier |
| `isActive` | Whether anything is hidden |
| `isVisible(slice)` / `visibilityAt(slice)` | Per-slice visibility `0..1` |
| `visibleSliceCount(sliceCount)` | Used by `boundsFor` |

A slice straddling the frontier is drawn with a 4×4 Bayer dither. Both frontiers
are clamped by the renderer, so animating `top` past the ends is safe.

## BakedSpriteStack

| Member | Meaning |
| --- | --- |
| `picture` | Recorded `ui.Picture` |
| `bounds`, `yaw`, `frame` | What was baked |
| `draw(canvas, groundPosition)` | Replays at the ground point |
| `dispose()` | Disposes the picture; drawing afterwards asserts |
| `isDisposed` | Guard for callers |

`bake()` accepts `yaw`, `pitch`, `scale`, `spacing`, `frame`, `motion`, `time`,
`cut`, `pixelSnap`, `outline`, `shadow`, `outlineColor`, `shadowColor`. It
freezes all of them.

## BakedSpriteStackImage

`await stack.bakeImage({...})` rasterises one frame into a `ui.Image` instead of
a `Picture`. A `Picture` is a display list (one op per palette colour on every
replay); a texture is one `drawImageRect` per prop. Use it when a scene repeats
a prop. It accepts the same parameters as `BakedSpriteStack` plus `roll`,
`rollPivot`, `anchor` and `sliceStep`.

| Member | Meaning |
| --- | --- |
| `image` | The baked `ui.Image`, with a transparent 3 px bleed |
| `bounds`, `yaw`, `frame`, `bleed` | What was baked |
| `destinationAt(position)` | Rect the texture occupies, for culling |
| `draw(canvas, position)` | One `drawImageRect` at the anchor point |
| `dispose()` | Releases the texture; drawing afterwards asserts |
| `isDisposed` | Guard for callers |

## Palette swap

```dart
final repainted = await stack.withPalette({0xFFFF00FF: 0xFF1E90FF});
final blue = await stack.withHueShift(fromHue: 0, toHue: 212);
```

Both return a **new** `SpriteStack` (dispose it) and leave the source untouched.
`withPalette` matches the whole `0xAARRGGBB` value and replaces RGB only, keeping
each pixel's alpha. `withHueShift` selects by hue window and keeps saturation and
brightness. One RGBA pass plus one decode per variant: never per frame.

## SpriteStackTurntable

```dart
SpriteStackTurntable(stack, {
  int buckets = 72, double pitch = SpriteStack.defaultPitch,
  double scale = 1, double spacing = 1,
  bool outline = true, bool shadow = true,
  Color outlineColor, Color shadowColor, bool pixelSnap = true,
})
```

| Member | Meaning |
| --- | --- |
| `yawStep` | `2π / buckets` |
| `bucketFor(yaw)` | Nearest bucket index |
| `frameAt(bucket)` / `frameFor(yaw)` | Bakes lazily on first use |
| `bakedFrameCount` | How many are cached |
| `warmUp()` | Bake all buckets up front |
| `draw(canvas, groundPosition, yaw)` | Draw the nearest bucket |
| `dispose()` | Dispose every baked frame |

Baking is quantised in Y only, so the prop jumps by `yawStep`; with 72 buckets
that is 5° and invisible on pixel art.

## SpriteStackImageTurntable

The texture counterpart of `SpriteStackTurntable`: one `BakedSpriteStackImage`
per yaw bucket.

```dart
SpriteStackImageTurntable(stack, {
  int buckets = 72, double pitch = SpriteStack.defaultPitch,
  double roll = 0, double rollPivot = 0,
  double scale = 1, double spacing = 1,
  bool outline = true, bool shadow = true,
  Color outlineColor, Color shadowColor, bool pixelSnap = true,
})
```

| Member | Meaning |
| --- | --- |
| `yawStep`, `bucketFor(yaw)` | Quantisation, same as the Picture turntable |
| `frameFor(yaw)` | Baked texture for that bucket, or `null` |
| `isReady` / `bakedFrameCount` | Whether every bucket is baked |
| `warmUp()` | Bakes every bucket; repeated calls share the future |
| `draw(canvas, position, yaw)` | Texture, or a live render until that bucket exists |
| `dispose()` | Releases every texture |

## SpriteStackAtlas

Packs every cross-section of every frame of a set of stacks into one `ui.Image`,
for a renderer that batches a whole scene from one texture. Slices are packed
individually (a strip wider than `maxWidth` still fits) with transparent
`padding` between them.

```dart
final atlas = await SpriteStackAtlas.pack(
  [car, tree, house], {
  int maxWidth = 4096, int maxHeight = 4096, int padding = 1,
});

final rect = atlas.sliceRect(car, slice: 7, frame: 0);
```

| Member | Meaning |
| --- | --- |
| `width`, `height` | Atlas size in pixels |
| `image` | The packed `ui.Image` |
| `rgbaPixels` | Same buffer as RGBA bytes, for a GPU upload |
| `sliceRect(stack, {required slice, frame = 0})` | Source rect of one cross-section (frame is clamped, slice out of range throws `RangeError`) |
| `contains(stack)` | Whether the stack is packed |
| `dispose()` | Releases the texture |

`pack` throws `ArgumentError` for an empty list, a non-positive bound, negative
padding or a single slice wider than `maxWidth`, and `StateError` when the set
does not fit `maxWidth`/`maxHeight` or a stack was built with `fromImage` (its
pixels cannot be read synchronously). A stack listed twice is packed once.

## SpriteStackCache

| Member | Meaning |
| --- | --- |
| `SpriteStackCache()` / `.instance` | New cache / process-wide default |
| `load(path, {required sliceCount})` | Decodes once; concurrent calls share one load |
| `contains(path)` / `operator [](path)` | Inspect without loading |
| `evict(path)` | Dispose one entry (do not evict while rendering) |
| `clear()` | Dispose everything |
| `length` | Cached entries |

The default loader ignores `frameCount`; if you cache an atlas, load it
yourself or use a custom `loader`.

## SpriteStackVolume

Built with `stack.toVolume()`, `SpriteStackVolume.fromPixels(...)` or
`SpriteStackVolume.fromVoxels(...)`. Coordinates: `x` slice column, `y` slice
row (depth), `z` slice index (height).

| Member | Meaning |
| --- | --- |
| `width`, `depth`, `height` | Grid size, in art pixels / slices |
| `voxelCount` | Total cells (`width * depth * height`) |
| `solidVoxelCount` | Occupied cells |
| `isSolid(x, y, z)` | Occupancy; out-of-range coordinates are `false` |
| `bounds` | Tight `SpriteStackVolumeBounds`, or `null` when empty |
| `voxels` | Raw occupancy bytes, `(z * depth + y) * width + x` |

`SpriteStackVolume.fromPixels(pixels, {required sliceWidth, required
sliceHeight, required sliceCount, frameCount = 1, frame = 0, alphaThreshold =
128})` reads raw RGBA; `frame` is clamped and a pixel is solid when
`alpha >= alphaThreshold`.

`SpriteStackVolumeBounds` exposes inclusive `minX/minY/minZ/maxX/maxY/maxZ`,
`width/depth/height` and `contains(x, y, z)`.

## SpriteStackMesher

| Member | Meaning |
| --- | --- |
| `const SpriteStackMesher()` | Stateless mesher |
| `build(volume)` | Returns a `SpriteStackMesh` |

`SpriteStackMesh` exposes `volume`, `quads`, `quadCount`, `triangleCount`,
`bounds` and `isEmpty`. Each `SpriteStackQuad` has `axis` (0/1/2), `direction`
(+1/-1), `plane`, `u0/v0/u1/v1` (half-open voxel rectangle), `uAxis`, `vAxis`,
`area`, `normal` and `corners` (CCW seen from outside).

The mesh carries **no colour or UV** by design; it is geometry for 3D sizing,
culling, collision and depth sorting. The sprite stack still draws.

## SpriteStackScene

| Member | Meaning |
| --- | --- |
| `SpriteStackScene({camera, zoom = 1, background, sky, ground, objects})` | Projects, depth-sorts and draws the props |
| `paint(Canvas, Size)` | Draws backdrop, ground and every visible prop, far to near |
| `projectObject(object, size)` | `SpriteStackSceneProjection?` — null when behind the camera |
| `projectPoint(point, size)` | Raw world → screen projection; `null` behind the near plane |
| `fitCamera(points, size, {yaw, pitch, margin, distance})` | Frames a whole scene like a diorama: picks a far (near-parallel) distance, pans the target and sets `zoom` so the points fit; returns the zoom |
| `groundPointAt(screen, size)` | Inverse of `projectPoint` on the ground plane (`z = 0`); `null` above the horizon or behind the eye |
| `objectAt(screen, size, {padding, ignore})` | The prop under a canvas position, nearest to the camera; `padding` grows/shrinks the hit rectangle in art pixels |
| `raycastGround(from, direction, {maxDistance, ignore, stepHeight})` | `SpriteStackRayHit?` — first collider a ground ray enters |
| `raycast(from, direction, {maxDistance, ignore, ignoreAll, stepHeight})` | The same in 3D: the ray keeps its height and may point up or down |
| `hasLineOfSight(from, to, {ignore, ignoreAll, stepHeight})` | `bool` — nothing entered between two world points (pass the target in `ignoreAll`) |
| `inFieldOfView(origin, direction, target, {halfAngle, maxDistance})` | `bool` — target inside a cone; pure geometry, compose with `hasLineOfSight` |
| `horizonY(size)` | Screen y of the ground plane's vanishing line; may be off-canvas |
| `particles` | Optional `SpriteStackParticleSystem` painted in depth order with the props; `stats.particles` counts the last frame |
| `SpriteStackParticleSystem({capacity, seed, gravity, drag})` | Pooled particles: `emit(position:, count:, velocity:, scatter:, spread:, radius:, life:, size:, endSize:, color:, endColor:, fadeIn:, fadeOut:, spin:, stack:, frame:)`, `update(dt)`, `paused`, `clear()`, `particleAt(i)` |
| `move(position, {delta, radius, ignore, stepHeight, maxSubsteps, bounds})` | Sweeps a ground circle and returns a `SpriteStackMoveResult`; `bounds` keeps it inside a playable region |
| `SpriteStackWorldBounds.rect(rect, {softMargin})` / `.circle(centre, radius, {softMargin})` | A playable region; a body may travel `softMargin` past the edge before the move is clamped |
| `bounds.constrain(point, {radius})` / `.contains(...)` / `.penetrationOf(...)` | Clamp a ground point, or query it, without a move |
| `blocks(position, {radius, ignore})` | `bool` — the same test `move` uses, for spawn checks |
| `collisionBodies({ignore, ignoreAll, stepHeight, includeTriggers, mask})` | The resolved `SpriteStackCollisionBody` list (triggers only with `includeTriggers`; `mask` keeps bodies whose `layer` shares a bit) |
| `collisionsAt(position, {radius, ignore, stepHeight})` | Bodies overlapping that circle, **triggers included** |
| `update(dt)` / `time` | Scene clock: prop `time` (sway) and each prop's `animation` frame |
| `collisionBodyOf(object)` | `SpriteStackCollisionBody?` for one prop |
| `applyDetail(SpriteStackSceneDetail)` | Applies a quality tier (culling, ink, shadow, slice LOD) |
| `paintCollisionDebug(canvas, size, {...})` | Draws the collision proxies: the oriented box, corner posts, optional circle |
| `sliceLod`, `sliceLodPixels` | Decimate cross-sections when a prop is drawn below 1:1 |
| `cacheStillFrames`, `stillFrameHits`, `clearStillCache()` | Replay the last frame as a `Picture` while nothing changes |
| `stats` | `drawn` / `culled` / `behindCamera` / `tooSmall` / `slicesDrawn` / `slicesTotal` / `sliceLodSaving` |
| `camera`, `zoom`, `background`, `sky`, `ground`, `objects` | Mutable scene state |

`SpriteStackSceneObject.position` is the **centre of the ground footprint**, and
the scene draws the sprite with `SpriteStackAnchor.footprintCentre` so the art
and the collision box share that point. `object.collider` opts a prop into
blocking; without one it is walk-through.

`SpriteStackSceneProjection` exposes `position` (screen ground point), `depth`
(camera-space, smaller is closer), `scale`, `yaw` (prop yaw minus camera yaw),
`bounds` and `isVisibleIn(size)`.

### SpriteStackCamera

| Member | Meaning |
| --- | --- |
| `SpriteStackCamera.orbit({yaw, pitch, distance, target, near})` | Camera on a sphere around `target` |
| `yaw`, `pitch`, `distance`, `target` | Mutable orbit state; `pitch` clamps to `0..maxPitch` |
| `eye` | World position |
| `basis` | `SpriteStackCameraBasis`: `eye`, `forward`, `right`, `up`, `depthOf`, `horizontalOf`, `verticalOf` |

`maxPitch = pi / 2 - 0.001`; at exactly `pi / 2` the basis would degenerate.

### SpriteStackFollowCamera

`SpriteStackFollowCamera({positionRate = 6, yawRate = 3, lookAhead = 60,
height = 25, deadZone = 0})` — third-person follow for a `SpriteStackCamera`.

| Member | Meaning |
| --- | --- |
| `update(camera, {subject, yaw, dt, velocity})` | Move `camera.target` towards `subject + forward*lookAhead + (0,0,height)` and swing `camera.yaw` towards `yaw`; both exponential with `1 - exp(-rate*dt)` |
| `positionRate` / `yawRate` | Per-second rates; `0` freezes that channel |
| `lookAhead`, `height`, `deadZone` | Aim point offset, aim height and the radius where the target stops moving |
| `SpriteStackFollowCamera.smoothing(rate, dt)` | The smoothing factor |
| `SpriteStackFollowCamera.approachAngle(from, to, factor)` | Shortest-arc interpolation |
| `SpriteStackFollowCamera.forwardOf(yaw)` | `(-sin yaw, cos yaw, 0)` — the asset's `+Y` front |

The camera yaw lag is what makes a turn readable: the scene draws each prop at
`object.yaw - camera.yaw`, which stays `0` if the camera copies the yaw.

### SpriteStackSceneObject

`SpriteStackSceneObject({required stack, group, position = zero, yaw = 0, scale = 1,
spacing = 1, frame = 0, time = 0, motion, cut, outline = true, shadow = true,
pixelSnap = true, outlineColor, shadowColor})`. `position` is the ground point
in world space; `yaw` is the world facing (the camera yaw is subtracted when
drawing). The scene does not own the stack. Pass a `SpriteStackGroup` in
`group` (with its parent in `stack`) to draw the parent and its children as one
prop: `projectObject`, picking, culling and the cutout window use the group's
bounds, and `paint` merges the group into one strip, one outline and one
shadow.

### SpriteStackSky

`SpriteStackSky({top, horizon, bottom, horizonFraction})` — vertical gradient
painted before the ground and the props. Takes precedence over `background`.

- The horizon is the ground plane's vanishing line, derived from the camera
  (same value as `scene.horizonY(size)`); it follows `pitch`, not `yaw`.
- Above the line the gradient runs `top` → `horizon`; below it `bottom` fills,
  defaulting to `horizon`.
- Set `bottom` to the ground's `fadeColor` so the floor edge is invisible.
- `horizonFraction` (`0..1`) pins the line to the canvas instead of using the
  camera, for stylised backdrops.
- The horizon only enters the frame at a shallow pitch; a top-down-ish orbit
  sees ground only. `horizonFraction` is the escape hatch for that case.

### SpriteStackGround

`SpriteStackGround({extent = 800, step = 100, color, axisColor, strokeWidth = 1,
cellSize = 100, fill, checker = const [], colorAt, fadeColor, fadeDistance = 0,
followCamera = false, texture})`
— plane on `z = 0` plus grid lines, both clipped against the camera near plane.

- `followCamera`: recentres the painted window on the camera's eye, in whole
  cells, so the plane never shows an edge once a follow camera travels past
  `extent`. Keep `fadeDistance <= extent`. Pattern stays locked to world
  coordinates.

- `fill`: base colour of every cell; `null` keeps the floor transparent.
- `checker`: colours alternated by `(ix + iy) % checker.length` (overrides `fill`).
- `colorAt(x, y)`: colour from the cell centre in world units (overrides both);
  called once per painted cell.
- `texture`: a `SpriteStackGroundTexture` sampled once per cell centre — a
  mosaic floor. `SpriteStackGroundTexture.decode(ui.Image, {tileSize, offset,
  repeat})` copies the pixels once at load; the raw constructor takes straight
  RGBA bytes so it is testable without an image. `tileSize` is how many world
  units one tile covers, and a transparent texel returns `null`, so the base
  colour shows through.
- `textureMode: SpriteStackGroundTextureMode.perspective` turns the same texture
  into **one textured mesh** built from the plane's projection: detail
  independent of `cellSize`, one draw call. Needs `texture.image` (from
  `.image(...)` or `decode(...)`), ignores `colorAt` and the fade. The mesh keeps
  it portable — no projective `ImageShader` matrix, which Impeller has sampled
  from the wrong place. Use one texel per world unit to match the sprite pixel
  grid.
- `scene.groundHomography(size)` exposes that mapping as a
  `SpriteStackHomography` for decals and overlays.
- `fadeColor` + `fadeDistance`: mix distant cells towards `fadeColor`; `0`
  disables the fade.
- `step: 0` hides the grid lines; `cellSize: 0` disables cell painting.
- Cells are flat colours projected as quads: the texture is sampled per cell,
  not stretched, which is what keeps it perspective-correct. Detail is capped by
  `cellSize`, and `colorAt` still overrides `texture`.

## Collision

### SpriteStackCollider

Opt a prop into blocking by setting `object.collider`. Without one the prop is
walk-through.

`SpriteStackCollider({padding = 0, size, offset = Offset.zero, height,
alphaThreshold = 128, trigger = false, layer = 1})`

| Member | Meaning |
| --- | --- |
| `padding` | Extra margin around the footprint, art pixels (foliage, art gaps) |
| `size` | Explicit `Size(width, depth)` — needed for `SpriteStack.fromImage`, which has no raw pixels |
| `offset` | Shift of the footprint centre in the prop's local frame; rotates with `yaw`. `zero` centres it on `object.position` |
| `height` | Proxy height in art pixels; only used by `move(stepHeight:)` |
| `alphaThreshold` | Alpha at or above which a voxel counts as solid when deriving the footprint |
| `layer` | Bitmask of the collision layers the body belongs to (default `1`). Queries take `mask` and see it when `(mask & layer) != 0`; default mask is all bits (`kSpriteStackAllCollisionLayers`); `0` belongs to nothing |

`mask` is accepted by `move`, `blocks`, `collisionsAt`, `raycast`,
`raycastGround`, `hasLineOfSight`, `collisionBodies` and
`SpriteStackCollisionTracker.updateAt`. Without it every body is considered,
as before 0.17.

By default the footprint is the tight bounds of the volume's solid voxels, so
collision follows the geometry rather than the sprite pixels, is independent of
the camera and rotates with `object.yaw`.

### SpriteStackCollisionBody

`SpriteStackCollisionBody({required center, required halfWidth, required
halfDepth, yaw = 0, height = double.infinity, object})` — an oriented box on the
ground plane. Exposes `overlaps`, `resolve`, `rayDistance(origin, direction,
{maxDistance})`, `rayDistance3D(point, direction, {maxDistance})` (the height
becomes a third slab, so a ray can pass over a short body), `toLocal`,
`toLocalDirection`, `toWorldDirection` and a world-space `bounds` AABB. `object`
is the `SpriteStackSceneObject` it came from, so a hit tells you which prop it
was.

### SpriteStackMoveResult

```dart
final result = scene.move(
  player.position,
  delta: Offset(dx, dy),
  radius: 12,          // character radius, world units
  ignore: player,      // don't collide with yourself
  stepHeight: 6,       // walk over curbs this tall
);
player.position = result.position;
// result.applied, result.hits, result.collided
// result.hitObjects (distinct props), result.firstHit
```

`move` sweeps the circle in substeps no longer than `radius`, pushes out along
the contact normal and slides along the wall. A broad-phase AABB reject skips
the whole loop in open space.

For standing overlap use `collisionsAt(position, radius: 12)`: same test as
`blocks`, returning the bodies. Enter/stay/exit events:

```dart
final contacts = SpriteStackCollisionTracker();
final report = contacts.updateMove(result); // or updateAt(scene, position)
// report.entered / report.stayed / report.exited
```

### Collision debug overlay

```dart
scene.paint(canvas, size);
scene.paintCollisionDebug(
  canvas, size,
  ignore: player,
  circle: player.position,
  circleRadius: 12,
  stepHeight: 6,
);
```

Draws the **same oriented box `move` resolves** (not the axis-aligned `bounds`),
a post at each corner up to the proxy height, and the character circle as 24
projected segments. `stepHeight` recolours bodies you can walk over. Parameters:
`color`, `fillColor`, `steppedOverColor`, `steppedOverFillColor`, `strokeWidth`,
`ignore`, `stepHeight`, `circle`, `circleRadius`, `heightPosts`. Read-only: it
never changes `move`, sorting or cost when unused.

## Quality tiers

### SpriteStackSceneDetail

`SpriteStackSceneDetail({minimumProjectedPixels = 0.5, outlineMinimumPixels = 0,
shadowMinimumPixels = 0, outlines = true, shadows = true, sliceLodPixels = 1})`

Presets, sharpest first, in `SpriteStackSceneDetail.levels`:

| Preset | Cull below | Ink below | Shadow below | `sliceLodPixels` |
| --- | ---: | ---: | ---: | ---: |
| `sharp` | 0.5 px | — | — | 1 |
| `balanced` | 1 px | 10 px | 14 px | 1.5 |
| `fast` | 2 px | 16 px | off | 2 |
| `minimal` | 4 px | off | off | 3 |

`scene.applyDetail(detail)` forwards all of it, including the slice LOD budget.
It never changes `scene.sliceLod`, so a manual `sliceLod = false` survives.

### SpriteStackQualityGovernor

```dart
final governor = SpriteStackQualityGovernor();
// per frame
final detail = governor.frame(gapMs, moving: cameraIsMoving);
if (detail != null) scene.applyDetail(detail);
```

Pure Dart (no clock, no bindings, no per-frame allocation). It judges **windows**
(default 2 s) by median frame time plus the share of long frames, steps down
after two slow windows, waits for the picture to move before changing level,
drops two levels at once when frames crawl, and backs off exponentially from a
level that proved slow. Constructor knobs: `levels`, `startLevel`, `windowMs`,
`settleMs`, `waitForMotionMs`, `backoffMs`, `fewestFrames`, `slowMedianMs`,
`slowWindows`, `verySlowMedianMs`, `crawlMedianMs`, `longFrameMs`, `longShare`,
`fastMedianMs`, `fastP90Ms`, `fastWindows`, `trialMs`.

## SpriteStackPoint

`SpriteStackPoint(x, y, z)` with `zero`, `+`, `-`, unary `-`, `*`, `dot`,
`cross`, `length` and `normalized`. One unit = one art pixel horizontally and
one slice vertically; volume, mesh and scene share these units.

## Draw counts

| Path | Per frame |
| --- | --- |
| software rasterizer (default for `load`/`decode`) | composes an RGBA buffer in Dart, then **one `drawPoints` per distinct color** |
| slice path (`paint != null`, or stacks built with `fromImage`) | 1 outline + 1 shadow + `sliceCount` `drawImageRect` |
| `BakedSpriteStack.draw` | 1 `drawPicture` |
| `SpriteStackTurntable.draw` | 1 `drawPicture` |
| `BakedSpriteStackImage.draw` | **1 `drawImageRect`**, whatever the slice count or palette |
| `SpriteStackImageTurntable.draw` | **1 `drawImageRect`** (live render until that bucket is baked) |

The software path is what keeps rotation crisp, but its cost tracks the palette,
not the slice count. See `performance.md` before putting hundreds of stacks on
screen.
