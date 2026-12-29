"""Big Sur, San Simeon and the smaller roadside details."""
from math import pi, tau, sin, cos
from random import Random
from station import house, fence
from terrain import Ground
from grove import cypress
from mesh import *
from coast import lantern, cottage


def sur(m):
    # The light is on a low shelf west of the ridge carrying the dwellings.
    # A coarser copy of the rock only shows through the far 64 m terrain.
    terrain = Ground('sur')
    step = 4 if m.near else 8 if m.detail else 12
    for x in range(-78,324,step):
        for y in range(-240,112,step):
            corners = [(x+u,y+v,terrain(x+u,y+v)-2.1)
                       for u,v in [(0,0),(step,0),(step,step),(0,step)]]
            h = [p[2] for p in corners]
            if max(h)<0 or (min(h)<5 and x>215):
                continue
            m.face(SCHIST if max(h)-min(h)>step*.72 else MOSS,*corners)
    house(m,2,-.8,73.5,22.8,8.4,5.3,2.4,STONE,SHINGLE)
    house(m,-5,-4.1,73,10.8,7.9,4.9,.83,STONE,SHINGLE)
    n = 24 if m.near else 16 if m.detail else 10
    m.profile([SHALE,STONE,IVORY,IRON],0,0,
              [(64,3.44),(75,3.41),(80,3.19),(80.6,3.42),(81,3.46)],n,solid=True)
    lantern(m,0,0,81,.94)
    for i in range(7):
        a,b = i*tau/7,(i+1)*tau/7
        m.rod(BLACK,(3.31*cos(a),3.31*sin(a),81),(3.31*cos(a),3.31*sin(a),82),.09)
        m.rod(BLACK,(3.31*cos(a),3.31*sin(a),82),(3.31*cos(b),3.31*sin(b),82),.09)
    for x,y,w,d,h,a,wall in [
            (45,-37,6.1,4.7,3.3,-.55,BOARD),
            (161.7,-86.6,11.3,7.1,4.1,-.84,BOARD),
            (181,-99,11.8,7.6,4.3,-.64,STONE),
            (222,-116,6,4.2,3.7,-.73,BOARD),
            (228,-104,4,3.4,3,-.8,STONE),
            (242,-125,7.2,5.9,3.4,-.82,BOARD),
            (244,-140,17.6,12.6,7.65,-.81,BOARD),
            (257,-154,12,7.3,4.2,-.79,BOARD),
            (275,-165,15,10.5,6.9,-.76,STONE)]:
        house(m,x,y,terrain(x,y)+.25,w,d,h,a,wall,TILE,2 if h>6 else 1)
    fence(m,terrain,[(20,-12),(25,-18),(42,-23),(65,-35),(114,-51)])
    fence(m,terrain,[(112,-44),(127,-52),(144,-61),(190,-92),(217,-90),(237,-106)])
    fence(m,terrain,[(172,-96),(190,-110),(204,-116),(271,-181)])
    fence(m,terrain,[(-14,-1),(-3,12),(6,6),(18,-8)])
    for x,y,r in [(211,-103,3.7),(204,-107,2.7)]:
        z = terrain(x,y)
        m.profile([GRANITE,IRON,SHALE],x,y,[(z-4,r),(z+3,r),(z+3.4,r+.14),(z+4,.1)],12,solid=True)
    if m.detail:
        for i in range(3):
            a = i*tau/3
            m.rod(IRON,(218+5*cos(a),-94+5*sin(a),103),(218,-94,121),.13)
        m.rod(IRON,(218,-94,99),(218,-94,122),.28)
        m.box(BEACON,218,-94,122,.52,.52,.74)


