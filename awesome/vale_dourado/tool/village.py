"""Place objects in coordinates of the 768 x 512 opening view.
A map unit on the vertical axis corresponds to two units on the ground."""
import json
from math import sin,cos,pi,atan2,sqrt
from PIL import Image,ImageDraw,ImageColor
import numpy as np
from models import stacks,rng,pick,rand

props=[]
def add(id,x,y,s=1,a=0,z=0):
    props.append(dict(stack=id,position=[x-384,(256-y)*2,z],scale=round(s,3),yaw=round(pi+a,5),outline=False,shadow=z==0))

def row(id,x,y,u,v,n,s=1):
    for i in range(n):
        t=(i+.5)/n
        add(id,x+(u-x)*t,y+(v-y)*t,s,atan2((y-v)*2,u-x))

# Hillside, school and clock tower
add('academy',446,103,1.47)
add('clock',325,103,1.06)
add('cottage',264,105,.9,.15)
add('cottage',577,126,1.05,-.2)
add('viaduct',104,96,1.24,-.09,23)
add('falls',142,123,1.45,-.22)
for x in range(37,171,16):
    add('stone',x,97,rand(20,31)/10)
for x in [114,165]:
    for j in range(3): add('stone',x+j*4,114-j*7,1.6+j*.55)
# River walk and village square
add('cafe',394,163,1.37,.08)
for x,y in [(330,165),(456,167),(134,392),(546,396)]: add('parasol',x,y,1.05)
for x,y in [(315,166),(488,168),(315,202),(475,202),(222,377),(518,375),(655,373),(648,317),(345,327),(84,382)]:
    add('lamp',x,y,1.19)
for x,y in [(331,199),(445,201),(401,301),(370,363),(222,399),(555,410)]:
    add('bench',x,y,.94,-.09)
for x in [297,334,454,491]: add('wall',x,195)
add('sakura',285,172,1.24)
add('sakura',509,153,1.52)
add('bakery',149,355,1.45,.21)
for x,y,s,a in [(41,159,1.05,-.22),(70,215,1.15,.2),(36,273,1,-.38),(102,466,.74,.25),(751,208,.8,.3)]:
    add('cottage',x,y,s,a)
add('bridge',318,351,1.25,.13)
# Track and platform
track=atan2(2,1.38)
def rail(y): return 641+(385-y)*1.38
add('station',573,357,1.46,-.13)
for y in (347,311): add('train',rail(y),y,1.19,track,2)
add('platform',rail(316)-40,316,1.28,track)
add('signal',672,391,1.3,-.2)
for y in (287,318): add('bench',rail(y)-36,y,1,track)
for x,y in [(101,376),(197,376),(201,373),(355,183),(421,183),(312,184),(477,179),(533,383),(609,383),(629,370),(701,434),(229,344),(403,373),(299,374),(81,358),(59,246),(492,413)]:
    add('pot',x,y,1.3)
# Pasture, kitchen garden, woodland
for x,y,u,v,n in [(427,244,502,227,3),(502,227,565,249,3),(565,249,490,272,3),(490,272,427,244,3),(124,464,190,493,3),(190,493,281,469,3),(281,469,204,442,3),(576,461,680,433,4),(46,285,115,281,2)]:
    row('fence',x,y,u,v,n,1.04)
for x,y,a in [(462,246,-.2),(493,238,.4),(519,249,2),(487,258,3.4)]: add('sheep',x,y,1.29,a)
for i in range(6):
    for j in range(4): add('wheat',579+22*i+8*j,212-5*i+11*j,1,.16)
for x,y,s in [(30,112,2),(189,100,1.3),(234,148,1.41),(258,175,1.34),(85,188,1.23),(163,227,1.45),(243,220,1.32),(57,364,2.14),(124,301,1.11),(254,306,1.29),(371,289,1.19),(423,236,1.5),(539,208,1.22),(659,185,1.32),(721,238,1.4),(606,267,1.21),(459,370,1.34),(305,469,1.39),(472,452,1.3),(710,500,1.48),(16,485,1.73),(753,394,1.54)]:
    add(pick(['maple','oak']),x,y,s)
for x,y in [(8,126),(56,97),(211,124),(262,111),(350,96),(536,109),(625,152),(640,160),(748,187),(574,265),(675,486),(660,488),(20,417),(277,291),(94,136),(115,146),(531,226),(249,104),(11,221)]:
    add('fir',x,y,rng.uniform(1,1.65))
def river(y):
    return 140+.76*(y-110)+17*sin(y/29)+8*sin(y/12)
