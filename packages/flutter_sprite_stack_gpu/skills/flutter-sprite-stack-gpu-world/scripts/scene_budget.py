#!/usr/bin/env python3
"""Plan and sanity-check a GPU sprite-stack scene before you build it.

Takes a small JSON description of the scene — camera, canvas, the stacks you
will pack, the props you will place — and reports what the GPU renderer would
actually draw: which props are visible, culled or too small, how many slices
and quads land in the vertex stream (slice LOD included), how big the atlases
come out and where the scene is likely to hurt.

The projection mirrors the core `SpriteStackScene.projectObject` (eye, forward,
right, up basis, `perspective = zoom * distance / depth`, `scale = perspective *
object.scale`, yaw `camera.yaw - object.yaw + pi`, pitch from the eye to the
prop) and the culling / LOD rules of `GpuSceneBatch`. Bounds are an estimate of
`boundsFor` — good enough to see a prop vanish or explode, not a pixel oracle.

Usage:
    python3 scene_budget.py scene.json
    python3 scene_budget.py scene.json --json
    python3 scene_budget.py scene.json --max-side 2048

Exit code 0 when the scene has no errors (warnings allowed), 1 on errors.

Scene JSON:
    {
      "canvas": {"width": 256, "height": 256},
      "camera": {"yaw": 0.6, "pitch": 0.55, "distance": 900, "zoom": 1.5,
                 "target": [0, 0, 0], "near": 1},
      "scene": {"minimumProjectedPixels": 0.5, "sliceLod": true,
                "sliceLodPixels": 1.0, "drawOutlines": true,
                "drawShadows": true},
      "stacks": {
        "house": {"slices": 29, "sliceWidth": 48, "sliceHeight": 48, "frames": 1},
        "helicopter": {"slices": 24, "sliceWidth": 68, "sliceHeight": 76, "frames": 8}
      },
      "objects": [
        {"stack": "house", "position": [0, -80, 0], "scale": 1.05,
         "yaw": 0, "frame": 0, "spacing": 1, "billboard": false,
         "sliceStep": null, "outline": true, "shadow": true}
      ],
      "atlas": {"padding": 1, "maxSide": 4096}
    }

Only "stack" and "position" are required on an object. Defaults match the
renderer: scale 1, yaw 0, frame 0, spacing 1, billboard false, sliceStep null
(automatic), outline/shadow true.
"""

from __future__ import annotations

import argparse
import json
import math
import sys


DEFAULT_SCENE = {
    "minimumProjectedPixels": 0.5,
    "sliceLod": True,
    "sliceLodPixels": 1.0,
    "drawOutlines": True,
    "drawShadows": True,
}
DEFAULT_CAMERA = {
    "yaw": 0.6,
    "pitch": 0.55,
    "distance": 900.0,
    "zoom": 1.5,
    "target": [0.0, 0.0, 0.0],
    "near": 1.0,
}


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def norm(v):
    length = math.sqrt(dot(v, v))
    if length < 1e-12:
        return (0.0, 0.0, 0.0)
    return (v[0] / length, v[1] / length, v[2] / length)


def camera_basis(camera):
    yaw = float(camera["yaw"])
    pitch = float(camera["pitch"])
    distance = float(camera["distance"])
    target = tuple(float(v) for v in camera.get("target", [0, 0, 0]))
    cos_p = math.cos(pitch)
    eye = (
        target[0] + distance * math.sin(yaw) * cos_p,
        target[1] - distance * math.cos(yaw) * cos_p,
        target[2] + distance * math.sin(pitch),
    )
    forward = norm(sub(target, eye))
    right = cross(forward, (0.0, 0.0, 1.0))
    if math.sqrt(dot(right, right)) < 1e-9:
        right = (1.0, 0.0, 0.0)
    else:
        right = norm(right)
    up = norm(cross(right, forward))
    return eye, forward, right, up


def drawn_slice_count(count, step):
    if step <= 1:
        return count
    if count <= 0:
        return 0
    multiples = (count - 1) // step + 1
    return multiples if (count - 1) % step == 0 else multiples + 1


