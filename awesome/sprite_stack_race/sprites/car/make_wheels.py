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
CARS = {
    'f1': {
        'source': 'slices.png',
        'slices': 15,
        'cell': (38, 72),
        'front': (3, 11, 48, 61),
        'wheel_slices': 12,
    },
    'white': {
        'source': 'white_car.png',
        'slices': 18,
        'cell': (27, 44),
        'front': (0, 6, 31, 38),
        'wheel_slices': 2,
    },
    'blue': {
        'source': 'blue_car.png',
        'slices': 15,
        'cell': (24, 43),
        'front': (1, 6, 31, 35),
        'wheel_slices': 2,
    },
}


def mirror(box, cell_w):
    x0, x1, y0, y1 = box
    return (cell_w - x1, cell_w - x0, y0, y1)


def wheel_crop(strip, box, cell, wheel_slices):
    """One wheel as a horizontal strip: [wheel_slices] cells, bottom first."""
    x0, x1, y0, y1 = box
    crops = [
        strip[y0:y1, i * cell + x0:i * cell + x1, :]
        for i in range(wheel_slices)
    ]
    wheel = np.concatenate(crops, axis=1)

    # Drop bodywork pixels that cross the tyre (the wing tips are painted over
    # the wheel well): they would spin with the wheel if they stayed.
    rgb = wheel[..., :3].astype(int)
    red = (wheel[..., 3] > 0) & (rgb[..., 0] > 120) & (rgb[..., 1] < 90)
    wheel[red] = 0
    return wheel, int(red.sum())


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
            wheel, dropped = wheel_crop(strip, box, cell, slices)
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