for y in range(127,542,9):
    if abs(y-350)<16: continue
    for side in [-1,1]:
        if rng.random()<.71: add('stone',river(y)+side*rand(21,34),y,rng.uniform(.48,1.11))
for x,y in [(94,110),(191,143),(114,235),(170,277),(257,197),(395,255),(522,187),(522,299),(461,401),(256,433),(540,497),(50,438),(132,243),(292,401),(232,330),(108,318),(719,343),(5,305),(69,498),(13,189),(742,262),(470,489),(250,499),(512,453),(664,216),(620,201),(201,257),(222,124),(28,398),(7,362),(717,414),(621,488)]:
    for i in range(2): add(pick(['oak','maple']),x+16*i,y+rand(-5,5),rng.uniform(.48,.85))
    if x%2: add('pot',x-9,y+8,1.4)

# Keep a clear corridor along the tracks.
props=[p for p in props if p['stack'] in ('train','platform','station') or
       abs(p['position'][0]+384-rail(256-p['position'][1]*.5))>24]
for i in range(6):
    for j in range(4):
        add('oak' if j<3 else 'pot',155+i*14+j*8,465+i*4-j*4,.31 if j<3 else .73)
# The animated traveler is packed separately and shared across all views.
import traveler  # noqa: F401
plan=dict(canvas=dict(width=1152,height=768),camera=dict(yaw=0,pitch=pi/6,distance=300000,zoom=1.5),stacks=stacks,objects=props,atlas=dict(maxSide=4096,padding=1))
with open('assets/village.json','w') as out: json.dump(plan,out,indent=1)

# Hand-laid map, at two samples per world unit.
def rgb(c): return ImageColor.getrgb('#'+c)
def gradient(im,stops):
    d=ImageDraw.Draw(im)
    for (y,a),(v,b) in zip(stops,stops[1:]):
        for i in range(y,v):
            col=tuple(round(x+(w-x)*(i-y)/(v-y)) for x,w in zip(rgb(a),rgb(b)))
            d.line((0,i,im.width,i),fill=col)

sky=Image.new('RGB',(960,640))
gradient(sky,[(0,'cd91ac'),(48,'ffa778'),(110,'ffe089'),(164,'fff7b9'),(165,'ffb766'),(242,'58b9c4'),(640,'136080')])
sd=ImageDraw.Draw(sky)
for i in range(68):
    x,y=rand(0,960),rand(0,60)
    for j in range(19):
        w,h=rand(4,30),rand(2,10)
        a,b=x+rand(-42,42),y+rand(-7,7)
        sd.ellipse((a-w,b-h,a+w,b+h),fill='#'+pick(['ffd39a','ffb799','fba59b']))
sd.ellipse((834,27,882,75),fill='#fffcb6')
for j,c in enumerate(['937992','666789','484f76','345467']):
    for x in range(961):
        y=round(85+j*23+17*sin(x/53+2*j)+10*sin(x/23+j)+6*cos(x/11)+rand(-2,2))
        sd.line((x,y,x,164),fill='#'+c)
        for i in range(4):
            h=y+rand(1,26)
            sd.line((x,h,x+rand(0,5),h),fill='#'+['be8d92','947c91','6a7180','5c7868'][j])
for i in range(4200):
    x,y=rand(0,960),rand(165,640)
    sd.line((x,y,x+rand(2,22),y),fill='#'+(pick(['fff8aa','ffb663']) if abs(x-858)<rand(0,70) else pick(['7ad0d3','87dadd','368fa9'])))
sky.save('assets/sunset.png')

W,H=1760,1920
y,x=np.mgrid[0:H,0:W].astype('f')
x=x/2-56
y=y/4+66
noise=np.random.default_rng(35)
a=np.sin(x*.024+y*.097)+np.sin(x*.074-y*.041)+np.cos(x*.21+y*.28)+noise.normal(0,.54,x.shape)
img=Image.fromarray(np.array([rgb(c) for c in ['497237','608335','76952f','8ba536','9cb43c','bbbf46','d5ce51']],dtype='uint8')[np.clip((a*.86+3.45).astype(int),0,6)])
d=ImageDraw.Draw(img)
def xy(x,y): return round((x+56)*2),round((y-66)*4)
def dot(x,y,w,h,c):
    d.ellipse((*xy(x-w,y-h),*xy(x+w,y+h)),fill='#'+c)
def path(points,w,c):
    d.line([xy(*p) for p in points],fill='#'+c,width=round(w*2),joint='curve')
    for x,y in points: dot(x,y,w*.5,w*.25,c)

