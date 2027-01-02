"""Pixel-art head-on view of the valley railway."""
from PIL import Image, ImageDraw

icon=Image.new('RGB',(48,48),'#282137')
d=ImageDraw.Draw(icon)
d.ellipse((3,3,44,44),fill='#ffcc74')
def rect(a,b,c,e,col):
    d.rectangle((a,b,c,e),fill='#'+col)
rect(5,33,42,39,'282137')
rect(17,6,30,9,'282137')
rect(12,9,35,40,'282137')
rect(9,12,38,36,'282137')
rect(12,13,35,34,'c6392b')
rect(13,11,34,13,'edd7ab')
rect(11,15,36,26,'ffebbb')
for x in [13,25]:
    rect(x,16,x+9,24,'40253a')
    rect(x+2,18,x+7,22,'ffa238')
    rect(x+2,20,x+4,22,'ffda62')
    rect(x+1,29,x+4,32,'ffe58f')
rect(19,34,28,37,'ffc46d')
for name,n in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    icon.resize((n,n),Image.Resampling.NEAREST).save('android/app/src/main/res/mipmap-'+name+'/ic_launcher.png')
for n in (192,512):
    for prefix in ('Icon-','Icon-maskable-'):
        icon.resize((n,n),Image.Resampling.NEAREST).save(f'web/icons/{prefix}{n}.png')
icon.save('web/favicon.png')
