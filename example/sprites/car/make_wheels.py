"""Split the example F1 car into a wheel-less chassis and wheel stacks.

The car strip (`slices.png`, 15 slices of 38x72) has its four tyres painted
into the stack: each tyre is a drum of dark cross-sections in a corner of the
strip, 12 slices tall. The nose of the car points **down** the strip (the game
draws the stack facing down at yaw 0), so the pair at the bottom of a slice
(y 48..60, 8 px wide, 13 px long) is the front pair and the pair at the top
(y 9..22, 9 px wide, 14 px long) is the rear one.

This script:

  1. writes `f1_chassis.png` — the same strip with those four drums erased,
  2. writes `wheel_front.png` — one front tyre (8x13 cell, 12 slices),
  3. writes `wheel_rear.png`  — one rear tyre (9x14 cell, 12 slices),

so the demo can draw the wheels as children of a SpriteStackGroup and steer
them without repainting the body.

Run from anywhere:  python make_wheels.py
"""
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
SOURCE = HERE / 'slices.png'
SLICES = 15
WHEEL_SLICES = 12

# (x0, x1, y0, y1) of the LEFT wheel, x0/y0 inclusive and x1/y1 exclusive.
# Measured from the drum: the front tyre (bottom of the slice, the nose end) is
# 8 px wide and 13 px long at its widest, the rear one (top of the slice) 9 px
# wide and 14 px long. Both run slices 0..11.
FRONT_BOX = (3, 11, 48, 61)
REAR_BOX = (0, 9, 9, 23)


def mirror(box, cell_w):
    x0, x1, y0, y1 = box
    return (cell_w - x1, cell_w - x0, y0, y1)


def main():
    source = Image.open(SOURCE).convert('RGBA')
    strip = np.array(source)
    height = strip.shape[0]
    cell = strip.shape[1] // SLICES
    assert (cell, height) == (38, 72), (cell, height)

    chassis = strip.copy()

    for name, box in (('front', FRONT_BOX), ('rear', REAR_BOX)):
        x0, x1, y0, y1 = box
        crops = [
            strip[y0:y1, i * cell + x0:i * cell + x1, :]
            for i in range(WHEEL_SLICES)
        ]
        wheel = np.concatenate(crops, axis=1)

        # Drop red wing pixels that cross the tyre at wing height: they belong
        # to the bodywork, not to the wheel, and would spin with it.
        rgb = wheel[..., :3].astype(int)
        red = (wheel[..., 3] > 0) & (rgb[..., 0] > 120) & (rgb[..., 1] < 90)
        removed = int(red.sum())
        wheel[red] = 0
        Image.fromarray(wheel).save(HERE / f'wheel_{name}.png')
        print(f'wheel_{name}: {x1 - x0}x{y1 - y0} cell, {WHEEL_SLICES} slices, '
              f'red wing pixels dropped: {removed}')

    # Erase every wheel from every slice of the chassis, on both sides.
    for box in (FRONT_BOX, REAR_BOX):
        for x0, x1, y0, y1 in (box, mirror(box, cell)):
            for i in range(WHEEL_SLICES):
                chassis[y0:y1, i * cell + x0:i * cell + x1, :] = 0

    Image.fromarray(chassis).save(HERE / 'f1_chassis.png')
    print('wrote f1_chassis.png')


if __name__ == '__main__':
    main()
