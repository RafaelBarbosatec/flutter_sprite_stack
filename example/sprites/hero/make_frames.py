#!/usr/bin/env python3
"""Generate the animated hero sprite stack used by both examples.

The hero is a 24 x 24 voxel character built from a small rig (thigh / shin /
boot, pelvis, torso, arms, head, backpack) and sliced from the ground up, one
art pixel per slice. Every animation frame is a full strip of 30
cross-sections, stacked vertically into one frame atlas:

    frame 0: [z0][z1]...[z29]   idle 0
    frame 1: [z0][z1]...[z29]   idle 1
    ...
    frame 3: [z0][z1]...[z29]   idle 3
    frame 4: [z0][z1]...[z29]   run 0
    ...
    frame 11: [z0][z1]...[z29]  run 7

The two clips share one sheet as ranges of frames: idle = frames 0..3 (a
breathing bob, arms swaying a touch), run = frames 4..11 (a full eight-frame
run cycle: thighs and bent arms swinging opposite, knees folding on the
recovery swing, a forward lean and a two-per-stride body bounce).

Output: frames.png (30 * 24 x 12 * 24 = 720 x 288 px) plus a preview.png
contact sheet of the frames rendered as stacked sprites. Run it with:

    python3 example/sprites/hero/make_frames.py

Needs numpy and Pillow (the other generators in example/sprites/ use them too).
"""
from __future__ import annotations

import math
from pathlib import Path

import numpy as np
from PIL import Image

SIZE = 24  # slice width and depth, in art pixels
SLICES = 30  # height: one cross-section per art pixel
IDLE_FRAMES = 4
RUN_FRAMES = 8
FRAMES = IDLE_FRAMES + RUN_FRAMES

CX = 12.0  # the character's vertical axis
CY = 11.5  # depth centre

# Material ramps: shadow, base, light. A voxel picks its tone from how far it
# sits towards the upper-left of its own cross-section, so each limb reads as a
# lit cylinder/box instead of a flat blob.
SKIN = ((186, 136, 100), (232, 184, 148), (250, 214, 180))
HAIR = ((34, 25, 20), (58, 41, 31), (86, 62, 46))
EYE = ((16, 14, 18), (24, 21, 26), (38, 34, 42))
JACKET = ((26, 76, 92), (42, 110, 130), (66, 144, 164))
JACKET_TRIM = ((20, 58, 72), (34, 88, 106), (52, 116, 134))
SHIRT = ((180, 172, 154), (226, 218, 200), (248, 244, 230))
PANTS = ((32, 40, 60), (50, 62, 86), (72, 88, 116))
BOOT = ((32, 24, 18), (54, 40, 30), (80, 60, 44))
SOLE = ((20, 16, 14), (34, 28, 22), (50, 40, 32))
BELT = ((24, 18, 14), (42, 32, 22), (64, 48, 34))
BUCKLE = ((152, 120, 52), (212, 176, 84), (248, 222, 136))
PACK = ((90, 56, 30), (138, 88, 48), (176, 120, 70))
PACK_FLAP = ((64, 40, 22), (102, 64, 36), (138, 90, 54))


def tone(ramp, light: float):
    if light < 0.34:
        return ramp[0]
    if light < 0.68:
        return ramp[1]
    return ramp[2]


def lit(nx: float, ny: float) -> float:
    """0 (shaded) .. 1 (lit) for a top-view slice lit from the upper left."""
    return 0.52 - 0.28 * nx - 0.28 * ny


# --- Rig --------------------------------------------------------------------

# Heights (world z, art pixels), standing on the ground at z = 0.
HIP_Z = 12.0
WAIST_Z = 15.0
SHOULDER_Z = 21.5
THIGH = 4.0
SHIN = 5.0
BOOT_H = 3.0
UPPER_ARM = 4.5
FOREARM = 3.5
HAND_H = 2.0
LEG_X = (9.5, 14.5)  # left, right leg centres
ARM_X = (6.5, 17.5)  # left, right arm centres

Voxels = dict[tuple[int, int, int], tuple[int, int, int]]


def rot2(dy: float, dz: float, angle: float) -> tuple[float, float]:
    """Rotate a offset in the y-z plane.

    An upward point (0, +z) tilts towards +y (the character's front) for a
    positive angle; a downward limb swings backwards for a positive angle.
    """
    c, s = math.cos(angle), math.sin(angle)
    return dy * c + dz * s, -dy * s + dz * c


def inv_rot2(dy: float, dz: float, angle: float) -> tuple[float, float]:
    return rot2(dy, dz, -angle)