def auto_slice_step(scene, spacing, scale):
    if not scene.get("sliceLod", True):
        return 1
    gap = spacing * scale
    if gap <= 0:
        return 1
    step = int(math.floor(float(scene.get("sliceLodPixels", 1.0)) / gap))
    return max(1, step)


def analyse(doc, max_side_override=None):
    errors: list[str] = []
    warnings: list[str] = []

    canvas = doc.get("canvas", {"width": 256, "height": 256})
    width = float(canvas.get("width", 256))
    height = float(canvas.get("height", 256))
    camera = dict(DEFAULT_CAMERA)
    camera.update(doc.get("camera", {}))
    scene = dict(DEFAULT_SCENE)
    scene.update(doc.get("scene", {}))
    atlas_cfg = {"padding": 1, "maxSide": 4096}
    atlas_cfg.update(doc.get("atlas", {}))
    if max_side_override:
        atlas_cfg["maxSide"] = max_side_override

    zoom = float(camera["zoom"])
    distance = float(camera["distance"])
    near = float(camera.get("near", 1.0))
    eye, forward, right, up = camera_basis(camera)

    stacks = doc.get("stacks", {})
    objects = doc.get("objects", [])
    if not objects:
        warnings.append("no objects in the scene")

    rows = []
    totals = {
        "drawn": 0,
        "culled": 0,
        "behindCamera": 0,
        "tooSmall": 0,
        "slicesDrawn": 0,
        "slicesTotal": 0,
        "bodyQuads": 0,
        "inkQuads": 0,
        "shadowQuads": 0,
        "outlined": 0,
        "shadowed": 0,
    }

    for index, obj in enumerate(objects):
        name = obj.get("stack")
        if name not in stacks:
            errors.append(
                f"object[{index}]: stack '{name}' is not in \"stacks\" — it would "
                "not be in the atlas and the renderer would throw"
            )
            continue
        stack = stacks[name]
        slices = int(stack.get("slices", 0))
        slice_w = float(stack.get("sliceWidth", 0))
        slice_h = float(stack.get("sliceHeight", 0))
        frames = int(stack.get("frames", 1))
        if slices <= 0 or slice_w <= 0 or slice_h <= 0:
            errors.append(
                f"stacks.{name}: needs positive slices / sliceWidth / sliceHeight"
            )
            continue
        frame = int(obj.get("frame", 0))
        if frame < 0 or frame >= frames:
            warnings.append(
                f"object[{index}] ({name}): frame {frame} is clamped "
                f"(stack has {frames} frame(s))"
            )

        pos = tuple(float(v) for v in obj.get("position", [0, 0, 0]))
        scale = float(obj.get("scale", 1))
        spacing = float(obj.get("spacing", 1))
        billboard = bool(obj.get("billboard", False))
        rel = sub(pos, eye)
        depth = dot(rel, forward)
        if depth < near:
            totals["behindCamera"] += 1
            rows.append({"index": index, "stack": name, "status": "behind camera"})
            continue

        perspective = zoom * distance / depth
        screen_x = width / 2 + dot(rel, right) * perspective
        screen_y = height / 2 - dot(rel, up) * perspective
        scale_px = perspective * scale
        if billboard:
            pitch_obj = float(camera["pitch"])
        else:
            horizontal = math.hypot(rel[0], rel[1])
            pitch_obj = math.pi / 2 if horizontal < 1e-9 else math.atan2(-rel[2], horizontal)

        # Approximate projected bounds (the core uses boundsFor — this is the
        # slab: art width x (squashed art height + slice lift)).
        box_w = slice_w * scale_px
        box_h = (slice_h * math.sin(pitch_obj) + (slices - 1) * spacing) * scale_px
        left, right_edge = screen_x - box_w / 2, screen_x + box_w / 2
        top, bottom = screen_y - box_h, screen_y

        visible = not (
            right_edge < 0 or left > width or bottom < 0 or top > height
        )
        if not visible:
            totals["culled"] += 1
            rows.append({
                "index": index, "stack": name, "status": "culled",
                "screen": [round(screen_x, 1), round(screen_y, 1)],
                "depth": round(depth, 1),
            })
            continue

        min_px = float(scene.get("minimumProjectedPixels", 0))
        if min_px > 0 and box_w < min_px and box_h < min_px:
            totals["tooSmall"] += 1
            rows.append({
                "index": index, "stack": name, "status": "too small",
                "screen": [round(screen_x, 1), round(screen_y, 1)],
                "depth": round(depth, 1),
                "size": [round(box_w, 1), round(box_h, 1)],
            })
            continue

        step = obj.get("sliceStep")
        if step is None:
            step = 24 if obj.get("cut") else auto_slice_step(scene, spacing, scale_px)
        step = max(1, int(step))
        drawn = drawn_slice_count(slices, step)
        outline = bool(obj.get("outline", True)) and bool(scene.get("drawOutlines", True))
        shadow = bool(obj.get("shadow", True)) and bool(scene.get("drawShadows", True))
        ink = drawn * 4 if outline else 0

        totals["drawn"] += 1
        totals["slicesDrawn"] += drawn
        totals["slicesTotal"] += slices
        totals["bodyQuads"] += drawn
        totals["inkQuads"] += ink
        totals["shadowQuads"] += 1 if shadow else 0
        totals["outlined"] += 1 if outline else 0
        totals["shadowed"] += 1 if shadow else 0
        rows.append({
            "index": index, "stack": name, "status": "drawn",
            "screen": [round(screen_x, 1), round(screen_y, 1)],
            "depth": round(depth, 1),
            "scale": round(scale_px, 2),
            "size": [round(box_w, 1), round(box_h, 1)],
            "lodStep": step,
            "slicesDrawn": drawn,
            "slicesTotal": slices,
            "quads": drawn + ink + (1 if shadow else 0),
        })
        if box_h < 6:
            warnings.append(
                f"object[{index}] ({name}): only {box_h:.1f} px tall on screen — "
                "it will read as a blob; move it closer, raise scale or drop it"
            )

    # --- atlas estimates ---------------------------------------------------
    padding = int(atlas_cfg.get("padding", 1))
    max_side = int(atlas_cfg.get("maxSide", 4096))
    area = 0
    footprint_area = 0
    for name, stack in stacks.items():
        slices = int(stack.get("slices", 0))
        slice_w = float(stack.get("sliceWidth", 0))
        slice_h = float(stack.get("sliceHeight", 0))
        frames = int(stack.get("frames", 1))
        area += frames * slices * (slice_w + padding) * (slice_h + padding)
        footprint_area += frames * (slice_w + padding) * (slice_h + padding)
    # Shelf packing wastes some space; the core packs tightly but never perfect.
    atlas_side = math.sqrt(area * 1.15)
    footprint_side = math.sqrt(footprint_area * 1.15)
    atlas_bytes = int(area * 1.15 * 4)
    footprint_bytes = int(footprint_area * 1.15 * 4)
    if atlas_side > max_side:
        errors.append(
            f"slice atlas estimate {atlas_side:.0f} px exceeds maxSide {max_side} "
            "— split the set across atlases or cut frames/slices"
        )
    if footprint_side > max_side:
        errors.append(
            f"footprint atlas estimate {footprint_side:.0f} px exceeds maxSide "
            f"{max_side} — the footprint pack throws above 4096 by default"
        )

    total_quads = totals["bodyQuads"] + totals["inkQuads"] + totals["shadowQuads"]
    vertices = total_quads * 4
    floats = vertices * 10

    if totals["drawn"] == 0 and objects:
        warnings.append("nothing is drawn at this camera — check position, distance and culling")
    if totals["slicesDrawn"] and totals["slicesTotal"]:
        saved = 1 - totals["slicesDrawn"] / totals["slicesTotal"]
        if saved > 0.001:
            warnings.append(
                f"slice LOD skips {saved * 100:.0f}% of the slices "
                f"({totals['slicesDrawn']}/{totals['slicesTotal']} drawn)"
            )
    if totals["slicesDrawn"] > 50000:
        warnings.append(
            f"{totals['slicesDrawn']} slices in one frame is a lot — expect "
            "several ms of CPU vertex building on a phone"
        )

    return {
        "canvas": [width, height],
        "camera": camera,
        "totals": totals,
        "totalQuads": total_quads,
        "vertexFloats": floats,
        "atlases": {
            "sliceSideEstimate": round(atlas_side, 1),
            "sliceBytesEstimate": atlas_bytes,
            "footprintSideEstimate": round(footprint_side, 1),
            "footprintBytesEstimate": footprint_bytes,
        },
        "rows": rows,
        "errors": errors,
        "warnings": warnings,
    }


