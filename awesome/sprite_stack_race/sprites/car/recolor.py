#!/usr/bin/env python3
"""Give each imported car strip its own paint.

The 2026-12 import arrived with duplicated schemes: the Audi R8 GT and the
BMW 1M shared the same silver-blue palette, the Corvette Z06 and the Mustang
Boss 302 were both orange, and the Ferrari 458 wore the same red as the F1.
Two cars at the start line that look identical make the garage pointless, so
three of the strips are recoloured here:

* `hue` — the body is already saturated (the Mustang): every pixel inside a
  window around the current paint hue is rotated to the new hue, keeping its
  own saturation and value. This is the same hue-window rule the garage's
  paint chips use (`lib/garage/livery.dart`), so the shading, panel lines and
  highlights survive.
* `paint` — the body is near-neutral silver (the Audi and the BMW): value is
  kept above the glass and the tyres, but hue and saturation are set outright,
  because a hue rotation on 5% saturation is invisible. The value is scaled a
  little so the result reads as paint rather than as a neon highlight.

The two silver strips also carried pure-white speculars (the roof panel and the
shoulder strips). White on silver reads as a highlight; white on green or blue
reads as a hole, so in `paint` mode those pixels are laid over the lightest
shade of the new paint at `white_opacity` — the look of a white layer at 35%
opacity that takes the colour of the body under it.

Run from anywhere: `python3 recolor.py` (needs Pillow). The F1 (`slices.png`),
the Ferrari and the Corvette are left untouched.
"""
from __future__ import annotations

from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent

# Target paint per strip.
#   mode 'hue'   — from_hue/window select the paint in the source art.
#   mode 'paint' — neutral_paint is the hue of the silver body; value_min
#                  keeps glass (#2c405c, v 0.36) and tyres (v < 0.3) out.
JOBS = {
    # BMW blue (Estoril-ish).
    'bmw_1m_slices.png': dict(
        mode='paint',
        hue=212,
        saturation=0.62,
        value_scale=0.86,
        neutral_paint=213,
        value_min=0.55,
        white_opacity=0.35,
    ),
    # Audi green (Sonoma-ish).
    'audi_r8_gt_slices.png': dict(
        mode='paint',
        hue=130,
        saturation=0.62,
        value_scale=0.86,
        neutral_paint=213,
        value_min=0.55,
        white_opacity=0.35,
    ),
    # Mustang yellow (Yellow Blaze-ish), from the orange it arrived in.
    'mustang_boss_302_slices.png': dict(
        mode='hue',
        from_hue=16,
        window=32,
        hue=52,
        min_saturation=0.35,
    ),
}


def hue_delta(a: float, b: float) -> float:
    """Shortest signed distance on the hue circle, in degrees."""
    return (a - b + 180) % 360 - 180


def recolor(path: Path, job: dict) -> tuple[int, int]:
    image = Image.open(path).convert('RGBA')
    px = image.load()
    changed = 0
    whites: list[tuple[int, int]] = []
    light_v = 0.0
    for y in range(image.height):
        for x in range(image.width):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            h, s, v = rgb_to_hsv(r / 255, g / 255, b / 255)
            if job['mode'] == 'hue':
                if s < job['min_saturation'] or v < 0.08:
                    continue
                if abs(hue_delta(h * 360, job['from_hue'])) > job['window']:
                    continue
                nr, ng, nb = hsv_to_rgb(job['hue'] / 360, s, v)
            else:
                if s < 0.03 and v > 0.9:
                    whites.append((x, y))
                    continue
                if v < job['value_min'] or s < 0.03:
                    continue
                if abs(hue_delta(h * 360, job['neutral_paint'])) > 20:
                    continue
                if v > light_v:
                    light_v = v
                nr, ng, nb = hsv_to_rgb(
                    job['hue'] / 360, job['saturation'], v * job['value_scale']
                )
            px[x, y] = (round(nr * 255), round(ng * 255), round(nb * 255), a)
            changed += 1

    opacity = job.get('white_opacity', 0)
    if whites and opacity and light_v:
        lr, lg, lb = hsv_to_rgb(
            job['hue'] / 360, job['saturation'], light_v * job['value_scale']
        )
        laid = (
            round((lr * (1 - opacity) + opacity) * 255),
            round((lg * (1 - opacity) + opacity) * 255),
            round((lb * (1 - opacity) + opacity) * 255),
        )
        for x, y in whites:
            px[x, y] = (*laid, px[x, y][3])
            changed += 1

    image.save(path)
    return changed, len(whites)


def rgb_to_hsv(r: float, g: float, b: float) -> tuple[float, float, float]:
    mx, mn = max(r, g, b), min(r, g, b)
    d = mx - mn
    if d == 0:
        h = 0.0
    elif mx == r:
        h = ((g - b) / d) % 6
    elif mx == g:
        h = (b - r) / d + 2
    else:
        h = (r - g) / d + 4
    return h / 6, 0.0 if mx == 0 else d / mx, mx


def hsv_to_rgb(h: float, s: float, v: float) -> tuple[float, float, float]:
    i = int(h * 6) % 6
    f = h * 6 - int(h * 6)
    p = v * (1 - s)
    q = v * (1 - f * s)
    t = v * (1 - (1 - f) * s)
    return [
        (v, t, p),
        (q, v, p),
        (p, v, t),
        (p, q, v),
        (t, p, v),
        (v, p, q),
    ][i]


if __name__ == '__main__':
    for name, job in JOBS.items():
        count, whites = recolor(HERE / name, job)
        print(f'{name}: repainted {count} pixels ({whites} speculars tinted)')
