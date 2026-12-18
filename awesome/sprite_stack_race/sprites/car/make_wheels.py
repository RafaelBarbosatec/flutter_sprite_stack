"""Split each race car into a chassis and its two front wheel stacks.

A sprite stack is a strip of vertical cells; every cell is the car's footprint
at one height above the ground (`sliceCount` cells, left to right = bottom to
top). The nose points **down** the cell (the game draws the stack facing down
at yaw 0), so the front pair of tyres is the one at the larger row index and
the rear pair the smaller one.

Only the front wheels are cut out: the rear ones never turn relative to the
body, so they stay painted in the chassis and cost nothing per frame. Each
front tyre carries its paint on the **outer** edge, so the left and right
wheels are two different crops, not a mirror of one.

For every car this script writes:

  <car>_chassis.png       the strip with the two front drums erased,
  <car>_wheel_left.png    the left front tyre (its own small stack),
  <car>_wheel_right.png   the right front tyre.

The game then draws the chassis as a `SpriteStackGroup` with the two wheels as
`SpriteStackChild` stacks on sockets, so they can be steered without
repainting the body.

Run from anywhere:  python make_wheels.py
"""
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent

# One entry per car:
#   source       — the strip as it ships today
#   slices       — cells in that strip (live slices = the wheel's height)
#   cell         — (width, height) of one cell, asserted against the file
#   front        — (x0, x1, y0, y1) of the LEFT front tyre, x0/y0 inclusive,
#                  x1/y1 exclusive. The right one is the same box mirrored
#                  across the cell. The box spans the tyre's full bulge.
#   wheel_slices — how many of the lowest cells the tyre occupies.
#   trim         — hue (degrees) of the car's paint. Bodywork of that colour
#                  crossing the tyre is dropped so it does not spin with it.
CARS = {
    'f1': {
        'source': 'slices.png',
        'slices': 15,
        'cell': (38, 72),
        'front': (3, 11, 48, 61),
        'wheel_slices': 12,
        'trim': 0,
    },
    'cometa': {
        'source': 'cometa_car.png',
        'slices': 18,
        'cell': (27, 44),
        'front': (0, 6, 31, 38),
        'wheel_slices': 2,
        'trim': 130,
    },
    'cobra': {
        'source': 'cobra_car.png',
        'slices': 15,
        'cell': (24, 43),
        'front': (1, 6, 31, 35),
        'wheel_slices': 2,
        'trim': 212,
    },
}


def mirror(box, cell_w):
    x0, x1, y0, y1 = box
    return (cell_w - x1, cell_w - x0, y0, y1)


def wheel_crop(strip, box, cell, wheel_slices, trim_hue):
    """One wheel as a horizontal strip: [wheel_slices] cells, bottom first."""
    x0, x1, y0, y1 = box
    crops = [
        strip[y0:y1, i * cell + x0:i * cell + x1, :]
        for i in range(wheel_slices)
    ]
    wheel = np.concatenate(crops, axis=1)

    # Drop bodywork pixels that cross the tyre (the wing tips are painted over
    # the wheel well): they would spin with the wheel if they stayed. Paint is
    # anything saturated and bright within 30 degrees of the car's own colour.
    rgb = wheel[..., :3].astype(float)
    mx = rgb.max(axis=2)
    mn = rgb.min(axis=2)
    delta = mx - mn
    sat = np.where(mx > 0, delta / np.maximum(mx, 1), 0.0)
    val = mx / 255.0

    hue = np.zeros_like(mx)
    # Greys have no hue (and no divide): the mask keeps them out of the paint.
    safe = np.where(delta > 0, delta, 1)
    red = (mx == rgb[..., 0]) & (delta > 0)
    green = (mx == rgb[..., 1]) & (delta > 0) & ~red
    blue = (mx == rgb[..., 2]) & (delta > 0) & ~red & ~green
    hue[red] = 60 * (((rgb[..., 1] - rgb[..., 2]) / safe)[red] % 6)
    hue[green] = 60 * (((rgb[..., 2] - rgb[..., 0]) / safe)[green] + 2)
    hue[blue] = 60 * (((rgb[..., 0] - rgb[..., 1]) / safe)[blue] + 4)
    off = np.abs((hue - trim_hue + 180) % 360 - 180)

    paint = (
        (wheel[..., 3] > 0) & (sat > 0.5) & (val > 0.4) & (off <= 30)
    )
    wheel[paint] = 0
    return wheel, int(paint.sum())


def main():
    for name, cfg in CARS.items():
        source = Image.open(HERE / cfg['source']).convert('RGBA')
        strip = np.array(source)
        height = strip.shape[0]
        cell = strip.shape[1] // cfg['slices']
        assert (cell, height) == cfg['cell'], (name, cell, height)

        left_box = cfg['front']
        right_box = mirror(left_box, cell)
        slices = cfg['wheel_slices']

        for side, box in (('left', left_box), ('right', right_box)):
            wheel, dropped = wheel_crop(strip, box, cell, slices, cfg['trim'])
            Image.fromarray(wheel).save(HERE / f'{name}_wheel_{side}.png')
            print(f'{name}_wheel_{side}: {box[1] - box[0]}x{box[3] - box[2]} cell, '
                  f'{slices} slices, body pixels dropped: {dropped}')

        # Erase the two front wheels from the chassis. The rear pair stays in
        # the art: it never turns on its own.
        chassis = strip.copy()
        for x0, x1, y0, y1 in (left_box, right_box):
            for i in range(slices):
                chassis[y0:y1, i * cell + x0:i * cell + x1, :] = 0
        Image.fromarray(chassis).save(HERE / f'{name}_chassis.png')
        print(f'{name}_chassis: rear tyres kept')


if __name__ == '__main__':
    main()