def offset_yz(pivot: tuple[float, float, float], dy: float, dz: float, angle: float):
    ry, rz = rot2(dy, dz, angle)
    return (pivot[0], pivot[1] + ry, pivot[2] + rz)


def put(out: Voxels, x: int, y: int, z: int, rgb) -> None:
    if 0 <= x < SIZE and 0 <= y < SIZE and 0 <= z < SLICES:
        out[(x, y, z)] = rgb


def box(out: Voxels, pivot, angle: float, x0: float, x1: float, y0: float, y1: float,
        z0: float, z1: float, material) -> None:
    """Voxelise an axis-aligned box rotated about `pivot` in the y-z plane."""
    px, py, pz = pivot
    ys = []
    zs = []
    for ly in (y0, y1):
        for lz in (z0, z1):
            wy, wz = rot2(ly, lz, angle)
            ys.append(py + wy)
            zs.append(pz + wz)
    hx = max(abs(x0), abs(x1))
    hy = max(abs(y0), abs(y1))
    hz = max(abs(z0), abs(z1))
    for x in range(math.floor(px + x0) - 1, math.ceil(px + x1) + 2):
        lx = x + 0.5 - px
        if lx < x0 or lx > x1:
            continue
        nx = lx / hx if hx else 0.0
        for y in range(math.floor(min(ys)) - 1, math.ceil(max(ys)) + 2):
            for z in range(math.floor(min(zs)) - 1, math.ceil(max(zs)) + 2):
                ly, lz = inv_rot2(y + 0.5 - py, z + 0.5 - pz, angle)
                if not (y0 <= ly <= y1 and z0 <= lz <= z1):
                    continue
                ny = ly / hy if hy else 0.0
                nz = lz / hz if hz else 0.0
                rgb = material(lx, ly, lz, nx, ny, nz)
                if rgb is not None:
                    put(out, x, y, z, rgb)


def ellipsoid(out: Voxels, center, radii, angle: float, material) -> None:
    cx, cy, cz = center
    rx, ry, rz = radii
    r = max(ry, rz)
    for x in range(math.floor(cx - rx) - 1, math.ceil(cx + rx) + 2):
        lx = x + 0.5 - cx
        nx = lx / rx
        if abs(nx) > 1:
            continue
        for y in range(math.floor(cy - r) - 1, math.ceil(cy + r) + 2):
            for z in range(math.floor(cz - r) - 1, math.ceil(cz + r) + 2):
                ly, lz = inv_rot2(y + 0.5 - cy, z + 0.5 - cz, angle)
                ny, nz = ly / ry, lz / rz
                if nx * nx + ny * ny + nz * nz > 1.0:
                    continue
                rgb = material(lx, ly, lz, nx, ny, nz)
                if rgb is not None:
                    put(out, x, y, z, rgb)


# --- Materials --------------------------------------------------------------


def flat(ramp):
    def mat(lx, ly, lz, nx, ny, nz):
        return tone(ramp, lit(nx, ny))

    return mat


def torso_mat(lx, ly, lz, nx, ny, nz):
    # Open jacket: a shirt strip down the front, a darker collar on top.
    if ly > 1.45 and abs(lx) < 1.3:
        return tone(SHIRT, lit(nx, ny))
    if lz > 6.2:
        return tone(JACKET_TRIM, lit(nx, ny))
    return tone(JACKET, lit(nx, ny))


def pelvis_mat(lx, ly, lz, nx, ny, nz):
    if lz > 2.2:  # belt band on the top slice
        if ly > 1.5 and abs(lx) < 1.1:
            return tone(BUCKLE, lit(nx, ny))
        return tone(BELT, lit(nx, ny))
    return tone(PANTS, lit(nx, ny))


def boot_mat(lx, ly, lz, nx, ny, nz):
    if lz < -2.3:  # sole
        return tone(SOLE, lit(nx, ny))
    return tone(BOOT, lit(nx, ny))


def forearm_mat(lx, ly, lz, nx, ny, nz):
    if lz < -2.6:  # shirt cuff above the hand
        return tone(SHIRT, lit(nx, ny))
    return tone(JACKET, lit(nx, ny))


def pack_mat(lx, ly, lz, nx, ny, nz):
    if lz > 5.2:  # flap over the top
        return tone(PACK_FLAP, lit(nx, ny))
    if abs(lx) < 0.9 and 3.2 < lz < 4.4 and ly < -3.6:  # buckle
        return tone(BUCKLE, lit(nx, ny))
    return tone(PACK, lit(nx, ny))