for i in range(9500):
    u,v=rand(-52,816),rand(80,545)
    dot(u,v,rand(1,3),.8,pick(['77932b','c6ce51','f3d958','677f2a']))
    if i%5==0:
        for j in range(4):
            dot(u+rand(-4,4),v+rand(-2,2),.9,.68,pick(['fffacb','ffd35c','ff9265']))
# Cobblestone plazas and winding footpaths
paths=[[(445,113),(448,151),(391,180),(383,197),(354,205),(295,211),(264,217),(247,230),(243,242),(251,255),(269,264),(313,274),(342,285),(351,298),(349,313),(332,338),(320,352),(249,367),(236,389),(208,404),(160,404),(80,421),(8,420)],[(321,350),(396,347),(421,355),(433,368),(438,394),(463,405),(544,405),(602,417),(617,441),(606,470),(627,520),(635,550)],[(113,399),(65,338),(87,296),(122,272),(119,218),(96,177),(44,168)],[(459,175),(545,153),(597,159),(635,182),(712,174)]]
for pts in paths:
    for width,c in [(28,'a47839'),(26,'efac54'),(22,'ffce72')]: path(pts,width,c)
    for (u,v),(p,q) in zip(pts,pts[1:]):
        for i in range(150):
            f=rng.random()
            dot(u+(p-u)*f+rand(-12,12),v+(q-v)*f+rand(-6,6),1.3,.54,pick(['ffda8c','ffc463','efa051']))
for u,v,r in [(154,382,89),(575,392,101),(394,167,89),(448,105,78),(73,251,50)]:
    dot(u,v,r,r*.47,'95664e')
    for j in range(-int(r/5),int(r/5)+1):
        span=int(r*sqrt(max(0,1-(j*5/r)**2)))
        for k in range(-span,span,10):
            dot(u+k,v+j*2.3,5.5,2.43,pick(['d89e71','eab481','eabe91','e7b58c','f6c893']))
# Garden
dot(207,463,62,20,'a16134')
for i in range(6):
    for j in range(6):
        u,v=155+i*14+j*8,462+i*4-j*4
        dot(u,v,7,3.5,'643423')
        dot(u,v,6,3,'426521')
        dot(u+1,v-1,4,2,'a5bb2f' if j<4 else 'eb4821')
# Warm stone along the station platform.
path([(rail(277)-40,277),(rail(367)-40,367)],35,'846153')
path([(rail(277)-40,277),(rail(367)-40,367)],32,'ecb981')
for v in range(277,368,5):
    path([(rail(v)-52,v-4),(rail(v)-28,v+4)],1,'af7e65')
# Rails, ties and platform edging. Coordinates and carriages share one alignment.
trackPts=[(rail(250),250),(rail(540),540)]
for w,c in [(47,'765151'),(43,'b28d7a')]: path(trackPts,w,c)
for i in range(900):
    v=rand(250,540)
    dot(rail(v)+rand(-23,23),v,2,1,pick(['574553','877177','e3b992']))
for v in range(249,545,4):
    u=rail(v)
    path([(u-13,v-4.48),(u+13,v+4.48)],4,'553037')
    path([(u-13,v-4.48),(u+13,v+4.48)],2,'a65c38')
for off in [-11,11]:
    for k,c in [(4,'352739'),(2,'faf0cc')]:
        path([(u+off,v) for u,v in trackPts],k,c)
# Stream with shoals, whitewater and scattered reflections
course=[(river(i),i) for i in range(65,554,2)]
for w,c in [(53,'636038'),(49,'957253'),(45,'1d5358'),(40,'087786'),(32,'079aa7'),(24,'20bfbd')]: path(course,w,c)
for i in range(2700):
    v=rand(70,549)
    u=river(v)+rand(-18,18)
    path([(u,v),(u+rand(1,7),v)],rng.choice([.5,1,1.5]),pick(['90efe0','d9fff4','137892','2ce0d5','007d97']))
# Long contact shadows in the grass.
shade=Image.new('RGBA',img.size)
d=ImageDraw.Draw(shade)
for item in props:
    name=item['stack']
    if name not in ['oak','fir','maple','sakura','lamp','cottage','station','cafe','bakery']: continue
    u,v,_=item['position']
    u+=384
    v=256-v/2
    r=stacks[name]['sliceWidth']*.43*item['scale']
    dot(u-8,v+2,r,r*.42,'30253658')
img=Image.alpha_composite(img.convert('RGBA'),shade)
island=(abs((x-384)/431)**6+abs((y-307)/236)**8+np.sin(x/23)*.024+np.cos(y/6)*.027)<1
img.putalpha(Image.fromarray(island.astype('uint8')*255))
img.save('assets/valley.png')
