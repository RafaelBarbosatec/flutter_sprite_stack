## 0.11.1 — 2026-12-20

Example and docs release; no library code changed.

- `example/`: new **Hero** screen — an animated character on one 12-frame atlas
  (`sprites/hero/frames.png`, 30 slices of 24×24) played by a
  `SpriteStackAnimator` whose two `SpriteStackClip`s take frame ranges of the
  same stack: `idle` on frames 0–3 (0.16 s per frame) and `run` on frames 4–11
  (0.07 s). The hero runs back and forth across the plate and faces the camera
  when stopped. `sprites/hero/make_frames.py` builds the asset from a small
  voxel rig (breathing idle, eight-frame run cycle with knees and arm swing);
  the screen has a widget test at four phone/tablet sizes.
- Docs: the animation guide points at the hero demo for the multi-clip setup.