def head_mat(lx, ly, lz, nx, ny, nz):
    # Two eyes on the front of the face, one voxel wide each.
    if ny > 0.7 and -0.3 <= nz <= 0.45 and 0.25 < abs(nx) < 0.62:
        return tone(EYE, lit(nx, ny))
    # Hair: crown, back of the head, short sideburns.
    if nz > 0.42 or (ny < -0.2 and nz > -0.35) or (abs(nx) > 0.78 and ny < 0.1 and nz > -0.1):
        return tone(HAIR, lit(nx, ny))
    return tone(SKIN, lit(nx, ny))


# --- Poses ------------------------------------------------------------------


def idle_pose(index: int):
    phase = 2 * math.pi * index / IDLE_FRAMES
    breath = math.sin(phase)
    return {
        'bob': -1.0 if breath > 0.35 else 0.0,
        'lean': 0.0,
        'legs': ((0.0, 0.0), (0.0, 0.0)),
        'arms': (0.05 * breath, -0.05 * breath),
        'elbow': 0.12 + 0.04 * breath,
        'head': 0.03 * breath,
    }


def run_pose(index: int):
    phase = 2 * math.pi * index / RUN_FRAMES
    legs = []
    arms = []
    for side_phase, arm_sign in ((phase, -1.0), (phase + math.pi, 1.0)):
        hip = 0.55 * math.sin(side_phase)
        # The shin folds back while that leg recovers from the back swing.
        knee = 0.85 * max(0.0, -math.sin(side_phase - 0.6))
        legs.append((hip, knee))
        arms.append(0.70 * arm_sign * math.sin(phase))
    return {
        # The stride lifts the feet, so the body has no bob of its own: the
        # grounding pass drops it onto whichever foot is lowest, and that
        # lift-and-drop is the run's bounce.
        'bob': 0.0,
        'lean': 0.20,
        'legs': tuple(legs),
        'arms': tuple(arms),
        'elbow': 1.05,
        'head': -0.16,
    }


def build_frame(kind: str, index: int) -> Voxels:
    pose = idle_pose(index) if kind == 'idle' else run_pose(index)
    bob = pose['bob']
    lean = pose['lean']
    hip_z = HIP_Z + bob

    out: Voxels = {}

    # Legs: thigh, shin and boot chained from the hip.
    for x, (hip_fwd, knee_bend) in zip(LEG_X, pose['legs']):
        hip_pivot = (x, CY, hip_z)
        hip_angle = -hip_fwd
        box(out, hip_pivot, hip_angle, -1.5, 1.5, -1.5, 1.5, -THIGH, 0.0, flat(PANTS))
        knee = offset_yz(hip_pivot, 0, -THIGH, hip_angle)
        shin_angle = hip_angle + knee_bend
        box(out, knee, shin_angle, -1.5, 1.5, -1.5, 1.5, -SHIN, 0.0, flat(PANTS))
        ankle = offset_yz(knee, 0, -SHIN, shin_angle)
        box(out, ankle, shin_angle, -1.5, 1.5, -1.5, 2.5, -BOOT_H, 0.0, boot_mat)

    # Pelvis with its belt band, on the hips.
    box(out, (CX, CY, hip_z), 0.0, -3.9, 3.9, -2.2, 2.2, 0.0, 3.0, pelvis_mat)

    waist = (CX, CY, hip_z + 3.0)

    # Backpack first, so the torso covers its straps side.
    box(out, waist, lean, -2.8, 2.8, -4.4, -2.5, 1.0, 7.0, pack_mat)

    # Torso, neck and head lean forward together.
    box(out, waist, lean, -4.0, 4.0, -2.5, 2.5, 0.0, 7.0, torso_mat)
    neck = offset_yz(waist, 0, 7.0, lean)
    box(out, neck, lean, -1.0, 1.0, -1.2, 1.2, 0.0, 2.0, flat(SKIN))
    head_center = offset_yz(waist, 0, 11.3, lean)
    ellipsoid(out, head_center, (3.6, 3.6, 3.3), lean + pose['head'], head_mat)

    # Arms: upper arm, forearm and hand chained from the shoulder.
    shoulder = offset_yz(waist, 0, SHOULDER_Z - WAIST_Z, lean)
    for x, arm_fwd in zip(ARM_X, pose['arms']):
        arm_angle = lean - arm_fwd
        shoulder_pivot = (x, shoulder[1], shoulder[2])
        box(out, shoulder_pivot, arm_angle, -1.5, 1.5, -1.5, 1.5, -UPPER_ARM, 0.0, flat(JACKET))
        elbow = offset_yz(shoulder_pivot, 0, -UPPER_ARM, arm_angle)
        forearm_angle = arm_angle - pose['elbow']
        box(out, elbow, forearm_angle, -1.5, 1.5, -1.5, 1.5, -FOREARM, 0.0, forearm_mat)
        wrist = offset_yz(elbow, 0, -FOREARM, forearm_angle)
        box(out, wrist, forearm_angle, -1.4, 1.4, -1.4, 1.4, -HAND_H, 0.0, flat(SKIN))

    return ground(out)