def print_report(result):
    t = result["totals"]
    print("Scene budget")
    print("=" * 72)
    print(
        f"canvas {int(result['canvas'][0])}x{int(result['canvas'][1])}  "
        f"camera yaw={result['camera']['yaw']} pitch={result['camera']['pitch']} "
        f"dist={result['camera']['distance']} zoom={result['camera']['zoom']}"
    )
    print()
    head = (
        f"{'#':>3} {'stack':<14} {'status':<10} {'screen':>13} {'depth':>7} "
        f"{'size px':>12} {'lod':>4} {'slices':>8} {'quads':>6}"
    )
    print(head)
    print("-" * len(head))
    for row in result["rows"]:
        if row["status"] == "drawn":
            print(
                f"{row['index']:>3} {row['stack']:<14} {'drawn':<10} "
                f"{str(row['screen']):>13} {row['depth']:>7} "
                f"{str(row['size']):>12} {row['lodStep']:>4} "
                f"{row['slicesDrawn']:>4}/{row['slicesTotal']:<3} {row['quads']:>6}"
            )
        else:
            screen = row.get("screen", "")
            depth = row.get("depth", "")
            print(
                f"{row['index']:>3} {row['stack']:<14} {row['status']:<10} "
                f"{str(screen):>13} {str(depth):>7}"
            )
    print()
    print(
        f"drawn {t['drawn']} · culled {t['culled']} · behind {t['behindCamera']} · "
        f"too small {t['tooSmall']}"
    )
    print(
        f"slices {t['slicesDrawn']}/{t['slicesTotal']} · body {t['bodyQuads']} · "
        f"ink {t['inkQuads']} · shadow {t['shadowQuads']} · "
        f"total {result['totalQuads']} quads ({result['vertexFloats']} floats)"
    )
    a = result["atlases"]
    print(
        f"slice atlas ~{a['sliceSideEstimate']} px side (~{a['sliceBytesEstimate'] / 1024:.0f} KB) · "
        f"footprints ~{a['footprintSideEstimate']} px side "
        f"(~{a['footprintBytesEstimate'] / 1024:.0f} KB)"
    )
    print()
    for e in result["errors"]:
        print(f"ERROR   {e}")
    for w in result["warnings"]:
        print(f"warning {w}")
    if not result["errors"] and not result["warnings"]:
        print("no problems found")
    print()
    print("Estimates: projected bounds are a slab around the footprint centre, not")
    print("boundsFor; the GPU's own frame time is not visible from Dart anyway.")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("scene", help="scene JSON (use - for stdin)")
    parser.add_argument("--json", action="store_true", help="machine-readable output")
    parser.add_argument("--max-side", type=int, default=None, help="atlas side limit")
    args = parser.parse_args()

    if args.scene == "-":
        doc = json.load(sys.stdin)
    else:
        with open(args.scene, "r", encoding="utf-8") as handle:
            doc = json.load(handle)

    result = analyse(doc, args.max_side)
    if args.json:
        print(json.dumps(result, indent=2))
    else:
        print_report(result)
    return 1 if result["errors"] else 0


if __name__ == "__main__":
    sys.exit(main())
