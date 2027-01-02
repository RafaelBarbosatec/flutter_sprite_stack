"""Nina, the valley cartographer. Forward is the top of each cross section."""
from math import sin, cos, pi
from PIL import Image, ImageDraw

size, height, frames = 29, 36, 9
sheet = Image.new('RGBA', (size * height, size * frames))
ink, leather, gold = '#312033', '#8a422b', '#ffc356'
navy, teal, light = '#20364d', '#167176', '#42b6a1'
scarf, skin = '#eb382f', '#f8af73'

for frame in range(frames):
    angle = (frame - 1) * pi / 4
    stride = sin(angle) if frame else 0
    for z in range(height):
        d = ImageDraw.Draw(sheet)
        def shape(x, y, w, h, color, oval=False):
            u, v = z*size+14+round(x), frame*size+14+round(y)
            fn = d.ellipse if oval else d.rectangle
            fn((u-w, v-h, u+w, v+h), fill=color)

        # Boots, bent knees, sleeves and opposite arm swing.
        for side in [-1, 1]:
            lift = round(max(0, side*cos(angle))*2) if frame else 0
            leg = side * stride * 5 * max(0, 1-z/14)
            if lift <= z < 13:
                boot = z-lift < 5
                shape(side*2, leg-int(boot), 1, 3 if boot else 2,
                      ink if z == lift else leather if boot else navy)
                if z-lift == 4:
                    shape(side*2, leg, 1, 2, '#c87238')
            if 11 <= z <= 21:
                shape(side*5, -side*stride*(21-z)*.43, 1, 2,
                      skin if z < 14 else gold if z == 14 else teal)
        if 11 <= z <= 22:
            shape(0,0,4,3,navy if z < 13 else light if z == 13 else teal)
            for side in [-1, 1]:
                shape(side*3,0,0,3,leather)
            if z in [15,18,21]:
                shape(0,-3,0,0,gold)
        # Leather satchel, brass clasps and rolled map.
        if 12 <= z <= 20:
            shape(0,4,4,2,ink)
            shape(0,5,3,1,'#dc7932' if z < 18 else '#ffac40')
            for side in [-1,1]:
                shape(2*side,5,0,1,gold if z == 16 else leather)
        if z in (20,21):
            shape(0,5,5,1,'#ffebb0')
            for x in [-3,3]:
                shape(x,5,0,1,leather)
        if 22 <= z <= 24:
            shape(0,0,5,4,scarf if z != 23 else '#ff6b38',True)
        if 16 <= z <= 23:
            shape(5+stride,6+(23-z)*.5,1,1,scarf)
        # Hair, ears, cheek highlights and face.
        if 24 <= z <= 31:
            shape(0,0,6,5,ink,True)
            shape(0,-2,4,3,skin)
            for side in [-1,1]:
                shape(side*5,0,1,1,skin if z<28 else ink)
                if z in [27,28]:
                    shape(side*2,-5,0,0,ink)
                shape(side*4,3,1,1,'#64332b')
            if z==26:
                shape(0,-6,0,0,'#ce6342')
        # Honey felt hat with a navy ribbon and a little red feather.
        if z>=30:
            r=[9,9,6,6,6,5][z-30]
            shape(0,-1,r,r-1,[leather,gold,navy,navy,'#ed9334',gold][z-30],True)
            if z>=32:
                shape(6,1+(z-32),1,1,scarf)
sheet.save('assets/nina.png')