def mcway(m):
    terrain = Ground('mcway')
    rng = Random(1983)
    step = 1 if m.near else 2 if m.detail else 4
    # Ease from the measured sand into the frothy water over a sloping
    # apron. The two ends bury themselves in the actual headlands.
    def tide(x):
        return -15+.57*x-.004*x*x+sin(.28*x)*.84+cos(.63*x)*.36

    def beach(x,y):
        edge = tide(x)
        # The foreshore has already been smoothed into the 2 m coastal
        # grid. Keep the fine sand just above that old berm as it slopes.
        z = min(1.87, (y-edge)*.24+.17)
        return z+max(0,(y-16)*.09)+.04*sin(x*.5+y*.7)

    # Build parallel contours so the wet sand traces the waterline without
    # a serrated boundary. Both colours share the same vertices at the join.
    for x in range(-74,45,step):
        last = None
        for offset in [-3,0,3.7,7.2,*range(10,118,step*2)]:
            edge = []
            for u in [x,x+step]:
                v = tide(u)+offset
                edge.append((u,v,beach(u,v)))
            if last and min(p[2] for p in edge)<5:
                m.face(DUNE if offset>3.7 else SAND,*last,*edge[::-1])
            last = edge

    # A single folded cliff face turns into the channel bed. Shared edges
    # avoid the stair-steps made by neighbouring rock columns.
    previous = None
    for x in range(-34,20,step):
        lip = 26.14 + sin(x*.35)*1.28 + sin(x*.76)*.48 - .023*x*x
        front = 8.85+.016*x*x+sin(x*.44)*.84
        cross = []
        count = 25 if m.near else 14 if m.detail else 9
        for j in range(count+1):
            t = j/count
            u = x+rng.uniform(-.36,.36)*step
            if t<.74:
                v = front+1.35+sin(t*6)*1.22-.83*t*t
                h = lip*(t/.74)-.22
            else:
                v = front-.72+75*(t-.74)
                h = lip+(t-.74)*13.4
                if abs(x)>14:
                    h = min(h,terrain(u,v)+1.65)
            v += sin(x*.95+t*5)*.45+rng.uniform(-.48,.48)
            h += .29*sin(.61*x+t*14)+rng.uniform(-.54,.54)
            if t<.68:
                v -= 2.7*(1-t/.68)
            cross.append((u,v,h))
            if j and t>.73 and m.detail and abs(x)>1.55 and rng.random()<.39:
                cypress(m,u,v,h-.45,rng.uniform(.96,2.7),shrub=True)
        if previous:
            for j,(p,q) in enumerate(zip(cross,cross[1:])):
                t = j/count
                shade = sin(.31*x+t*9)+sin(x*.74+t*8)+rng.uniform(-.25,.25)
                mat = (WET if t<.2 or (abs(x)<2 and t<.75) else
                       MOSS if t>=.72 and shade<.3 else LICHEN if t>=.72 else
                       BASALT if shade<-.97 else SCHIST if shade<1.54 else ROCK)
                m.face(mat,previous[j],p,q)
                m.face(mat,previous[j],q,previous[j+1])
        previous = cross
    m.solid([(-22,19),(0,10),(14,13),(18,26),(-27,28)],0,23)
    # Split the jet into fine strands that accelerate under gravity and
    # disintegrate near the pool. The lip is just over 80 feet above it.
    count = 19 if m.near else 10 if m.detail else 5
    for j in range(count):
        x = .98*(j/(count-1)-.5)
        p = (x,13,27.1)
        bend = rng.uniform(-.96,.83)
        splash = rng.uniform(-1.2,1.1)
        for i in range(25):
            t = i/24
            q = (x+.21*sin(7*t)+bend*t*t+rng.uniform(-.34,.34)*t*t,
                 8.13-9.9*t+splash*t,26.16-24.38*t*t)
            if t<.68 or rng.random()>.09:
                m.rod((FOAM,SPRAY,MIST,SPRAY,FOAM)[j%5],p,q,.093+.095*t*t,5)
            p=q
    for _ in range(count*4):
        x,y = rng.uniform(-2.4,2.4),rng.uniform(-3.4,-.7)
        m.profile(rng.choice([MIST,FOAM,SPRAY]),x,y,
                  [(1.51,.63),(1.94,.54),(rng.uniform(2,2.49),.15)],6)
        if m.near:
            m.rod(FOAM,(x*.6,y,1.69),(x,y,rng.uniform(2,3.34)),.082,end=.025)
    # Rockfall at the base and low wind-shaped trees near the rim.
    for i in range(120 if m.near else 64 if m.detail else 32):
        x,y = rng.uniform(-42,43),rng.uniform(-9,22)
        if abs(x)<6 or (x>12 and y<9):
            continue
        z = max(beach(x,y),terrain(x,y))
        if z>4.6:
            continue
        r = rng.uniform(.36,2.3)*(1.36 if y>6 else .72)
        mat = rng.choice([SCHIST,SHALE,BASALT,WET])
        bottom,top = [],[]
        for k in range(8):
            a = k*tau/8+x
            u,v = r*cos(a),r*.67*sin(a)
            bottom.append((x+u,y+v,z-r*.71))
            top.append((x+u*rng.uniform(.37,1.1),y+v*.76,z+r*rng.uniform(.14,.72)))
        m.skin(mat,bottom,top,solid=r>1.15)
    for i in range(148 if m.near else 78 if m.detail else 42):
        x,y = rng.uniform(-56,68),rng.uniform(15,85)
        z = terrain(x,y)
        if z<12 or (abs(x)<9 and y<33):
            continue
        r = rng.uniform(1.6,4.2)
        if max(abs(z-terrain(x+dx,y+dy)) for dx,dy in [(2,0),(0,2),(-2,0),(0,-2)])<2.4:
            cypress(m,x,y,z-.44,r*1.57)