def ground(voxels: Voxels) -> Voxels:
    """Drops (or lifts) the frame so its lowest voxel sits on slice 0.

    A run only touches the ground with the planted foot: the pose swings the
    legs above z = 0 and the whole body follows the foot down, which is where
    the bounce comes from. Idle's breathing bob goes the other way (below 0,
    clipped by `put`), so it is left alone.
    """
    if not voxels:
        return voxels
    lowest = min(z for (_, _, z) in voxels)
    if lowest <= 0:
        return voxels
    return {(x, y, z - lowest): rgb for (x, y, z), rgb in voxels.items()}


# --- Output -----------------------------------------------------------------


def frame_slices(voxels: Voxels) -> list[np.ndarray]:
    slices = [np.zeros((SIZE, SIZE, 4), dtype=np.uint8) for _ in range(SLICES)]
    for (x, y, z), (r, g, b) in voxels.items():
        slices[z][y, x] = (r, g, b, 255)
    return slices


def composite(slices: list[np.ndarray], squash: float = 0.75) -> np.ndarray:
    """Cheap stacked preview of one frame (what the renderer does, roughly)."""
    height = SLICES + int(round(SIZE * squash)) + 2
    canvas = np.zeros((height, SIZE, 4), dtype=np.uint8)
    ground = height - 1
    for z, sl in enumerate(slices):
        for y in range(SIZE):
            sy = ground - z - int(round((SIZE - 1 - y) * squash))
            if not (0 <= sy < height):
                continue
            row = sl[y]
            mask = row[:, 3] > 0
            canvas[sy, mask] = row[mask]
    return canvas


ASCII_RAMP = ' .:-=+*#%@'


def ascii_frame(img: np.ndarray) -> list[str]:
    lines = []
    for row in img:
        chars = []
        for r, g, b, a in row:
            if a == 0:
                chars.append(' ')
            else:
                lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
                chars.append(ASCII_RAMP[min(len(ASCII_RAMP) - 1, int(lum * len(ASCII_RAMP)))])
        lines.append(''.join(chars))
    return lines


def write_preview(composites: list[np.ndarray], out_path: Path, scale: int = 4) -> None:
    gap = 4
    cols = 4
    rows = (len(composites) + cols - 1) // cols
    cell_w = SIZE
    cell_h = max(c.shape[0] for c in composites)
    sheet = Image.new(
        'RGBA',
        ((cell_w + gap) * cols * scale, (cell_h + gap) * rows * scale),
        (22, 26, 34, 255),
    )
    for i, comp in enumerate(composites):
        col = i % cols
        row = i // cols
        tile = Image.fromarray(comp, 'RGBA').resize((SIZE * scale, comp.shape[0] * scale), Image.NEAREST)
        sheet.alpha_composite(
            tile,
            ((col * (cell_w + gap)) * scale, (row * (cell_h + gap) + (cell_h - comp.shape[0])) * scale),
        )
    sheet.save(out_path)


def main() -> None:
    here = Path(__file__).resolve().parent
    composites = []
    strips = []
    for frame in range(FRAMES):
        kind = 'idle' if frame < IDLE_FRAMES else 'run'
        index = frame if kind == 'idle' else frame - IDLE_FRAMES
        slices = frame_slices(build_frame(kind, index))
        strips.append(np.concatenate(slices, axis=1))
        composites.append(composite(slices))

    atlas = np.concatenate(strips, axis=0)
    Image.fromarray(atlas, 'RGBA').save(here / 'frames.png')
    print(f'wrote frames.png ({atlas.shape[1]}x{atlas.shape[0]}, '
          f'{SLICES} slices x {FRAMES} frames)')

    Image.fromarray(np.concatenate(strips[0:1], axis=0), 'RGBA').save(here / 'slices.png')
    write_preview(composites, here / 'preview.png')
    print('wrote slices.png and preview.png')


if __name__ == '__main__':
    main()
