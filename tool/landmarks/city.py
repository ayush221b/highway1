"""The bay seen looking east from the span."""
import json
import math
from random import Random
import numpy as np
from mathutils import Vector
from mathutils.geometry import tessellate_polygon
from terrain import Ground
from grove import cypress
from math import pi, cos, sin, tau
from pathlib import Path
from mesh import *


def california_street(m,x,y,z,w,d,h,a,building):
    # The survey IDs keep these roof profiles attached to their plots.
    if building=='201006.0000769':
        # 555 California, folded red granite bays and a tiered roof.
        for i in range(4):
            m.box(CLAY,x,y,z+i*58,w*.87,d*.86,58,turn=a,solid=True)
        for i in range(4):
            m.box(SHINGLE,x,y,z+232+i*3.4,w*(.87-i*.12),d*(.86-i*.09),3.5,turn=a)
        for i in range(-5,6):
            for s in (-1,1):
                u,v = s*w*.434,i*d*.076
                m.box(BRICK,x+u*cos(a)-v*sin(a),y+u*sin(a)+v*cos(a),z,2.1,2.1,232,turn=a)
                u,v = i*w*.076,s*d*.43
                m.box(BRICK,x+u*cos(a)-v*sin(a),y+u*sin(a)+v*cos(a),z,2.1,2.1,232,turn=a)
        return True
    if building=='201006.0000518':
        # 345 California's hotel floors turn towards the diagonal street.
        m.box(CHARCOAL,x,y,z-6,w,d,h-47,turn=a,solid=True)
        m.box(SILVER,x,y,z+h-53,37,37,41,turn=a+pi/4)
        for side in [-1,1]:
            u,v = x+side*21*cos(a),y+side*21*sin(a)
            m.box(SILVER,u,v,z+h-56,21,23,56,turn=a+pi/4)
            m.box(IVORY,u,v,z+h,21,23,4,turn=a+pi/4,taper=.5)
            m.rod(ALUMINIUM,(u,v,z+h),(u,v,z+h+18),.84)
            m.box(BEACON,u,v,z+h+18,.95,.95,1)
        return True
    if building=='201006.0000392':
        # 101 California, a faceted cylinder set back from the podium.
        m.box(STONE,x,y,z-6,w,d,17,turn=a,solid=True)
        m.profile([SILVER,STEEL,SILVER,SLATE],x,y,
                  [(z,28),(z+67,28),(z+124,28),(z+h-5,28),(z+h,23)],
                  24 if m.detail else 14,solid=True)
        return True
    return False


