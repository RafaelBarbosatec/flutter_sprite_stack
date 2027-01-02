# Roadmap

Direction for the 3D scene layer of `flutter_sprite_stack`, in build order.
Version numbers are cut when a milestone lands; until then everything lives under
`Unreleased` in the [changelog](CHANGELOG.md).

Guiding constraint: **the sprite stack stays the renderer.** The scene projects,
sorts and positions props; the volume/mesh is geometry for later collision, not a
second renderer.

**Direction (dec/2026):** this package keeps the simple CPU renderer (software
raster, groups, turntables — what the race game uses); the 3D scene and the
mass-props path move to a separate `flutter_gpu` package. See
[docs/strategy/core-and-gpu.md](docs/strategy/core-and-gpu.md).

The GPU package has its own queue (batch/render-target reuse, static geometry,
instancing, animation state machine, entities in the core, 1.0 closeout) in
[packages/flutter_sprite_stack_gpu/ROADMAP.md](packages/flutter_sprite_stack_gpu/ROADMAP.md).

## Ordem de trabalho (dez/2026)

Prioridade acordada, do que mais destrava jogo para o que é polimento caro. Os
itens continuam detalhados nas seções abaixo; esta é a fila.

- [x] **`trigger` no collider** — volume que `collisionsAt`/tracker reportam sem
      bloquear `move`, `blocks`, rays ou linha de visão. Checkpoint, boost pad e
      zona de dano deixam de depender de gambiarra com `stepHeight`.
- [x] **`scene.update(dt)`** — clock da cena: avança `scene.time`, o `time` de
      cada prop (sway do `StackMotion`) e a `SpriteStackAnimation` do prop,
      copiando o frame.
- [ ] **Oclusão de câmera** — encurtar o `distance` quando um prop fica entre a
      câmera e o avatar; o `raycast` já faz o teste. Props de cenário precisam
      de `height` no collider (sem isso a caixa é infinita e bloqueia sempre).
- [x] **Limites suaves de mundo** — `SpriteStackWorldBounds` (retângulo ou
      círculo) com `softMargin`, aplicado pelo `move(bounds:)`; a penetração
      volta no resultado para virar atrito, dano ou contagem.
- [x] **Chão texturizado (mosaico)** — `SpriteStackGround.texture` amostra a
      imagem uma vez por célula: perspectiva exata sem subdividir nem usar
      shader. Textura suave de verdade (quad único + homografia no
      `ImageShader`) fica como item separado, por causa do risco no Impeller.

## Now — a 3D environment worth looking at

Shipped:

- [x] `SpriteStack.toVolume()` + `SpriteStackVolume`: occupancy, tight bounds and
      pixel/slice/index access (`x` column, `y` depth, `z` height).
- [x] `SpriteStackMesher`: greedy-meshed exposed faces, geometry only (no colour,
      no UV).
- [x] `SpriteStackScene` + `SpriteStackCamera`: orbit camera (yaw/pitch/distance),
      perspective projection, per-object depth sorting, projected yaw and pitch
      from the camera-to-prop vector (world-aligned by default, `billboard`
      opt-in for a fixed screen facing) and culling bounds.
- [x] `SpriteStackGround`: near-clipped grid on `z = 0`.
- [x] `OrbitSceneScreen` example: drag to orbit, auto-rotate, props follow the
      projected ground grid.

Polish that makes the environment read as a place (still no gameplay):

- [x] sky/backdrop beyond a flat `background` colour: `SpriteStackSky` gradient
      anchored to the camera's horizon, with a `horizonFraction` override, plus
      `scene.horizonY(size)` for anything else that needs the line.
- [x] ground surface options: solid `fill`, alternating `checker` cells,
      procedural `colorAt(x, y)` and `fadeColor`/`fadeDistance` for distance
      fade (`step: 0` hides the lines).
- [x] textured ground, mosaic: `SpriteStackGround.texture` samples a tiled image
      once per cell, so the mapping is exact without subdivision or a shader.
- [x] smooth textured ground: `SpriteStackGround.textureMode:
      SpriteStackGroundTextureMode.perspective` draws the floor as one quad with
      the plane's homography in the `ImageShader` — texel density independent of
      `cellSize`, one draw. Still to prove on Impeller.
- [x] screen-space `roll` in the renderer (`render(roll:, rollPivot:)`,
      `boundsFor`, `bake`, painter, turntable) for banking and leaning props.
      A true 3D roll needs the volume re-sliced along tilted planes — out of
      scope; `yaw` is what reveals another side.
- [x] visibility counters (`scene.stats`) and sub-pixel culling
      (`minimumProjectedPixels`); occlusion culling still needs a depth buffer.
- [x] groups and sockets: `SpriteStackGroup` attaches named child stacks
      (steering wheels, turrets, rotors) merged slice by slice into the parent's
      z order, placed by `offset`/`elevation` or by a named
      `SpriteStackSocket` the parent projects on screen. Since 0.12.0 a group
      also draws as a scene prop: `SpriteStackSceneObject(stack: parent,
      group: group)` projects, culls, picks and paints it as one object (the GPU
      `renderScene` does the same in 0.10.0).
