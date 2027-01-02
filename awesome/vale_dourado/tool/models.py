"""Author solid horizontal cuts, from the foundations to the ridge."""
from PIL import Image, ImageDraw
from math import sqrt, sin, cos, pi
from random import Random

rng = Random(301)
pick = rng.choice
rand = rng.randint
stacks = {}
ink, wood, amber, cream = '472333','88432a','ffad34','fff0bf'
slate = ['252338','394057','515877','727b93','a1a5ad']
tile = ['602633','983329','c44b29','e56634','ff9c51']

def color(c):
    return '#'+c if isinstance(c,str) else c

def shape(fn,x,y,r,s,c):
    fn((round(cx+x-r),round(cy+y-s),round(cx+x+r),round(cy+y+s)),fill=color(c))

def box(*args): shape(draw.rectangle,*args)
def oval(*args): shape(draw.ellipse,*args)

def model(name,w,h,n,paint):
    global draw,cx,cy
    strip = Image.new('RGBA',(w*n,h))
    for z in range(n):
        cut = Image.new('RGBA',(w,h))
        draw,cx,cy = ImageDraw.Draw(cut),w//2,h//2
        paint(z)
        assert cut.getbbox(),(name,z)
        strip.paste(cut,(w*z,0))
    strip.save('assets/'+name+'.png')
    stacks[name] = dict(slices=n,sliceWidth=w,sliceHeight=h)