def blancas(m):
    # The lantern and the top three levels were removed in 1949.
    m.profile([STONE,WHITE,CHALK,WHITE,IRON],0,0,
              [(-3,5.5),(1,5.1),(3,4.62),(19,3.11),(20.7,3.15),(21,3.4)],
              24 if m.near else 14 if m.detail else 8, solid=True)
    m.box(LENS,0,0,21,1.24,1.24,1.14)
    for i in range(3):
        m.box(BLACK,0,4.31-i*.56,4+i*6,1.13,.49,1.83)
    cottage(m,0,8,0,8,9,4,WHITE)
    cottage(m,-23,-10,0,16,10,5,PLASTER)
    if m.detail:
        for i in range(12):
            a = tau*i/12
            m.box(IRON,3.29*cos(a),3.29*sin(a),21,.11,.11,1.18)
            m.rod(IRON,(3.29*cos(a),3.29*sin(a),22.1),
                  (3.29*cos(a+tau/12),3.29*sin(a+tau/12),22.1),.08)


def seals(m):
    rng = Random(432)
    m.profile(SAND,0,0,[(-3,65),(-.8,61),(.55,53)],27,aspect=.34)
    for i in range(34):
        x,y = (i%9-4)*10+rng.uniform(-3,3),(i//9-1.5)*5+rng.uniform(-1,1)
        a = rng.random()*tau
        k = rng.uniform(.55,1.28)
        def p(u,v,h):
            return x+k*(u*cos(a)-v*sin(a)), y+k*(u*sin(a)+v*cos(a)), .53+h*k
        mat = [FUR,DARK,PUP,EARTH][i%4]
        m.solid([p(-1.6,-.4,0),p(1.4,-.4,0),p(1.4,.4,0),p(-1.6,.4,0)],.45,1.53)
        m.rod(mat,p(-1.7,0,.19),p(.72,0,.46),.42,9 if m.detail else 5,end=1.15,caps=True)
        m.rod(mat,p(.72,0,.46),p(1.4,0,.76 if i%3 else 1.14),1.1,8,end=.71,caps=True)
        if m.detail:
            for s in (-1,1):
                m.rod(mat,p(-1.55,0,.18),p(-2.1,.32*s,.09),.22,end=.31,caps=True)
                m.rod(mat,p(.18,s*.33,.27),p(-.35,.83*s,.09),.24,end=.09,caps=True)
        if m.near:
            h = 1.16 if i%3==0 else .8
            for side in (-1,1):
                m.rod(BLACK,p(1.41,.26*side,h),p(1.48,.29*side,h),.089,6,caps=True)
            m.rod(mat,p(1.27,0,h-.1),p(1.67,0,h-.12),.62,9,end=.32,caps=True)
        if m.near and i%3==0:
            m.rod(DARK,p(1.49,0,1.04),p(1.8,0,.73),.36,7,end=.25,caps=True)


def castle(m):
    # The main entrance faces the Pacific. Work in the axes of the mapped
    # west facade, with the long north and south wings running up the hill.
    terrain = Ground('castle')
    a = .29
    def xy(x,y):
        return x*cos(a)-y*sin(a),x*sin(a)+y*cos(a)

    def b(mat,x,y,z,w,d,h,**kw):
        m.box(mat,*xy(x,y),z,w,d,h,turn=a,**kw)

    b(STONE,-37,-6,-10,51,51,12,solid=True)
    b(PLASTER,-20,-5,-2,34,18,22,solid=True)
    b(TILE,-20,-5,20,35,19,4,taper=.64)
    for x,y,w,d,h in [(0,-4,12,64,16),(12.5,-34,37,12,13),(12,26,36,13,14),
                      (-18,-5,22,19,18),(-36,-5,11,18,19)]:
        b(WALL,x,y,-4,w,d,h+4,solid=True)
        b(CREAM,x,y,h-.5,w+.6,d+.6,1.2)
        b(TILE,x,y,h+.7,w+1,d+1,3.3,taper=.64)
        for side in [-1,1]:
            for i in range(1,int(w/3)):
                b(WINDOW,x-w/2+3*i,y+side*d/2,5,1.6,.18,4.5)
    # Recessed two-storey loggia and central rose window.
    for k in (-2,-1,0,1,2):
        b(DARK,-41.6,-5+k*2.3,3,.4,1.82,9)
        b(IVORY,-41.9,-4+k*2.3,2,.6,.52,11)
    b(PLASTER,-41.5,-5,12,1.2,13,8,taper=.76)
    for mat,x,r in [(GOLD,-42.25,5.8),(IRON,-42.55,4.4),(LIGHT,-42.8,1.5)]:
        m.rod(mat,(*xy(x,-5),16),(*xy(x+.5,-5),16),r,12,caps=True)
    for side in (-1,1):
        x,y = -35,-5+side*9.35
        b(IVORY,x,y,1,11,9.3,26,solid=True)
        for z in (8,17,25):
            b(CREAM,x,y,z,11.7,10.1,.89)
            b(STONE,x,y,z+1,11.38,9.7,.27)
        for i in range(3):
            b(GLASS,x-5.53,y+(i-1)*2.35,18,.2,1.12,5)
            b(WINDOW,x+(i-1)*2.66,y+side*4.69,18,1.4,.23,5)
        for level in (0,1):
            z = 27+level*7
            w = 9.7-level*2.2
            b(DARK,x,y,z,w*.72,w*.72,6.6)
            b(LIGHT,x-w*.37,y,z+.84,.28,1.48,3.88)
            b(GOLD,x,y,z-.55,w+.45,w+.45,.63)
            b(IVORY,x,y,z+6,w+.65,w+.65,.85)
            for u in (-1,1):
                for v in (-1,1):
                    xx,yy = x+u*w*.45,y+v*w*.45
                    b(CHALK,xx,yy,z,1.51,1.51,7.9)
                    b(WHITE,xx,yy,z+7.9,1.43,1.43,3.3,taper=.08)
                    if m.detail:
                        b(CREAM,xx,yy,z+4.9,2,2,.68)
                        b(GOLD,xx,yy,z+7.6,1.69,1.69,.44)
        m.profile([GOLD,TILE,BLUE,GOLD],*xy(x,y),[(40,3.7),(42,3.7),(44,3),(46,1),(47,.05)],12)
        b(GOLD,x,y,46,.32,.32,3.38)
        b(GOLD,x,y,48,.34,1.87,.35)

    # Guest houses on their separate terraces.
    for x,y,w,d,t in [(-88,-55,25,16,.99),(-84,6,24,18,.34),(-118,-25,26,18,1.58)]:
        z = terrain(x,y)-487
        m.box(STONE,x,y,z-12,w+8,d+8,13,turn=t,solid=True)
        house(m,x,y,z+.85,w,d,8.8,t,PLASTER,TILE,2)
        m.box(CREAM,x,y,z+4.6,w+2,d+2,.6,turn=t)
    rng = Random(1919)
    for j in range(140 if m.near else 97 if m.detail else 72):
        x,y = rng.uniform(-160,52),rng.uniform(-122,94)
        if -47<x<37 and -48<y<43:
            continue
        z = terrain(x,y)-487
        h = rng.uniform(8,20)
        if j%4==1:
            cypress(m,x,y,z-2,h*.87)
        elif j%4:
            r = rng.uniform(1.75,4)
            m.profile(CYPRESS if j%3 else PINE,x,y,[(z-3,r*.5),(z+h*.54,r),
                                                     (z+h*.84,r*.67),(z+h,0)],7)
        else:
            m.rod(CEDAR,(x,y,z-4),(x+.54,y,z+h),.81,6,end=.52)
            for k in range(11 if m.near else 7):
                t = k*2.4
                u,v = cos(t),sin(t)
                tip = (x+4.5*u,y+4.5*v,z+h-1.7+k%4)
                mid = (x+2.9*u,y+2.9*v,z+h+1.4+k%4*.42)
                base = (x+.54,y,z+h)
                for s in (-1,1):
                    edge = (mid[0]+s*v,mid[1]-s*u,mid[2]-.61)
                    m.face(LEAF if k%3 else PINE,base,mid,tip,edge)


def ranch(m):
    for s in (-1,1):
        x=s*5.8
        m.box(STONE,x,0,-1,1.45,1.46,5,solid=True)
        m.box(IVORY,x,0,4,1.72,1.74,.35)
        m.box(TILE,x,0,4.35,1.92,1.94,.62,taper=.14)
        m.box(SODIUM,x,-.8,3.14,.4,.35,.52)
        for i in range(8 if m.detail else 4):
            m.box(CEDAR,s*(7+i*2.5),0,-.6,.18,.18,2.18)
        for h in ((.53,.92,1.34) if m.near else (.75,1.34)):
            m.box(WOOD,15*s,0,h,19,.15,.17)
    m.box(WOOD,0,0,4.1,12,.47,.51)
    m.box(SIGN,0,-.3,4.46,6,.4,1.72)


def bunker(m):
    m.profile(ROCK,0,0,[(-12,15),(-3,9),(.15,6)],11,solid=True)
    m.box(CONCRETE,0,0,-1,10.2,7,3.31,solid=True)
    m.box(BLACK,0,0,2.31,9.76,6.75,.56)
    m.box(STONE,0,0,2.87,10.6,7.6,.57)
    m.box(CONCRETE,1,1,3.44,4.2,3.44,1.1)
    if m.detail:
        for x in (-4.8,0,4.8):
            m.box(STONE,x,0,2.31,.37,7,.58)
    if m.near:
        for x in (-3,2.7):
            m.box(IRON,x,3.49,.2,1.1,.21,1.91)


def montara(m):
    m.profile([WHITE,CHALK,BLACK],0,0,[(-2,2.55),(1,2.35),(6,1.74),(6.36,2.12)],
              22 if m.near else 12 if m.detail else 8,solid=True)
    lantern(m,0,0,6.36,.7)
    m.box(TEAL,0,2.12,0,1.1,.5,2.3)
    cottage(m,18,8,0,17,11,6.4,WHITE)
    cottage(m,26,-13,0,22,9,4,CREAM,SLATE)


def stubs(m):
    for i in range(-3,6):
        y = -i*24
        m.box(GRANITE,0,y,-6,4.86,4.88,13.5+.32*(i%3),taper=.68,solid=True)
        if m.detail:
            m.box(CONCRETE,0,y,7.13,5.86,4.22,1)
            for x in (-1.33,1.33):
                m.box(RUST,x,y,8,.48,.48,.9)
        if m.near:
            m.box(BLACK,0,y+2.08,3.7,1.82,.1,1.63)


def cement(m):
    for i in range(6):
        x,y = (i%3-1)*17,(i//3)*17
        m.profile([STONE,CONCRETE,ALUMINIUM],x,y,[(-5,8),(3,8),(37,8),(39,1)],
                  22 if m.near else 12 if m.detail else 7,solid=True)
    m.box(BOARD,0,9,39,53,6,6)
    m.box(RUST,-43,0,-5,30,78,25,solid=True)
    m.profile(CONCRETE,52,22,[(-4,5),(68,3.6)],12,solid=True)
    m.box(BEACON,52,22,68,1,1,1)
    m.rod(SLATE,(-43,-24,18),(0,8,42),4.2)
    if m.detail:
        m.rod(ALUMINIUM,(-43,31,19),(51,22,12),4.5,8)


def carmel(m):
    # The pavement and outer rails come from the road. These are below it.
    for y in range(-60,61,15):
        m.box(CONCRETE,0,y,-2.1,19,1.33,1.25)
        for x in (-6,0,6):
            m.profile(STONE,x,y,[(-12,.85),(-3,.81),(-2,1.15)],12 if m.near else 6,solid=True)
    if m.detail:
        for x in (-8,-4,0,4,8):
            m.box(GRANITE,x,0,-1.65,.71,126,1.12)
    if m.near:
        for x in (-8,8):
            for y in range(-56,57,8):
                m.box(WHITE,x,y,-1.4,.93,.68,.44)


def bixby(m):
    m.box(CONCRETE,0,0,-.4,.66,1.46,1.62,solid=True)
    m.box(BRASS,.33,0,.49,.09,1.18,.63)
    m.face(PLAQUE,(.38,-.55,.52),(.38,.55,.52),(.38,.55,1.09),(.38,-.55,1.09))
    if m.detail:
        m.box(STONE,0,0,1.22,.76,1.57,.12)
    if m.near:
        for y in (-.51,.51):
            for z in (.56,1.04):
                m.box(GOLD,.397,y,z,.037,.042,.042)


def nepenthe(m):
    cottage(m,3,7,0,37,17,5,WOOD,OXIDE)
    m.box(WOOD,0,-10,-.6,44,19,.74,solid=True)
    for i in range(-5,6):
        m.box(CEDAR,4*i,-19,-15,.43,.46,16.1,solid=True)
        if m.detail:
            m.box(CORAL,4*i,-16,.42,3.3,.89,.6)
        if m.near:
            m.profile(WOOD,4*i,-14,[(.14,.17),(1,.17),(1.1,1.05)],9)
    m.box(WOOD,0,-19,1.12,43,.41,.24)
    for x in (-14,-5,5,14):
        m.box(CEDAR,x,-9,0,.22,.21,3)
        m.profile([YELLOW,RED],x,-9,[(2.7,2.7),(3.27,1.7),(3.72,.09)],8)
        m.box(SODIUM,x,-8.97,2.49,.3,.3,.27)


def ragged(m):
    for i in range(4):
        x,y = -9-i*7,-40+24*i
        cottage(m,x,y,0,14,21,5,WOOD,IRON)
        if m.detail:
            m.box(CEDAR,x-7.5,y,2.6,2.3,21,.38)
            for j in range(4):
                m.box(WINDOW,x-7,y-8+5*j,3, .28,3.87,1.72)
    cottage(m,-30,40,0,37,14,7,PLASTER,TILE)
    m.box(CEDAR,8,0,0,.44,.44,4,solid=True)
    m.box(WOOD,8,0,3,1,4,1.23)
    if m.near:
        for i in range(6):
            m.profile(PINE,-39,i*11-24,[(-1,1.3),(3,3.34),(11,1.48),(13,0)],10)
