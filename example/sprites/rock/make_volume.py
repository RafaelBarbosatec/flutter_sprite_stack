#!/usr/bin/env python3
"""Model a cluster of rocks directly as a voxel volume.

Four lumps (a main boulder, two side rocks and a pebble) overlap into one
sprite stack: the top surfaces carry a little moss, the body is a five-step
grey ramp lit from the upper-left, and a few darker voxels read as cracks.

Axes: vol[z, y, x]. x runs left->right, y runs back->front, z is up.

Outputs: slices.png, views.png (orthographic projections), check.png,
viewer.html. Run it with:

    python3 example/sprites/rock/make_volume.py

Needs numpy and Pillow, like the other generators in example/sprites/.
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
from PIL import Image

SLICER = Path("/opt/data/skills/creative/sprite-stacking/scripts")
if not SLICER.is_dir():
    SLICER = Path(
        "/home/rafael/.pi/agent/git/github.com/danielwh2/sprite-stacking/"
        "skills/sprite-stacking/scripts"
    )
sys.path.insert(0, str(SLICER))
from views_to_slices import build_html_viewer, build_preview  # noqa: E402

PAL = {
    "rock_dk": (74, 76, 86),
    "rock_sh": (102, 104, 114),
    "rock": (138, 140, 148),
    "rock_hi": (172, 174, 182),
    "rock_hi2": (202, 204, 210),
    "moss": (96, 160, 74),
    "moss_h": (122, 186, 88),
    "moss_d": (74, 132, 62),
    "dirt": (112, 86, 58),
}

# Footprint and height of the strip, in art pixels.
X, Y = 24, 22
H = 15

# Lumps: (cx, cy, cz, rx, ry, rz).
LUMPS = [
    (12.5, 10.8, 4.2, 7.4, 6.8, 6.6),  # main boulder
    (5.4, 8.6, 2.4, 4.2, 3.8, 3.8),    # small rock, left
    (18.6, 13.4, 2.8, 4.4, 4.0, 4.2),  # rock, right
    (12.0, 17.6, 1.4, 2.8, 2.5, 2.2),  # pebble, front
]

vol = np.zeros((H, Y, X, 4), dtype=np.uint8)


def c(name):
    r, g, b = PAL[name]
    return (r, g, b, 255)


def put(x, y, z, color):
    if 0 <= x < X and 0 <= y < Y and 0 <= z < H:
        vol[z, y, x] = c(color)


def hash2(x, y, s=0):
    return ((x * 73856093) ^ (y * 19349663) ^ (s * 83492791)) & 0xFFFF


def ramp(t):
    if t < 0.24:
        return "rock_dk"
    if t < 0.43:
        return "rock_sh"
    if t < 0.62:
        return "rock"
    if t < 0.82:
        return "rock_hi"
    return "rock_hi2"


# ---------------------------------------------------------------- rocks
for (cx, cy, cz, rx, ry, rz) in LUMPS:
    for z in range(max(0, int(cz - rz)), min(H, int(cz + rz) + 1)):
        for y in range(max(0, int(cy - ry)), min(Y, int(cy + ry) + 1)):
            for x in range(max(0, int(cx - rx)), min(X, int(cx + rx) + 1)):
                dx = (x - cx) / rx
                dy = (y - cy) / ry
                dz = (z - cz) / rz
                if dx * dx + dy * dy + dz * dz > 1.0:
                    continue
                # A little roughness so the surface is not a clean ellipsoid.
                if hash2(x, y, z) % 11 == 0 and dx * dx + dy * dy + dz * dz > 0.8:
                    continue
                # Lit from the upper-left-front: brighter up and towards -x/-y.
                t = 0.5 - 0.30 * dx - 0.16 * dy + 0.34 * dz
                # Cracks: a few darker voxels on the front faces.
                if hash2(x, y, 3) % 29 == 0 and dz > -0.2:
                    t -= 0.30
                put(x, y, z, ramp(t))

# ---------------------------------------------------------------- moss / dirt
# Moss on top-facing voxels of the rocks, clustered rather than uniform, and a
# ring of dirt where the rocks meet the ground.
for z in range(H):
    for y in range(Y):
        for x in range(X):
            if vol[z, y, x, 3] == 0:
                continue
            if z == 0:
                if hash2(x, y, 9) % 3 == 0:
                    put(x, y, z, "dirt")
                continue
            above = vol[z + 1, y, x, 3] if z + 1 < H else 0
            if above == 0 and hash2(x // 2, y // 2, 6) % 3 == 0:
                put(x, y, z, "moss_h" if hash2(x, y, 7) % 4 == 0 else "moss")
            elif above == 0 and hash2(x, y, 8) % 7 == 0:
                put(x, y, z, "moss_d")


# ---------------------------------------------------------------- views
def top_view(v):
    out = np.zeros((Y, X, 4), np.uint8)
    for z in range(H):
        m = v[z, ..., 3] > 0
        out[m] = v[z][m]
    return out


def front_view(v):
    out = np.zeros((H, X, 4), np.uint8)
    for y in range(Y):  # back to front so the nearest wins
        m = v[:, y, :, 3] > 0
        out[m] = v[:, y, :][m]
    return out[::-1]


def back_view(v):
    out = np.zeros((H, X, 4), np.uint8)
    for y in range(Y - 1, -1, -1):
        m = v[:, y, :, 3] > 0
        out[m] = v[:, y, :][m]
    return out[::-1][:, ::-1]


def side_view(v):
    out = np.zeros((H, Y, 4), np.uint8)
    for x in range(X):
        m = v[:, :, x, 3] > 0
        out[m] = v[:, :, x][m]
    return out[::-1][:, ::-1]  # front pointing left


def compose_sheet(views, out_path, scale=8, gap=6):
    up = [Image.fromarray(v).resize((v.shape[1] * scale, v.shape[0] * scale), Image.NEAREST) for v in views]
    gap_px = gap * scale
    h = max(v.height for v in up)
    w = sum(v.width for v in up) + gap_px * (len(up) - 1)
    sheet = Image.new("RGBA", (w, h), (255, 255, 255, 255))
    x = 0
    for v in up:
        sheet.paste(v, (x, (h - v.height) // 2), v)
        x += v.width + gap_px
    sheet.convert("RGB").save(out_path)


def main() -> None:
    out = Path(__file__).resolve().parent
    strip = np.concatenate(list(vol), axis=1)
    Image.fromarray(strip).save(out / "slices.png")
    print(f"{H} slices of {X} x {Y} px -> {out / 'slices.png'}")

    views = [top_view(vol), side_view(vol), front_view(vol), back_view(vol)]
    compose_sheet(views, out / "views.png")
    build_preview(vol, views, out / "check.png")
    build_html_viewer(vol, views, out / "viewer.html", title="slices")


if __name__ == "__main__":
    main()
