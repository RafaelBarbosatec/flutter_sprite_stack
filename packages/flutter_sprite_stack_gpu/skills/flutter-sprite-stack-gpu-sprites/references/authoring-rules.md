# Authoring rules (distilled from danielwh2/sprite-stacking)

The upstream skill (`skills/sprite-stacking`, MIT, by Daniel) teaches the
full 4-view → visual-hull workflow and ships the carver (`views_to_slices.py`),
`articulate.py` (rigs, wheels, doors) and HTML viewers. This file keeps the
rules that decide whether a stack reads well in our renderer — read it before
carving and again when something looks wrong.

## Numbers the renderer uses

- `pitch = SpriteStack.defaultPitch` (≈ 0.848 rad) → vertical **squash ≈ 0.75**
  for the angled top-down camera. `pitch = π/2` is straight down (squash 1.0);
  below ~0.6 roofs flatten into slivers.
- `spacing = 1` art pixel per slice by default (the GPU example uses 1; 2.5
  separates layers cleanly, 0 draws flat).
- Rotation is around the middle of the cell. `yaw` shears the slice; it never
  reveals a face the strip does not have.

## The 4-view gate

Check the sheet before you carve; a bad sheet cannot be saved by the carver.

1. **Orientation** — TOP: looking straight down, front pointing **down**. SIDE:
   front pointing **left** (else `--side-nose right`). FRONT and BACK are the
   two ends.
2. **Proportions** — TOP length == SIDE length; TOP width == FRONT/BACK width;
   SIDE height == FRONT/BACK height. Same scale in all four.
3. **Hard edges** — flat fills, crisp 1 px outlines, no gradients, no
   anti-aliasing. Soft edges and 1 px internal lines smear when slices rotate.
4. **Holes** — overhangs that show daylight in a side view survive carving;
   cavities hidden from all four silhouettes fill solid. Fix those slices by
   hand after carving (a truck bed, a hollow arch).
5. **Thin parts** — anything 1 px wide (posts, ropes, antennas, legs) blinks
   in and out as the stack turns: draw it ≥ 2 px.
6. **Centred** — the stack spins about the centre of its bounding box; a base
   reaching further on one side orbits off-axis.
7. **Gaps reach the outside** — background enclosed inside a view (between
   ropes, fins, legs) carves solid: every gap must touch the outside of the
   view.

## Carving traps

- Round objects (pots, canopies, domes, wheels from above) need a pixel circle
  in the TOP view; a square TOP carves a box. If a round part is narrower than
  the widest part (tower on a wide base, balloon over its basket) pass
  `--round`, which clips each slice to an ellipse.
- Fins, leaves, wings and irregular plans need their real outline in the TOP
  view, otherwise they carve as blocks.
- The SIDE and FRONT silhouettes set the profile — a rectangle makes a
  cylinder; round them for a ball.
- Wall detail (windows, doors, panels) goes in SIDE / FRONT / BACK; roof detail
  goes in TOP.
- Something sticking out of a wall (flower box, porch, sign) carves a ledge
  along the **whole** wall — paint small protrusions flat, and give a chimney
  a flat strip of ridge to stand on.
- Shade with a 3–4 tone hue-shifted ramp (cool deep shadow, saturated mid,
  warm highlight). No gradients, no anti-aliasing.
- Choose density from the closest shot: 15–20 slices (chunky, 25×48 px cells),
  26–44 (detailed, 36×72–46×107), 36–56 (hero, up to ~148 px). A 50 px hull
  enlarged to 450 px still only has 50 px of design — close the framing rather
  than upscale a thin sheet.
- Draw the part that *acts*: a nozzle needs a lip and an opening, a hinged panel
  needs its hinge, a wheel a contact patch. Mark the pivot when authoring and
  reuse it for the child/effect when the stack turns.

## Animation

- Author frames only when the silhouette changes; sway/lean/bob is
  `StackMotion`, roofs opening is `SliceCut`.
- Every frame on the **same canvas and pivot** (symmetric centre,
  `(w - 1) * 0.5`), otherwise the animation jitters. `make_frame_atlas.py`
  refuses different sizes on purpose.
- Give articulated props extra **Z headroom** (a few empty slices above the
  rest pose) so wings, rotors and flags never clip the top slice.
- 2–8 frames is plenty for a rotor, a walk cycle, a wing beat. Memory is
  `w × h × 4 × frames`, and all frames join the shared atlas.
- Play frames from the physical phase (rotor RPM, gait phase), not from an
  arbitrary timer, when the motion has a speed.

## Moving parts: groups, not baked art

- Never bake wheels, turrets or a rotor into the moving parent: they look rigid
  the moment the parent turns. Carve the parent with **empty wells** where the
  child sits, author the child strip centred on its own hub, and place it with
  `SpriteStackChild(socket: ...)` or `offset:` (art pixels from the centre of
  the parent's ground slice).
- Keep the child smaller than the parent's collar so it does not clip when it
  turns (`SpriteStackGroup` draws the parts into one strip sorted by height).
- One outline ring and one shadow quad cover the whole group.

## Rendering checklist (before calling an asset done)

- [ ] `validate_stack.py --strict` clean (dimensions, gaps, pivot drift,
      alpha). The one exception: a clip that moves the body vertically (bounce,
      jump) legitimately leaves the top slices empty on its low frames — keep
      that headroom, validate without `--strict`, and note it.
- [ ] Seen rendered at the real pitch/spacing — the carver's `--preview` or the
      upstream `viewer.html`, ideally the actual game at device scale.
- [ ] A full turn shows no part appearing/disappearing (thin part, gap, hollow).
- [ ] Heading matches the art: the sheet's front points down, so a driver at
      heading `h` uses `yaw = h - π/2`-style mapping consistent across props;
      tune once and keep one convention.
- [ ] Slice 0 is ground contact; the shadow (footprint) sits under the prop,
      not offset by an empty first slice.
- [ ] Atlas budget: slices × frames of this prop accounted in the scene's
      `SpriteStackAtlas` (see the `flutter-sprite-stack-gpu-world` skill).
