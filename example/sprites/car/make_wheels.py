"""Split the example F1 car into a chassis and the two front wheel stacks.

The car strip (`slices.png`, 15 slices of 38x72) has all four tyres painted
into the stack: each tyre is a drum of dark cross-sections in a corner of the
strip, 12 slices tall. The nose of the car points **down** the strip (the game
draws the stack facing down at yaw 0), so the front pair is the lower one
(y 48..60, 8 px wide, 13 px long) and the rear pair the upper one (y 9..22,
9 px wide, 14 px long).

Only the front wheels are cut out: the rear ones never turn relative to the
body, so they stay painted in the chassis and cost nothing per frame. Each
front tyre carries a yellow band on its **outer** edge, so the left and right
wheels are two different crops, not a mirror of one.

This script:

  1. writes `f1_chassis.png` — the strip with the two front drums erased,
  2. writes `wheel_front_left.png` — the left front tyre (8x13, 12 slices),
  3. writes `wheel_front_right.png` — the right front tyre (8x13, 12 slices),

so the demo can draw the front wheels as children of a SpriteStackGroup and
steer them without repainting the body.

Run from anywhere:  python make_wheels.py
"""
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
SOURCE = HERE / 'slices.png'
SLICES = 15
WHEEL_SLICES = 12

# (x0, x1, y0, y1) of the LEFT front wheel, x0/y0 inclusive, x1/y1 exclusive.
# 8 px wide, 13 px long at its widest, running slices 0..11. The right one is
# the same box on the other side of the cell.
FRONT_BOX = (3, 11, 48, 61)
REAR_BOX = (0, 9, 9, 23)


def mirror(box, cell_w):
    x0, x1, y0, y1 = box
    return (cell_w - x1, cell_w - x0, y0, y1)


def wheel_crop(strip, box, cell, wheel_slices):
    """One wheel as a horizontal strip: [wheel_slices] slices, ground first."""
    x0, x1, y0, y1 = box
    crops = [
        strip[y0:y1, i * cell + x0:i * cell + x1, :]
        for i in range(wheel_slices)
    ]
    wheel = np.concatenate(crops, axis=1)

    # Drop red wing pixels that cross the tyre at wing height: they belong to
    # the bodywork, not to the wheel, and would spin with it.
    rgb = wheel[..., :3].astype(int)
    red = (wheel[..., 3] > 0) & (rgb[..., 0] > 120) & (rgb[..., 1] < 90)
    wheel[red] = 0
    return wheel, int(red.sum())


def main():
    source = Image.open(SOURCE).convert('RGBA')
    strip = np.array(source)
    height = strip.shape[0]
    cell = strip.shape[1] // SLICES
    assert (cell, height) == (38, 72), (cell, height)

    left_box = FRONT_BOX
    right_box = mirror(FRONT_BOX, cell)

    for name, box in (('left', left_box), ('right', right_box)):
        wheel, dropped = wheel_crop(strip, box, cell, WHEEL_SLICES)
        Image.fromarray(wheel).save(HERE / f'wheel_front_{name}.png')
        print(f'wheel_front_{name}: {box[1] - box[0]}x{box[3] - box[2]} cell, '
              f'{WHEEL_SLICES} slices, red wing pixels dropped: {dropped}')

    # Erase the two front wheels from the chassis. The rear pair stays in the
    # art: it never turns on its own.
    chassis = strip.copy()
    for x0, x1, y0, y1 in (left_box, right_box):
        for i in range(WHEEL_SLICES):
            chassis[y0:y1, i * cell + x0:i * cell + x1, :] = 0
    Image.fromarray(chassis).save(HERE / 'f1_chassis.png')
    print('wrote f1_chassis.png (rear tyres kept)')


if __name__ == '__main__':
    main()
