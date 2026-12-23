#!/usr/bin/env python3
"""Build the 3-slice leaf stack the Village uses as a stack particle.

The leaf is a 7x5 pixel diamond in three cross-sections: a darker core, the
full blade and a light top. It is small on purpose — a particle is drawn at
scale 1..2, so what reads at that size is the silhouette and the light-to-dark
ramp, not detail.

Output: `example/assets/leaf_stack.png` (cells side by side: three 7x5 slices,
RGBA). Pure stdlib: no Pillow needed, the PNG is written by hand.

    python3 example/sprites/leaf/make_leaf.py
"""
from __future__ import annotations

import struct
import zlib
from pathlib import Path

SLICE_WIDTH = 7
SLICE_HEIGHT = 5

# (character, rgba) of the three cross-sections, bottom to top. '.' is clear.
SLICES = [
    # 0 — the shadowed core, one ring in from the blade.
    (
        (58, 110, 52, 255),
        [
            ".......",
            "..###..",
            ".#####.",
            "..###..",
            ".......",
        ],
    ),
    # 1 — the blade itself.
    (
        (86, 150, 62, 255),
        [
            "..###..",
            ".#####.",
            "#######",
            ".#####.",
            "..###..",
        ],
    ),
    # 2 — the lit top, where the sun hits.
    (
        (150, 202, 96, 255),
        [
            ".......",
            "..##...",
            "..###..",
            "..##...",
            ".......",
        ],
    ),
]


def write_png(path: Path, width: int, height: int, rgba: bytearray) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        body = tag + data
        return struct.pack(">I", len(data)) + body + struct.pack(
            ">I", zlib.crc32(body) & 0xFFFFFFFF
        )

    rows = b"".join(
        b"\x00" + bytes(rgba[y * width * 4 : (y + 1) * width * 4])
        for y in range(height)
    )
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(rows, 9))
    png += chunk(b"IEND", b"")
    path.write_bytes(png)


def main() -> None:
    width = SLICE_WIDTH * len(SLICES)
    height = SLICE_HEIGHT
    rgba = bytearray(width * height * 4)
    for s, (color, rows) in enumerate(SLICES):
        assert len(rows) == SLICE_HEIGHT, rows
        for y, row in enumerate(rows):
            assert len(row) == SLICE_WIDTH, row
            for x, cell in enumerate(row):
                if cell == ".":
                    continue
                at = (y * width + s * SLICE_WIDTH + x) * 4
                rgba[at : at + 4] = bytes(color)
    out = Path(__file__).resolve().parents[2] / "assets" / "leaf_stack.png"
    write_png(out, width, height, rgba)
    print(f"wrote {out} ({width}x{height}, {len(SLICES)} slices)")


if __name__ == "__main__":
    main()
