#!/usr/bin/env python3
"""Model a grandstand bay as a voxel volume.

1 voxel = 0.20 m, so the bay is 24 m long, 20 m deep and 14 m tall — the same
density as the car sprite, which keeps it crisp at the example's zoom.

Axes: vol[z, y, x]. x runs along the stand, y runs back->front (the front, i.e.
the track side, faces +y), z is up.

The stand is a raked slab of ten tiers who climb away from the track, a seated
crowd, a cantilevered roof on columns, and closed back and side walls.

Outputs (via _stack_export.save_all): slices.png, views.png, check.png,
turntable.gif.
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from _stack_export import save_all  # noqa: E402

PAL = {
    "conc": (178, 174, 164),
    "conc_hi": (202, 198, 188),
    "conc_d": (142, 138, 130),
    "seat": (56, 74, 112),
    "seat_hi": (80, 102, 148),
    "roof": (198, 200, 204),
    "roof_d": (152, 156, 162),
    "roof_edge": (190, 66, 58),
    "steel": (122, 130, 140),
    "steel_d": (86, 94, 104),
    "wall_d": (112, 110, 106),
    "white": (240, 240, 236),
    "red": (198, 68, 62),
    "yellow": (232, 192, 72),
    "blue": (62, 94, 152),
    "green": (72, 134, 92),
    "dark": (46, 50, 58),
    "skin": (222, 176, 140),
}

X, Y, H = 120, 100, 70          # 24 m x 20 m x 14 m
FRONT = Y - 1                    # y = 99 is the track side

vol = np.zeros((H, Y, X, 4), dtype=np.uint8)


def c(name: str):
    r, g, b = PAL[name]
    return (r, g, b, 255)


def box(x0, x1, y0, y1, z0, z1, color):
    vol[z0: z1 + 1, y0: y1 + 1, x0: x1 + 1] = c(color)


def put(x, y, z, color):
    if 0 <= x < X and 0 <= y < Y and 0 <= z < H:
        vol[z, y, x] = c(color)


def hash2(x, y, s=0):
    return ((x * 73856093) ^ (y * 19349663) ^ (s * 83492791)) & 0xFFFF


TIERS = 10
TIER_DEPTH = 9                   # 1.8 m
TIER_RISE = 5                    # 1.0 m
BASE = 8                         # 1.6 m plinth at the front
AISLES = (30, 60, 90)            # 2 px stairs, no seats
CROWD = ("white", "red", "yellow", "blue", "green", "dark")

# ---------------------------------------------------------------- the slab
for k in range(TIERS):
    y1 = FRONT - k * TIER_DEPTH  # front edge of this tier
    y0 = y1 - TIER_DEPTH + 1
    top = BASE + k * TIER_RISE
    box(0, X - 1, y0, y1, 0, top, "conc")
    # Walking surface, a touch lighter than the riser.
    box(0, X - 1, y0, y1, top, top, "conc_hi")
    # Aisle stairs cut through the seating.
    for ax in AISLES:
        box(ax, ax + 2, y0, y1, top, top, "conc_d")
    # Riser shading: the step face catches less light.
    box(0, X - 1, y0, y0, 0, top, "conc_d")

    # ------------------------------------------------------------ the crowd
    for x in range(1, X - 1, 3):
        if any(ax - 1 <= x <= ax + 3 for ax in AISLES):
            continue
        if hash2(x, y1, k) % 7 == 0:      # a few empty seats
            continue
        shirt = CROWD[hash2(x, y1, k + 11) % len(CROWD)]
        head = "skin" if hash2(x, y1, k + 23) % 5 else "dark"
        box(x, x + 1, y1 - 1, y1, top + 1, top + 3, shirt)
        box(x, x + 1, y1 - 1, y1, top + 4, top + 4, head)

# Seat backs on the front edge of every tier, where nobody is sitting.
for k in range(TIERS):
    y1 = FRONT - k * TIER_DEPTH
    top = BASE + k * TIER_RISE
    for x in range(0, X, 3):
        if any(ax - 1 <= x <= ax + 3 for ax in AISLES):
            continue
        if hash2(x, y1, k) % 7 == 0:
            put(x, y1, top + 1, "seat")

# ---------------------------------------------------------------- back wall
box(0, X - 1, 0, 4, 0, 64, "wall_d")
box(0, X - 1, 4, 4, 60, 64, "conc_d")

# ---------------------------------------------------------------- roof
box(0, X - 1, 0, 68, 62, 64, "roof")
box(0, X - 1, 68, 69, 60, 61, "roof_edge")   # front fascia
box(0, X - 1, 0, 68, 61, 61, "roof_d")       # underside shadow line
# Columns, every 3.2 m, standing on the top tier.
for x in range(6, X - 2, 16):
    box(x, x + 1, 52, 53, 53, 61, "steel")
    box(x, x + 1, 54, 54, 53, 61, "steel_d")

# ---------------------------------------------------------------- sides
for x0 in (0, X - 2):
    for k in range(TIERS):
        y1 = FRONT - k * TIER_DEPTH
        y0 = y1 - TIER_DEPTH + 1
        box(x0, x0 + 1, y0, y1, 0, BASE + k * TIER_RISE, "conc_d")


def main() -> None:
    out = Path(__file__).resolve().parent
    save_all(vol, out, turntable_scale=3, bg=(24, 46, 78))


if __name__ == "__main__":
    main()