def skyline(m):
    # The edge of each block follows its longest surveyed wall. Group short
    # attached houses at screen scale, retaining the measured uphill steps.
    size = 43 if m.near else 54 if m.detail else 68
    patches = {}
    for row in np.load('.work/housing.npy'):
        patches.setdefault(tuple(row[:2]//size), []).append(row)
    rng = Random(1850)
    for patch in patches.values():
        x,y,z,w,d,h,a = max(patch,key=lambda b:min(35,b[3])*min(25,b[4]))
        if len(patch)>1:
            x,y,z = np.mean(patch,axis=0)[:3]
            w = max(w, min(len(patch)*14, size*.93))
            d = max(d, min(len(patch)*11, size*.78))
            h = sum(r[5] for r in patch)/len(patch)
        # Both terrain and roof heights are in metres above the bay.
        mat = rng.choice([OCHRE,PASTEL,STUCCO,JADE,PASTEL,STUCCO,LIMESTONE])
        m.box(mat,x,y,z-4,w,d,h+4,turn=a,solid=True)
        m.paint[-1] = rng.choice([TAR,MORTAR,ZINC,STONE,SHINGLE])
        if rng.random()<.142:
            r = rng.uniform(5,10)
            m.profile(rng.choice([PINE,CYPRESS,LEAF]),x+w*.46,y+d*.46,
                      [(z-5,3),(z+7,r),(z+9+r*.68,r*.48)],5,turn=a)
    finishes = [LIMESTONE,CHARCOAL,AQUA,CLAY,LIMESTONE,SILVER,STEEL,SKY]
    for i, (x,y,z,w,d,h,a,building) in enumerate(json.loads(Path('.work/roofs.json').read_text())):
        if h < (0 if m.near else 36 if m.detail else 45):
            continue
        if california_street(m,x,y,z,w,d,h,a,building):
            continue
        mat = finishes[i%8]
        if h>145 and i%3:
            m.box(mat,x,y,z-6,w,d,h*.66+6,turn=a,solid=True)
            w *= .86
            d *= .83
            z += h*.66
            h *= .34
        courses = max(1,round(h/76))
        for j in range(courses):
            sink = 10 if j==0 else 0
            m.box(mat,x,y,z+j*h/courses-sink,w,d,h/courses+sink,turn=a,solid=j==0)
            m.paint[-1] = ZINC
        if h > 84 or m.near:
            roof = min(7,h*.05)
            m.box(STONE if i%2 else SLATE,x,y,z+h-.5,w*.63,d*.67,roof,turn=a)
            if m.detail:
                m.box(ALUMINIUM,x,y,z+h-1,w+.7,d+.7,1.2,turn=a)
            if h>155:
                m.box(BEACON,x,y,z+h+roof-.6,1.4,1.4,1)


def pyramid(m):
    # Continuous quartz aggregate piers and narrow strips of recessed glass.
    for i in range(3):
        w = 51-13.77*i
        m.box(QUARTZ,0,0,17+64*i,w,w,64,taper=(w-13.77)/w,solid=True)
    m.box(WHITE,0,0,209,9.69,9.69,51,taper=.04)
    for s in (-1,1):
        m.box(CHALK,s*12,0,116,7,14,96)
        m.box(SLATE,s*12,0,212,6,12,2)
        for i in range(-2,3):
            m.rod(CREAM,(i*10,s*24,0),((i+1)*10,s*24,17),2)
            m.rod(CREAM,(s*24,i*10,0),(s*24,(i-1)*10,17),2)
    for i in range(1,48,1 if m.near else 2 if m.detail else 4):
        edge = 51.22-i*.86
        m.box(SLATE,0,0,17+i*4,edge,edge,1.08,taper=1-.23/edge)
    m.box(BEACON,0,0,260,1,1,1.5)


def salesforce(m):
    n = 32 if m.near else 22 if m.detail else 16
    sections = [(0,34),(95,33),(185,30),(259,26),(276,25),
                (298,23),(316,20),(323,17.8),(326,15.5)]
    m.profile([STEEL,AQUA,AQUA,SKY,CYAN,CYAN,ALUMINIUM,IVORY],0,0,sections,n,solid=True)
    # The last floors are an open louvred screen with a rounded lip.
    for (z,r),(h,q) in zip(sections,sections[1:]):
        for k in range(0,h-z,4 if m.near else 6 if m.detail or z>=276 else 9):
            w = r+(q-r)*k/(h-z)+.48
            mat = ALUMINIUM if z<276 else LIGHT if k%3==0 else WHITE
            m.profile(mat,0,0,[(z+k,w),(z+k+.86,w)],n)
    m.box(BEACON,0,0,326,1,1,1.2)


def coit(m):
    hill = Ground('coit')
    step = 4 if m.near else 8 if m.detail else 12
    def p(x,y):
        return x,y,hill(x,y)-87-max(0,(x*x+y*y)**.5-85)*.41
    for x in range(-120,120,step):
        for y in range(-120,120,step):
            m.face(MOSS,p(x,y),p(x+step,y),p(x+step,y+step),p(x,y+step))
    rng = Random(1933)
    for i in range(140 if m.near else 85 if m.detail else 64):
        a,r = rng.uniform(0,tau),rng.uniform(25,92)
        x,y = r*cos(a)*.78,r*sin(a)
        z = p(x,y)[2]
        h = rng.uniform(5,13)
        cypress(m,x,y,z,h)
    n = 24 if m.near else 12
    m.profile(IVORY, 0, 0, [(-9, 12), (5, 12), (8, 7), (51, 5.6), (53, 6.54)], n, solid=True)
    m.profile(GLASS, 0, 0, [(53, 5.3), (61, 5.3)], n)
    for i in range(12):
        a = i*tau/12
        m.box(CREAM, 5.95*cos(a), 5.95*sin(a), 53, 1.2, .97, 8, turn=a)
        if m.detail:
            m.rod(PLASTER, (7*cos(a), 7*sin(a), 7), (5.6*cos(a), 5.6*sin(a), 52), .74)
    m.profile([IVORY, CREAM], 0, 0, [(60, 6.6), (62, 6.6), (64, 6)], n)


def alcatraz(m):
    ground = Ground('alcatraz')
    stride = 1 if m.near else 2
    rng = Random(1963)

    def vertex(i,j):
        return ground.x+i*ground.step,ground.y+j*ground.step,float(ground.a[j,i])

    # USGS cliff grades clipped against the mapped waterline. Do not bridge
    # the indentations around the docks or the gap at Little Alcatraz.
    for j in range(0,ground.a.shape[0]-stride,stride):
        for i in range(0,ground.a.shape[1]-stride,stride):
            p = [vertex(i,j),vertex(i+stride,j),vertex(i+stride,j+stride),vertex(i,j+stride)]
            lo,hi = min(k[2] for k in p),max(k[2] for k in p)
            if hi<=0:
                continue
            x,y,z = p[0]
            if lo<0 or hi-lo>stride*1.8:
                mat = SCHIST if hi<4 else rng.choice([SHALE,STONE,SHALE,SIENNA])
            elif hi-lo>stride*.75:
                mat = LICHEN if sin(x*.057)+cos(y*.1)>.4 else MOSS
            else:
                mat = STONE if z>37 or x+y>60 else GRASS
            m.face(mat,*p)
            if lo<0:
                m.solid(p,-3,hi)

    rings = json.loads(Path('.work/prison.json').read_text())
    def ring(way):
        p = rings[str(way)]
        if sum(p[i-1][0]*y-p[i-1][1]*x for i,(x,y) in enumerate(p))<0:
            p.reverse()
        return p

    # The cellhouse and industries are concave. Tessellate the roof rather
    # than filling it with a triangle fan across the re-entrant corners.
    for way,z,h,mat in [(24433389,11,14,CELLS),(24433395,14,10,HOTEL),
                        (24433437,38,13,CELLS),(24617219,8,15,STUCCO),
                        (27996721,14,11,SHINGLE),(27996723,14,9,CELLS),
                        (27996743,3,5,BOARD),(27996759,11,7,STONE),
                        (27996775,15,5,PLASTER),(27996792,41,6,PLASTER),
                        (128245367,41,11,CELLS),(128245373,40,16,CELLS),
                        (769605624,11,7,CELLS),(1473736524,41,8,CELLS)]:
        p = ring(way)
        top = [Vector((x,y,z+h)) for x,y in p]
        m.skin(mat,[(x,y,z-6) for x,y in p],top,False,True)
        for a,b,c in tessellate_polygon([top]):
            m.face(MORTAR,*(top[i] if isinstance(i,int) else i for i in (a,b,c)))
        if h>=10:
            m.skin(IVORY,top,[(x,y,z+h+1.1) for x,y in p],False)
            for i,(x,y) in enumerate(p):
                u,v = p[i-1]
                length = math.hypot(u-x,v-y)
                for k in range(0,int(length),7 if m.detail else 14):
                    m.box(CREAM,x+(u-x)*k/length,y+(v-y)*k/length,z-.5,1.1,1.1,h+1)
    for k in [-12,0,12]:
        m.box(SLATE,4+k*.71,5+k*.71,56,61,3,1.1,turn=-pi/4)
        m.box(CHALK,4+k*.71,5+k*.71,57,62,4,.7,turn=-pi/4)
    for way,h in [(27996732,6),(27996789,5)]:
        p = ring(way)
        z = 8 if way==27996732 else 40
        for i,(x,y) in enumerate(p):
            u,v = p[i-1]
            m.box(STONE,(x+u)/2,(y+v)/2,z-3,math.hypot(u-x,v-y),.8,h+3,
                  turn=math.atan2(y-v,x-u),solid=True)
    for p,q in [((-105,72),(-84,95)),((-105,72),(-56,22)),((-84,95),(-42,53))]:
        x,y = p
        u,v = q
        m.box(STONE,(x+u)/2,(y+v)/2,23,math.hypot(u-x,v-y),1.1,19,
              turn=math.atan2(y-v,x-u),solid=True)

        for i in range(1,7):
            m.box(GRANITE,x+(u-x)*i/7,y+(v-y)*i/7,24,1.42,1.42,18)
        m.rod(IRON,(x,y,42),(u,v,42),.42)
    m.profile([IVORY,WHITE,BLACK,LENS,IRON],60,-37,
              [(36,3.6),(44,3.1),(62,2),(63,3),(66,2.2),(68,.1)],8,solid=True)
    for i in range(8):
        a = tau*i/8
        m.rod(BLACK,(60+2.78*cos(a),-37+2.78*sin(a),63),
              (60+2.17*cos(a),-37+2.17*sin(a),66),.21)
    m.profile([BRICK,IRON],-127,185,[(10,2.4),(42,1.5),(43,1.8)],10,solid=True)
    for i in range(6):
        a,b = i*tau/6,(i+1)*tau/6
        def leg(t,z):
            r = 8-.1*(z-26)
            return (-84+r*cos(t),108+r*sin(t),z)
        m.rod(IRON,leg(a,24),leg(a,49),1.02)
        for z in (31,40):
            m.rod(OXIDE,leg(a,z),leg(b,z+9),.49)
            m.rod(IRON,leg(b,z),leg(a,z+9),.49)
    m.profile([RUST,STONE,GRANITE],-84,108,[(47,3),(50,6.6),(58,6.6),(60,.1)],16)
    m.profile(IRON,-84,108,[(49.7,6.88),(50.21,6.88)],16)
    # Separate horizontal courses break up the white tank at bridge distance.
    for z in (53,57):
        m.profile(MORTAR,-84,108,[(z,6.67),(z+.24,6.67)],16)
    m.box(STONE,169,14,-3,63,15,6,turn=-.35,solid=True)
    for i in range(6):
        m.box(WOOD,149+9*i,25-3*i,-3,1.4,1.4,8)
    for x,y in [(-110,47),(19,-73),(127,-152),(104,55),(-138,152)]:
        z = ground(x,y)
        m.box(STONE,x,y,z-4,3,3,13,solid=True)
        m.box(GLASS,x,y,z+9,5,5,2)
        m.box(SHINGLE,x,y,z+11,6,6,1.5,taper=.14)
        m.box(SODIUM,x,y,z+8,1,1,1)
    if m.near:
        for i in range(15):
            m.box(IRON,118+i*4,45-i*1.5,2,.3,.3,2)
    # Eucalyptus and Monterey cypress in the sheltered slopes and gardens.
    for cx,cy in [(-99,13),(-56,-20),(-12,-61),(51,-94),(103,-95),
                  (94,-133),(-145,55),(-59,112),(7,77),(70,31)]:
        for j in range(15 if m.near else 12 if m.detail else 10):
            x,y = cx+rng.uniform(-26,26),cy+rng.uniform(-23,23)
            z = ground(x,y)
            if not 5<z<36:
                continue
            r = rng.uniform(3,8)
            cypress(m,x,y,z-1,r*1.85)


def bay(m):
    m.box(SLATE, 0, 0, 59, 31, 3120, 13)
    m.box(GRANITE, 0, 0, -3, 37, 67, 93, solid=True)
    for c in (-714, 714):
        for s in (-1, 1):
            t = c+s*352
            m.box(STONE, 0, t, -7, 47, 33, 27, solid=True)
            for x in (-16, 16):
                m.box(ALUMINIUM, x, t, 20, 5.8, 10, 140)
                m.box(BEACON, x, t, 160, 1.6, 2, 2)
            for z in range(23, 145, 22):
                for dx in (-16, 16):
                    m.rod(SLATE, (dx, t, z), (-dx, t, z+19), 1.72)
            m.box(SLATE, 0, t, 156, 33, 7, 4)
            for x in (-15, 15):
                last = (x, c, 77)
                steps = 40 if m.near else 24 if m.detail else 12
                for i in range(1, 2*steps+1):
                    k = i/steps
                    q = (x, c+s*352*k, 77+83*(k*k if k < 1 else (2-k)**2))
                    m.rod(ALUMINIUM, last, q, 1.48)
                    m.rod(IRON, (x, q[1], 71), q, .38)
                    last = q


def palace(m):
    n = 32 if m.near else 20 if m.detail else 12
    m.profile([SAND, GOLD, TILE, TILE, TILE, GOLD], 0, 0,
              [(29, 22), (33, 22.6), (34, 22), (40, 19), (45, 12), (47, 5), (48, 0)], n)
    for i in range(8):
        a = tau*i/8
        for k in (-.063, .063):
            x, y = 19*cos(a+k), 19*sin(a+k)
            m.profile([STONE, CREAM, SAND], x, y, [(0, 1.75), (5, 1.6), (27, 1.24),
                                                     (30, 1.87)], 8, solid=True)
        m.box(GOLD, 21*cos(a), 21*sin(a), 33, 2, 2, 4, turn=a, taper=.4)
    if m.detail:
        for s in (-1, 1):
            for i in range(11):
                a = s*(.51+i*.097)
                x, y = 86*cos(a)-88, 86*sin(a)
                m.box(CREAM, x, y, 0, 2, 2, 11, turn=a, solid=True)
                m.box(SAND, x, y, 11, 4, 8.6, 2, turn=a)
                if m.near:
                    m.box(GOLD, x, y, 13, 2, 4, 2.7, turn=a, taper=.8)


def sutro(m):
    def point(i, z):
        a = i*tau/3
        r = 14+abs(z-115)*.14
        return r*cos(a), r*sin(a), z
    levels = [0, 36, 73, 109, 147, 185, 222]
    for i in range(3):
        x, y, _ = point(i, 0)
        m.box(STONE, x, y, -6, 9, 9, 8, solid=True)
        for j, (a, b) in enumerate(zip(levels, levels[1:])):
            color = RED if j % 2 else WHITE
            p, q = point(i, a), point(i, b)
            m.rod(color, p, q, 3.9, 6, end=3.4)
            m.rod(RED, q, point(i+1, b), 2.3)
            for k in (i-1, i+1):
                m.rod(color, p, point(k, b), 1.13)
                if m.detail:
                    for t in range(4):
                        h = a+(b-a)*t/4
                        m.rod(color, point(i, h), point(k, h+(b-a)/4), .28)
            if j in (2, 4, 5):
                m.box(BEACON, q[0], q[1], b, 1.72, 1.72, 1.57)
            if m.near:
                for k in range(3):
                    m.box(WHITE, q[0]+2, q[1], b-6+2*k, 1, 1, 1.4)
        x, y, _ = point(i, 222)
        m.profile([RED, WHITE, RED, WHITE, RED, BEACON], x, y,
                  [(222, 2.2), (237, 1.8), (252, 1.64), (267, 1.4), (282, 1.23),
                   (297, .8), (298, 1)], 8)
        m.rod(IRON, (x, y, 250), point(i+1, 222), .33)
