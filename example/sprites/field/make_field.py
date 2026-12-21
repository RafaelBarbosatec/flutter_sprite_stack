#!/usr/bin/env python3
"""Generate the grass field assets used by the GPU example's Field mode.

Two images come out of this script, in this folder:

* ``grass_tile.png`` — a 64 x 64 px tileable grass floor. It is sampled by the
  perspective ground texture (`SpriteStackGroundTextureMode.perspective`), one
  texel per world unit, so a tile covers 64 x 64 world units and repeats.
* ``tuft_stack.png`` — a 16 x 16 px, 8-slice grass tuft sprite stack (one strip,
  slices side by side). Slice 0 is the clump at ground level; the slices above
  are the blades, thinning to a couple of pixels at the top. The GPU example
  scatters dozens of them and sways each with `StackMotion`.

The tile is tileable by construction: the value noise is a sum of sinusoids
with whole-number frequencies in both axes, and the blade strokes wrap around
the edges with modulo.

Run with the repo's sprite venv (Pillow + NumPy):

    ~/venvs/sprite-stacking/bin/python make_field.py

Then copy ``grass_tile.png`` and ``tuft_stack.png`` into the example's
``assets/`` folder.
"""

from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image

TILE = 64
SLICE = 16
SLICES = 8

# Daylight grass palette, dark to light.
PALETTE = np.array(
    [
        (0x2F, 0x55, 0x27),
        (0x3B, 0x6A, 0x30),
        (0x4A, 0x83, 0x38),
        (0x5B, 0x9A, 0x45),
    ],
    dtype=np.uint8,
)


def value_noise(size: int, seed: int) -> np.ndarray:
    """Tileable value noise in 0..1 from a few whole-frequency sinusoids."""
    rng = np.random.default_rng(seed)
    xs = np.arange(size)[None, :] / size
    ys = np.arange(size)[:, None] / size
    total = np.zeros((size, size))
    weight_sum = 0.0
    for fx, fy, weight in ((1, 2, 0.5), (2, 1, 0.4), (3, 3, 0.3), (5, 2, 0.2)):
        phase = rng.uniform(0, 2 * np.pi)
        total += weight * np.sin(2 * np.pi * (fx * xs + fy * ys) + phase)
        weight_sum += weight
    total /= weight_sum
    return (total + 1.0) * 0.5


def grass_tile() -> Image.Image:
    noise = value_noise(TILE, seed=11)
    # Quantise the noise into the three base greens; the lightest green is
    # reserved for the blade strokes below.
    index = np.zeros((TILE, TILE), dtype=np.int32)
    index[noise > 0.45] = 1
    index[noise > 0.62] = 2

    rng = np.random.default_rng(5)
    # Short blades: 1 px wide, 2-3 px tall, wrapping with modulo so the tile
    # stays seamless.
    for _ in range(260):
        x = int(rng.integers(0, TILE))
        y = int(rng.integers(0, TILE))
        length = int(rng.integers(2, 4))
        tone = 2 if rng.random() < 0.75 else 3
        for step in range(length):
            index[(y + step) % TILE, x % TILE] = tone
    # Darker patches between the blades for depth.
    for _ in range(120):
        x = int(rng.integers(0, TILE))
        y = int(rng.integers(0, TILE))
        if index[y, x] == 2:
            index[y, x] = 0

    rgb = PALETTE[index]
    rgba = np.empty((TILE, TILE, 4), dtype=np.uint8)
    rgba[..., :3] = rgb
    rgba[..., 3] = 255
    return Image.fromarray(rgba, 'RGBA')


def tuft_stack() -> Image.Image:
    arr = np.zeros((SLICE, SLICE * SLICES, 4), dtype=np.uint8)

    def px(slice_index: int, x: int, y: int, tone: int) -> None:
        if not (0 <= slice_index < SLICES and 0 <= x < SLICE and 0 <= y < SLICE):
            return
        offset = slice_index * SLICE + x
        arr[y, offset, :3] = PALETTE[tone]
        arr[y, offset, 3] = 255

    # Blades: (ground x, ground y depth row, slices tall, lean in x per slice).
    blades = [
        (4, 6, 5, 0.5),
        (6, 8, 8, 0.35),
        (8, 7, 7, 0.6),
        (10, 9, 6, 0.4),
        (12, 5, 7, 0.55),
        (5, 10, 4, 0.3),
        (11, 11, 5, 0.45),
    ]
    for x0, row, height, lean in blades:
        for k in range(height):
            x = int(round(x0 + lean * k))
            # Bottom of the blade is dark, the top catches the light.
            tone = 0 if k < 2 else (2 if k < height - 1 else 3)
            px(k, x, row, tone)
            # A second pixel on the wider slices keeps the blade readable.
            if k < max(1, height - 2):
                px(k, x + 1, row, tone)

    # Slice 0 is the clump at ground level: a small dark patch under each
    # blade base (not a solid block, which would read as a dark tile).
    for x0, row, _height, _lean in blades:
        for dx in range(0, 2):
            for dy in range(0, 2):
                if 0 <= row + dy < SLICE and 0 <= x0 + dx < SLICE:
                    px(0, x0 + dx, row + dy, 0)

    return Image.fromarray(arr, 'RGBA')


def main() -> None:
    here = Path(__file__).resolve().parent
    tile = grass_tile()
    tile.save(here / 'grass_tile.png')
    print(f'wrote grass_tile.png ({tile.width}x{tile.height})')
    tuft = tuft_stack()
    tuft.save(here / 'tuft_stack.png')
    print(
        f'wrote tuft_stack.png ({tuft.width}x{tuft.height}, '
        f'{SLICES} slices of {SLICE}x{SLICE})'
    )


if __name__ == '__main__':
    main()
