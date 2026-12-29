"""Timber stations, bluff fences and coastal ground cover."""
from math import ceil, cos, sin, hypot, pi, tau
from random import Random
from mesh import *


def house(m, x, y, z, w, d, h, turn, wall=BOARD, roof=SHINGLE, floors=1):
    def p(u,v,t):
        return x+u*cos(turn)-v*sin(turn),y+u*sin(turn)+v*cos(turn),z+t

    def box(mat,u,v,t,a,b,c,**kw):
        m.box(mat,*p(u,v,t),a,b,c,turn=turn,**kw)

    box(STONE,0,0,-4,w+.26,d+.26,4.36,solid=True)
    box(wall,0,0,.35,w,d,h-.35,solid=True)
    peak = min(3.4,d*.31)
    for side in (-1,1):
        u,v = side*w/2,side*d/2
        m.face(wall,p(u,-d/2,h),p(u,d/2,h),p(u,0,h+peak))
        span = w/2+.4
        corners = [p(-span,0,h+peak+.12),p(span,0,h+peak+.12),
                   p(span,v+side*.45,h-.07),p(-span,v+side*.45,h-.07)]
        m.face(roof,*(corners[::-1] if side>0 else corners))
        if not m.detail:
            for i in range(-2,3):
                box(WINDOW,i*w*.178,v,1.47,1.18,.15,h*.51)
            for i in (-1,1):
                box(WINDOW,u,i*d*.22,1.45,.16,1.31,h*.52)
            continue
        box(WHITE,0,v+side*.25,h-.21,w+.8,.27,.24)
        for end in (-1,1):
            m.rod(WHITE,p(u+side*.4,(d/2+.45)*end,h-.13),p(u+side*.4,0,h+peak+.11),.19)
            box(WHITE,u,v*end,.35,.26,.26,h-.35)
            for k in range(floors):
                a,t = end*d*.26,1.16+k*3
                box(GLASS,u,a,t,.13,1.26,1.68)
                if m.near:
                    box(WHITE,u,a,t+.81,.19,1.44,.08)
                    box(WHITE,u,a,t,.19,.08,1.68)
                    box(WHITE,u,a,t-.1,.33,1.55,.14)
                    for sign in (-1,1):
                        box(PINE,u,a+sign*.79,t,.19,.22,1.71)
        box(WINDOW,u,0,h+.22,.16,1.05,1.06)
        for k in range(5):
            box(PINE,u,0,h+.23+k*.22,.19,1.08,.12)
        count = int(w/3) | 1
        for i in range(count):
            a = (i+.5)*w/count-w/2
            for k in range(floors):
                if i==count//2 and k==0:
                    box(PINE,a,v,.35,1.28,.22,2.59)
                    box(GLASS,a,v,1.66,.89,.24,.87)
                    box(BRASS,a+.47,v,1.4,.12,.31,.08)
                    box(SODIUM,a+1.03,v,2.48,.19,.31,.28)
                    box(CONCRETE,a,v+side*.53,0,1.9,1.04,.39)
                    box(WHITE,a,v+side*.55,2.98,2.08,1.2,.2)
                    continue
                bottom = 1.26+k*3
                box(GLASS if i%2 else WINDOW,a,v,bottom,1.21,.14,1.61)
                if m.near:
                    box(WHITE,a,v,bottom+.75,1.38,.19,.085)
                    box(WHITE,a,v,bottom,.06,.21,1.61)
                    box(WHITE,a,v,bottom-.12,1.48,.31,.13)
                    for sign in (-1,1):
                        box(PINE,a+.76*sign,v,bottom,.24,.15,1.6)
    box(BRICK,w*.32,.62,h+.1,.77,.83,peak+.96)
    box(PLASTER,w*.32,.62,h+peak+.97,.9,.99,.15)


def fence(m,ground,points,mat=WHITE):
    if not m.detail:
        return
    last = None
    for (x,y),(u,v) in zip(points,points[1:]):
        n = ceil(hypot(u-x,v-y)/(2.36 if m.near else 4.75))
        for i in range(0 if last is None else 1,n+1):
            a,b = x+(u-x)*i/n,y+(v-y)*i/n
            z = ground(a,b)
            m.box(mat,a,b,z-.47,.155,.155,1.66)
            if last:
                for h in ((.48,1.02) if m.near else (1.02,)):
                    m.rod(mat,(a,b,z+h),(*last[:2],last[2]+h),.135)
            last = (a,b,z)


def iceplant(m,ground):
    # Follow each wrinkle in the bluff and leave the paved paths clear.
    # Small offset rosettes sit above the interlocking mats.
    rng = Random(1872)
    d = 2 if m.near else 3 if m.detail else 5
    vertices = {}
    def p(x,y):
        if (x,y) not in vertices:
            u,v = x+rng.uniform(-.26,.26)*d,y+rng.uniform(-.26,.26)*d
            vertices[x,y] = u,v,ground(u,v)+rng.uniform(.11,.39)
        return vertices[x,y]

    for x in range(-65,87,d):
        for y in range(-32,136,d):
            corners = [p(x,y),p(x+d,y),p(x+d,y+d),p(x,y+d)]
            h = [c[2] for c in corners]
            if min(h)<-6.8 or max(h)-min(h)>d*.78:
                continue
            shade = sin(x*.33+y*.12)+sin(x*.45-y*.35)+sin(y*.31)+cos(x*.19-y*.21)
            if (abs(x-.70*y+33)<3 and y>14) or (25<x<36 and y>61):
                continue
            if (x*x+y*y<55 or (abs(x+.52*y)<2 and y>0 and y<37)
                or (y>95 and x<30 and y<120-.5*x) or shade< -1.75):
                continue
            mat = RUSSET if shade>2.3 else SUCCULENT if shade>.35 else LEAF if shade>-.55 else MOSS
            m.face(mat,*corners)
            if not m.near or rng.random()>.22:
                continue
            x0,y0,z0 = corners[0]
            r = rng.uniform(.26,.76)
            m.profile(rng.choice([LEAF,MOSS,PINE,SUCCULENT]),x0,y0,
                      [(z0-.72,r*.58),(z0,r),(z0+r*.28,r*.23)],5,turn=x)
            if rng.random()<.52:
                for i in range(3):
                    a = tau*i/3
                    m.profile(PINK if shade<1 else POLLEN,x0+r*.31*cos(a),y0+r*.31*sin(a),
                              [(z0+r*.27,.04),(z0+r*.37,.12)],5)