- [ ] scene composition: an easy way to place a "room", "island" or "street" as
      a reusable block.
- [x] `screenToGround`-style helper: `scene.groundPointAt(screen, size)`, the
      inverse of `projectPoint` on `z = 0`, plus `scene.objectAt` for picking.
- [ ] camera helpers: pan the `target` and clamp zoom/distance.
- [x] a scene-level clock (`update(dt)`) so `StackMotion` and animated frames
      advance without every caller wiring its own ticker.

## Next (tentative) — walk around the environment

Goal: a controllable character moving on the ground plane with a camera that
follows it. Collision landed ahead of schedule (see below), so the walk demo
ships with it and a switch to turn it off.

- [x] a controller that moves a `SpriteStackSceneObject` on `z = 0` and derives
      `object.yaw` from velocity (`atan2(vy, vx) - pi / 2`, the convention from
      the asset format) — see the chase and flight demos.
- [x] third-person follow camera: `SpriteStackFollowCamera` tracks the subject
      with exponential smoothing (position + shortest-arc yaw + look-ahead);
      distance/pitch remain user-controlled.
- [ ] optional first-person toggle and an orbit-while-standing mode.
- [x] soft world bounds so the character cannot walk off the ground:
      `SpriteStackWorldBounds` + `move(bounds:)`, with the penetration reported
      for friction, damage or warnings.
- [x] walk demo in `example/`: `CollisionScreen` drags a robot between the
      props, with a collision on/off switch.
- [ ] frame/animation hooks for a walk cycle (`SpriteStackAnimation` +
      `object.frame`).

Acceptance: you can cross the diorama, walk around the house and between the
trees, and the camera keeps the character readable from any orbit angle.

## Shipped — collision and world interaction

- [x] per-prop collision proxy from `SpriteStackVolume.bounds`: a yaw-rotated
      box on the ground plane (`SpriteStackCollider`), with an explicit
      `size`/`offset`/`height` for stacks without raw pixels.
- [x] swept movement with sliding: `SpriteStackScene.move` substeps the move
      and pushes the character out along the contact normal, so a diagonal move
      into a wall slides instead of stopping.
- [x] `stepHeight` to walk over short props, `blocks()` for overlap queries and
      `scene.stats`-style coverage through `SpriteStackMoveResult.hits`.
- [x] blocking vs walk-through authoring: a prop blocks iff it has a
      `collider`.
- [x] trigger volumes: `SpriteStackCollider(trigger: true)` is reported by
      `collisionsAt` and the tracker but never blocks movement, rays or line of
      sight — checkpoints, boost pads and damage zones.
- [ ] true step-up onto props (the character rises to the prop surface) rather
      than only ignoring short bodies.
- [x] ground-anchored shadows: `shadowAnchor: SpriteStackShadowAnchor.ground`
      keeps a lifted prop's shadow on the plane while the body rises, with
      `shadowHeightSpread` widening and fading it with height; the shadow
      sorts at its ground point. `render(shadow: SpriteStackShadowMode.only)` draws just the
      shadow for games that place it themselves.
- [x] scene cutout: keep the camera and clear the prop that covers the avatar
      (`SpriteStackSceneCutout`, with a soft `hole` or a whole-prop `fade`,
      tracking a subject or a fixed world point; the `hole` can also be a pixel
      Bayer dither via `style: SpriteStackCutoutStyle.pixel`).
- [ ] camera occlusion: pull the camera in when a prop sits between it and the
      avatar.
- [x] picking/placement: ray vs volume bounds (`objectAt`, `raycastGround`,
      `raycast`).
- [x] vision from the same boxes: `raycast` in 3D, `hasLineOfSight` and
      `inFieldOfView` with a range cap, so aggro is a cone plus a clear line.
- [ ] optional character/ground height sampling if the environment gets ramps.

## Later — beyond the ground plane

- [ ] ramps and height sampling; the mosaic ground landed early (see *Now*).
- [ ] camera collision and first-person mode.
- [ ] scene composition blocks ("room", "island", "street") with baked colliders.

## Explicit non-goals for now

- A GPU renderer in this package. The scene calls `SpriteStack.render` per
  prop and stays CPU/Canvas so it runs everywhere (web included). The
  `flutter_gpu` path lives in `packages/flutter_sprite_stack_gpu` (0.x,
  native and WebGL2) and reads its geometry from the core —
  see [docs/strategy/core-and-gpu.md](docs/strategy/core-and-gpu.md).
- Dynamic lighting and real-time shadows beyond the baked slice shading and the
  flat ground shadow in the CPU renderer. See the separate
  [GPU lighting proposal](docs/strategy/gpu-lighting.md).
- Physics beyond walking on the ground plane.
- Multiplayer/networking.