def house(name,roof,accent,plaster='ffdb9a',shop=True):
    def cut(z):
        if z<34:
            box(0,0,31,22,ink if z in (0,4,30,33) else 'ba7858')
            box(0,0,29,22,'ad7255' if z<5 else plaster)
            box(0,0,31,20,'93503d' if z<5 else 'd68c60')
            box(0,0,29,19,plaster)
            for side in (-1,1):
                for x in (-29,29):
                    box(x,side*21,1,1,wood)
                for y in (-10,8):
                    if 7<=z<=24:
                        box(side*29,y,3,6,ink)
                        if 9<=z<=22:
                            box(side*29,y,3,4,amber if z!=16 else wood)
                            box(side*29,y,3,0,wood)
                for x,r in [(-17,7),(-2,6),(17,6)]:
                    door = x==17
                    if (1 if door else 6)<=z<=25:
                        box(x,20*side,r+1,3,ink)
                        box(x,20*side,r,3,'aa5429')
                        if z<24 and z> (10 if door else 7):
                            box(x,20*side,r-1,3,wood if z==16 else ('ffda63' if z<19 else 'ff9626'))
                            box(x,20*side,0,3,ink)
                            if not door and z in (11,12): box(x,20*side,r,3,wood)
                        if z==9 and door: box(x-4,23*side,1,1,cream)
                    if z in (5,6) and not door: box(x,23*side,r+1,1,wood)
            if shop and 22<=z<=30:
                b=34-max(0,z-24)*2
                for i in range(11):
                    box(i*5-25,b-1,2,2,ink if z==22 else (accent if i%2==0 else cream))
                for x in (-27,27): box(x,24,1,2,wood)
        if 34<=z<=56:
            r=34-(z-34)*1.48
            box(0,0,r+2,26,roof[0])
            box(0,0,r+1,25,roof[1 if z==34 else 2])
            for side in [1,-1]:
                for y in range(-25,26):
                    a=(y+(z//3%2)*3)%7
                    c=roof[1 if a==0 else (4 if z%3==0 else 2+(side>0))]
                    box(side*(r+.5),y,1,0,c)
            box(0,0,max(1,r-3),26,plaster)
            for side in (-1,1):
                box(side*(r-2),0,1,26,wood)
                if 35<=z<=38:
                    box(0,27*side,10,3,wood if z<37 else '38702c')
                    if z==38:
                        for i in range(-9,10,3): box(i,28*side,1,3,'ffefd4')
            if 39<=z<=50:
                for side in (1,-1):
                    w=8-max(0,z-46)
                    box(0,24*side,w,2,ink)
                    if 40<=z<=48:
                        box(0,24*side,w-2,2,amber if z!=44 else wood)
                        box(0,24*side,0,2,wood)
        if z>=56: box(0,0,2,27,roof[1 if z==56 else 4])
        if 35<=z<=54:
            box(-17,-12,3+(z in (52,53)),3,ink if z in (51,54) else 'ffce91')
    model(name,79,75,59,cut)

def tower(z):
    r=13 if z<58 else max(1,int(16-(z-58)*.68))
    if z<58:
        box(0,0,r,r,'9b5138')
        box(0,1,11,r,'efae71')
        if z in [0,3,34,36,55,57]: box(0,0,14,14,cream)
        for s in (-1,1):
            for a in (-5,5):
                if 40<z<53:
                    box(a,13*s,2,2,ink)
                    box(13*s,a,2,2,ink)
            if 11<z<27:
                w=round(sqrt(64-(z-19)**2))
                box(0,13*s,w,2,ink)
                box(13*s,0,2,w,ink)
                if w>1:
                    box(0,13*s,w-1,2,cream)
                    box(13*s,0,2,w-1,cream)
                if z>=19: box(0,13*s,0,2,ink)
                if z==19: box(2,13*s,2,2,ink)
    else:
        box(0,0,r,r,'162737')
        box(0,0,r-1,r,'26615c')
        box(0,0,r,r-1,'428676')
        if z>79: oval(0,0,1,1,amber)
    
def hall(z):
    if z<42:
        box(0,0,49,17,'974737')
        box(0,0,47,18,'ba623c')
        if z in (0,4,25,38,41): box(0,0,50,19,'ffce8c')
        for x in range(-43,44,12):
            for s in [-1,1]:
                a=(z-5)%21
                if a<14:
                    w=4-max(0,a-11)
                    box(x,18*s,w,1,cream)
                    box(x,18*s,w-1,1,ink)
                    box(x,18*s,0,1,amber)
    else:
        r=19-(z-42)*1.25
        box(0,0,51,r,slate[2 if z%3 else 1])
        for x in range(-50,51,8): box(x,0,0,r,slate[4])
    box(0,0,15,23,'ac4f33')
    for x in (-16,16):
        box(x,0,2,24,cream if z%16==0 else '783933')
    for s in [-1,1]:
        if z<=19 or 24<z<49:
            w=10-max(0,z-43)
            box(0,23*s,w+1,1,cream)
            box(0,23*s,w,1,ink)
            for x in range(-w+1,w,4): box(x,23*s,0,1,'ffd282')
    if z>=50:
        box(0,0,19,25,slate[1])
        box(0,0,(56-z)*3,25,cream)
        box(0,0,max(0,(56-z)*3-4),25,'ad5533')
    
def carriage(z):
    if z<5:
        box(0,0,31,5,ink)
        for x in [-24,-17,17,24]: box(x,0,3,8,'262234')
    elif z<25:
        box(0,0,32,10,'591f2b')
        box(0,0,31,11,'bc3026')
        box(0,0,32,9,'e74c26')
        if z in (8,12,22,24): box(0,0,32,11,'ffcc75')
        if 13<=z<=21:
            for x in range(-25,26,10):
                box(x,0,4,11,cream)
                if 14<=z<=20:
                    box(x,0,3,11,ink)
                    box(x,0,2,11,'ffbd4e' if z<19 else '89434a')
            for y in [-5,5]:
                box(0,y,32,4,cream)
                if 13<z<21:
                    box(0,y,32,3,ink)
                    box(0,y,32,2,'ffad38' if z<=17 else '813942')
        for x in (-32,32):
            if z in [9,10,11]:
                for y in (-7,7): box(x,y,1,1,'fff593')
    else:
        r=12-(z-25)**2//3
        box(0,0,32,r,slate[1 if z==25 else 3])
        for x in range(-29,30,8): box(x,0,0,r,slate[4])
        box(0,0,21,4,'e5c7ae')

def crown(name,palette,pine=False):
    # Individual clumps, shaded by radius and by height within each sphere.
    clumps=[]
    for i in range(56):
        a=i*2.4
        t=rng.random()
        d=(1-t if pine else sqrt(1-t)) * rng.uniform(6,17)
        clumps.append((d*cos(a),d*sin(a),15+t*(35 if pine else 21),rng.uniform(4,8)*(1-t*.45 if pine else 1)))
    def cut(z):
        if z<31:
            oval(0,0,3 if z<5 else 2,2,'482635')
            box(1,0,0,2,'985035')
            if z>6:
                for a in [1,3,5]:
                    r=(z-6)*.7
                    oval(r*cos(a),r*sin(a),1,2,'613126')
        for x,y,h,r in clumps:
            if abs(z-h)>=r: continue
            w=sqrt(r*r-(z-h)**2)
            light=(z-h)/r*.8+(x-y)*.025+(h-25)*.04
            k=max(0,min(4,int(2+light*1.7)))
            oval(x,y,w,w,palette[k])
            for j in range(int(w*2)):
                a=rng.random()*6.28
                oval(x+w*cos(a),y+w*sin(a),rand(0,1),1,palette[min(5,max(0,k+pick([-1,0,1,2])))])
    model(name,53,53,int(max(h+r for x,y,h,r in clumps))+1,cut)

def bridge(z):
    for x in range(-35,36):
        rise=round(7*(1-(x/35)**2))
        k=z-rise
        if 0<=k<=4: box(x,0,0,17,wood if x%5==0 or k<3 else 'ed9b4b')
        for s in [-1,1]:
            if 12<=k<=14 or k==8: box(x,s*16,0,1,'ffb558' if k==14 else wood)
            if x%17==0 and 0<=k<=16: box(x,s*16,1,1,cream if k==16 else ink)

def details():
    def stone(z):
        r=10-(z/4)**2
        oval(0,0,r,r*.85,'564253')
        oval(1,-1,r*.87,r*.76,'8d7880' if z<6 else 'bc9c91')
        oval(3,-2,r*.52,r*.42,'f6cdb2')
    model('stone',25,23,12,stone)
    def lamp(z):
        oval(0,0,2 if z<5 else 1,1,ink)
        if z in (5,23,31): box(0,0,3,3,ink)
        if 23<z<31:
            box(0,0,2,2,'ffe975')
            for x in [-2,2]:
                for y in [-2,2]: box(x,y,0,0,ink)
        if z==33: box(0,0,1,1,amber)
    model('lamp',9,9,34,lamp)
    def fence(z):
        for x in (-14,0,14):
            box(x,0,1,1,wood if z<10 else 'ffcf82')
        if z in (3,4,8,9): box(0,0,14,0,wood if z%2 else 'ef9d53')
    model('fence',33,5,11,fence)
    def sheep(z):
        for x in (-4,4):
            for y in [-2,2]: box(x,y,1,1,ink)
        if z>2:
            oval(0,0,6,4,'e1ae88' if z<6 else 'fff6d6')
            box(5,0,2,3,'6d3b31')
            if z==7: box(6,0,1,3,cream)
    model('sheep',17,11,10,sheep)
    def pot(z):
        oval(0,0,4,4,wood if z<4 else '285133')
        if z>=4:
            for i in range(13):
                x=cos(i*2.4)*5
                y=sin(i*2.4)*5
                if z<=6+i%4: oval(x,y,2,2,pick(['779624','397132']))
                if z==6+i%4: oval(x,y,1,1,pick(['ff6483','fff4c7','ef4569']))
    model('pot',17,17,10,pot)
    def umbrella(z):
        oval(0,0,1,1,wood)
        if z in (7,8): oval(0,0,8,8,'ef9036')
        if z>=18:
            r=14-(z-18)*2
            oval(0,0,r,r,cream)
            for a in range(0,360,90):
                draw.pieslice((cx-r,cy-r,cx+r,cy+r),a,a+44,fill='#ff934c')
    model('parasol',31,31,25,umbrella)

house('bakery',tile,'db4039')
house('cafe',tile,'187566','ffdf9f')
house('station',slate,'386591')
house('cottage',tile,'ffffff','fadaae',False)
model('clock',37,37,84,tower)
model('academy',107,53,56,hall)
model('train',69,27,31,carriage)
model('bridge',75,39,24,bridge)
crown('oak',['18382d','235731','4a7526','78a326','b1c930','f7e15b'])
crown('maple',['133337','19503f','286333','508d32','87af34','d0d848'])
crown('sakura',['70293e','b63456','db5472','fa8191','ffabb1','ffe5cc'])
crown('fir',['142735','143636','164537','216049','31805a','69a862'],True)
details()

def viaduct(z):
    for x in range(-52,53):
        dx=x%26-13
        if abs(dx)>9 or z>=14+sqrt(max(0,100-dx*dx)):
            box(x,0,0,7,'715965' if z%5==0 or (x+z//5%2*5)%10==0 else 'c19580')
            if z>=27: box(x,0,0,8,'f6d6a1')
model('viaduct',109,19,29,viaduct)

def fall(z):
    for x in range(-15,16):
        y=round(3*sin(x))
        box(x,y,0,4,pick(['b3fafa','fcfff5']) if z<4 or x%7==0 else pick(['26acc1','5edadd','259ab5']))
model('falls',35,19,33,fall)

def wall(z):
    box(0,0,17,4,'87625a' if z%5==0 else 'd3ad90')
    for x in range(-16+(z//5%2)*5,18,10): box(x,0,0,4,'8a6a6a')
    if z>=10: box(0,0,17,5,'ffe4ba')
model('wall',39,13,12,wall)

def wheat(z):
    for i in range(45):
        x,y=(i*7)%23-11,(i*19)%21-10
        if z<=6+i%4: box(x,y,1,1,('f68c26' if z<5 else 'ffce47') if z<6+i%4 else 'fff192')
model('wheat',27,25,10,wheat)

def bench(z):
    for x in [-9,9]: box(x,0 if z<6 else -4,1,3 if z<5 else 1,ink)
    if z in (5,6): box(0,0,11,4,'df8842')
    if z>=6: box(0,-4,11,1,wood if z%3==0 else 'ee994e')
model('bench',25,13,13,bench)

def shelter(z):
    for x in ((-34,0,34) if z<26 else ()):
        for y in (-8,8):
            box(x,y,1 if z<20 else 1+(z-20)*.54,1,ink)
            if z<4: box(x,y,2,2,'cf9672')
    if 25<=z<=27: box(0,0,37,10,wood)
    if z>=28:
        w=16-(z-28)*1.9
        box(0,0,38,w,slate[1 if z==28 else 2])
        for x in range(-37,38,8): box(x,0,0,w,slate[4])
model('platform',81,37,36,shelter)

def signal(z):
    box(0,0,2 if z<7 else 1,2,ink)
    if z<5: box(0,0,3,3,'d6bba2')
    if 25<=z<=28:
        box(7,0,10,1,'ca2e23')
        box(10,0,2,1,cream)
    if 29<=z<=33: box(0,0,2,2,'ffb541')
model('signal',39,11,34,signal)
