"""Light stations, working harbours and the beach front."""
from math import cos, sin, pi, tau, sqrt, dist
import csv
import random
from station import house, fence, iceplant
from terrain import Ground
from mesh import *


def cottage(m, x, y, z, w, d, h, wall=BOARD, roof=TILE):
    b = m.box
    b(wall, x, y, z-1.5, w, d, h+1.5, solid=True)
    m.skin(roof, [(x+a*(w/2+.32), y+b*(d/2+.4), z+h)
                  for a,b in [(-1,-1),(1,-1),(1,1),(-1,1)]],
           [(x+a*w*.43, y, z+h+.28*d) for a in (-1,1,1,-1)])
    if m.detail:
        b(BRICK, x-w*.35, y+1, z+h, .79, .87, d*.32)
        for j in range(max(2, int(w/3))):
            for side in (-1, 1):
                b(WINDOW if j % 3 else GLASS, x-w*.43+2.78*j, y+side*d/2, z+1.2,
                  1.12, .14, 1.37)
        if m.near:
            b(NAVY, x, y-d/2-.1, z, 1.4, .24, 2.5)
            b(WHITE, x, y-d/2-.55, z+2.5, 2.3, 1.24, .16)


def lantern(m, x, y, z, size=1):
    n = 16 if m.near else 10
    m.profile([IRON, BLACK, LENS, IRON, BLACK], x, y,
              [(z+a*size, r*size) for a,r in [(0, 2.5), (.48, 2.6), (1.1, 1.65),
                                              (3.1, 1.65), (3.36, 1.98), (4.61, .05)]], n)
    if m.detail:
        for i in range(n):
            a, b = tau*i/n, tau*(i+1)/n
            for r, hi in [(1.67, 3.14), (2.51, 1.49)]:
                u, v = x+r*cos(a)*size, y+r*sin(a)*size
                m.rod(BLACK, (u, v, z), (u, v, z+hi*size), .098)
                if r > 2:
                    m.rod(BLACK, (u, v, z+hi*size),
                          (x+r*cos(b)*size, y+r*sin(b)*size, z+hi*size), .097)


def pigeon(m):
    n = 28 if m.near else 16 if m.detail else 9
    m.profile([STONE, CHALK, WHITE, IVORY, WHITE], 0, 0,
              [(-2, 5.1), (1, 4.93), (3, 4.36), (27, 2.31), (29.9, 2.92),
               (30.45, 2.95)], n, solid=True)
    lantern(m, 0, 0, 30.45)
    for i in range(4):
        z = 5+i*6
        m.box(IRON, 0, (4.64-.083*z)*(-1)**i, z, .92, .84, 1.8)
    if m.detail:
        m.profile([IVORY,IRON],0,0,[(28.7,2.94),(29.1,3.01),(29.24,3.09)],n)
        for i in range(16):
            a = tau*i/16
            m.rod(IVORY,(2.24*cos(a),2.24*sin(a),26.58),
                  (2.96*cos(a),2.96*sin(a),29.1),.31)
        m.box(IRON,1.06,4.62,.33,1.47,.38,3.3,turn=-.24)
        for k in range(3):
            m.box(STONE,1.24,5+k*.34,-.36,2.38-.12*k,.55,.85-.15*k,turn=-.24)
        m.rod(BLACK,(0,0,34.86),(0,0,36.23),.15)
    terrain = Ground('pigeon')
    base = terrain(0,0)
    def ground(x,y):
        return terrain(x,y)-base

    for x,y,w,d,h,a,col,roof in [
            (2.9,11.5,6.8,6.4,3.6,.9,WHITE,IRON),
            (8.5,36.2,6.5,5,3.1,.93,BRICK,SHINGLE),
            (-24.6,-4.8,12.4,7.6,4,.91,BOARD,SHINGLE),
            (-43.8,-4,10.9,10.1,5.4,.88,CHALK,TILE),
            (-50,12,5.2,4.4,2.7,.89,BOARD,SHINGLE),
            (12,93,5,4,2.8,.9,BOARD,SHINGLE)]:
        house(m,x,y,ground(x,y),w,d,h,a,col,roof)
    for x,y in [(-35.5,20.7),(-20.1,39.7),(-6.7,59),(6.7,78.2)]:
        house(m,x,y,ground(x,y),16.5,10.4,3.92,.91,CREAM,SLATE)
    # Paired seaward horns on the gable of the fog signal building.
    for side in (-1,1):
        x,y = -47.3+side*.66,-8.2-side*.55
        z = ground(-44,-4)+5.58
        m.rod(BLACK,(x,y,z),(x-.94,y-1.1,z),.45,9,end=1.23,caps=True)
    fence(m,ground,[(-3,31),(8,23),(11,-3),(-5,-8),(-25,8),(-5,33),(-3,31)])
    fence(m,ground,[(8,23),(46,32),(61,53),(54,58)])
    fence(m,ground,[(-49,-4),(-56,2),(-58,11),(-46,17),(-44,29),(-49,42),
                    (-29,72),(-28,78),(-21,92),(-28,98),(-25,110)])
    fence(m,ground,[(35,115),(30,74),(47,61)])
    fence(m,ground,[(-47,-8),(-50,-12),(-43,-17),(-38,-20),(-30,-15),(-5,-8)])
    iceplant(m,ground)


def harbour(m, count, spacing, length):
    rng = random.Random(count)
    b, r = m.box, m.rod
    for j in range(count):
        x = (j-(count-1)/2)*spacing
        b(WOOD, x, 0, .5, 3.8, length, .7, solid=True)
        for side in (-1, 1):
            for i in range(length//13):
                if rng.random() < .23:
                    continue
                y = -length/2+8+i*13
                u, d = x+side*10, rng.uniform(9, 15)
                mat = rng.choice([WHITE, CHALK, WHITE, TEAL, NAVY, RED])
                b(mat, u, y, -.8, d, 4.37, 2.1, taper=1.12, solid=True)
                b(WHITE, u, y, 1.3, d*.46, 3.56, 1.71, taper=.87)
                if m.detail:
                    b(GLASS, u, y, 2.45, d*.45, 3.39, .51)
                    b(CREAM, u, y, 2.97, d*.52, 3.53, .22)
                h = rng.uniform(7, 19)
                r(ALUMINIUM, (u, y, 2), (u, y, h), .21)
                if i % 3 == 1:
                    b(SODIUM, u, y, h, .48, .48, .54)
                if m.near:
                    for k in (-1, 1):
                        r(IRON, (u, y, h-1), (u+k*.47*d, y, 1.45), .055)
                    b(WOOD, x+side*9, y-5, .61, 16, 1.68, .46)
    b(WOOD, 0, length/2, .49, (count-1)*spacing+8, 6, .8, solid=True)


def pillar(m):
    harbour(m, 7, 48, 143)
    for side in (-1, 1):
        m.rod(GRANITE, (side*196, 92, 1), (side*164, -138, 1), 5.2)
        m.rod(GRANITE, (side*164, -138, 1), (side*22, -158, 1), 5.2)
        m.box(BEACON if side==1 else LIGHT, side*22, -158, 1, 1.8, 1.8, 5)


def radar(m):
    n = 32 if m.near else 16 if m.detail else 9
    m.box(IVORY, 0, 0, -2, 13, 13, 10, solid=True)
    m.profile([SLATE, WHITE], 0, 0, [(8, 5), (14, 4), (19, 2)], n)
    # Inclined paraboloid and three feed struts.
    def dish(a, r):
        h = r*r/30
        return r*cos(a), -.8*h+.6*r*sin(a), 19+.6*h+.8*r*sin(a)
    for j in range(n):
        a, b = tau*j/n, tau*(j+1)/n
        for k in range(0, 12, 3):
            m.face(WHITE, dish(a,k), dish(a,k+3), dish(b,k+3), dish(b,k))
        if m.near:
            m.rod(ALUMINIUM, (0,0,18), dish(a,12), .21)
    for i in range(3):
        m.rod(SLATE, dish(tau*i/3, 11.7), (0,-6,23.5), .27)
    m.profile(WHITE, 29, 15, [(-4, 8), (9, 8), (12, 9), (17, 7.7), (20, 4), (21, 0)], n,
              solid=True)
    m.box(PLASTER, -24, 12, -3, 23, 14, 9, solid=True)


def dipper(m):
    # Surveyed plan. Smooth height changes between lift, drops and turnarounds.
    with open('tool/landmarks/track.csv') as f:
        route = [(float(p['east']), float(p['north'])) for p in csv.DictReader(f)]
    route.append(route[0])
    steps = [0]
    for p, q in zip(route, route[1:]):
        steps.append(steps[-1]+dist(p, q))
    controls = [(0, 3), (.112, 21.34), (.163, 4), (.21, 16), (.26, 5), (.32, 14),
                (.36, 3.6), (.433, 13.2), (.53, 4), (.61, 10), (.67, 3), (.72, 9),
                (.76, 3), (.84, 8.5), (.94, 3), (1, 3)]
    n = 345 if m.near else 202 if m.detail else 99
    last = None
    for i in range(n+1):
        t = i/n
        u = t*steps[-1]
        j = next(j for j,s in enumerate(steps[1:]) if s >= u)
        d = (u-steps[j])/(steps[j+1]-steps[j])
        x, y = (a+(b-a)*d for a,b in zip(route[j], route[j+1]))
        a,h,b,k = next((a,h,b,k) for (a,h),(b,k) in zip(controls, controls[1:]) if b>=t)
        z = h+(k-h)*(.5-.5*cos(pi*(t-a)/(b-a)))
        if last:
            m.rod(RED, last, (x,y,z), 1.24)
            m.rod(WHITE, (x,y,-1), (x,y,z), .31 if m.detail else .63)
            if m.detail:
                m.rod(WHITE, (last[0],last[1],1), (x,y,z), .24)
                m.rod(WHITE, (x,y+2,-1), (x,y+1,z), .27)
                m.rod(WHITE, (x,y-1,z-1), (x,y+2,z-1), .28)
                if m.near:
                    m.rod(RED, (last[0],last[1]+1,last[2]+1), (x,y+1,z+1), .18)
                    m.box(IRON, x,y,z,.12,.18,1.1)
                if i % 4 == 0:
                    m.box(SODIUM, x,y,z+.6,.5,.5,.5)
        last = x,y,z
    m.box(MAROON, -35,-8,-2,42,12,5, turn=.19, solid=True)
    m.solid([(-93,-32),(92,5),(92,39),(-93,-9)], -1, 2)


def wharf(m):
    m.box(WOOD,0,0,4.4,30,824,1.2, solid=True)
    for i in range(-400,410,10 if m.near else 20 if m.detail else 40):
        for x in (-13,13):
            m.rod(CEDAR,(x,i,-4),(x,i,5),.7)
            if m.detail:
                m.rod(WOOD,(x,i,4),(x,i+9,-1),.39)
        if i % 40 == 0:
            m.box(IRON, 12,i,5.5,.23,.23,6)
            m.box(SODIUM,12,i,11.5,.7,.7,1)
    for i in range(11):
        cottage(m, -8, -352+42*i,5.6,15,28,4.4,[CYAN,CREAM,IVORY][i%3],SLATE)


def boardwalk(m):
    m.box(CEDAR,0,0,-2,235,34,2.6,solid=True)
    for i in range(-7,8):
        x = 15*i
        color = (CORAL,TEAL,RED,YELLOW)[i%4]
        m.box(PLASTER,x,0,0,14.94,27,6+i%3,solid=True)
        m.box(color,x,0,6+i%3,15,28,.81)
        for side in (-1,1):
            m.box(GLASS,x,side*13.5,1,13,.31,3.8)
            m.box(color,x,side*14,4.8,14,2.8,1)
            if m.detail:
                for j in range(6):
                    m.box(WHITE,x-6+j*2.2,side*14.1,4.77,1.1,2.83,1.08)
                    m.box(SODIUM,x-6+j*2.2,side*15.6,4.63,.35,.35,.36)
    for x in (-92,-64):
        m.profile([SAND,RED,IVORY,GOLD],x,1,[(3,8),(14,7),(19,5.5),(22,2),(25,0)],12)
    if m.near:
        for i in range(-5,6):
            x = i*19
            m.rod(CEDAR,(x,-16,0),(x+1,-16,12),.55)
            for j in range(7):
                m.rod(LEAF,(x+1,-16,12),(x+1+3*cos(j),-16+3*sin(j),11.2+j%3),
                      1.3, end=.06)


def stacks(m):
    for y in (-21.35,21.35):
        m.profile([GRANITE,STONE,CONCRETE,IRON],0,y,
                  [(-3,8.4),(5,8),(83,6.1),(148,4.6),(150,4.6)],
                  28 if m.near else 16 if m.detail else 9, solid=True)
        for z in [75,146]:
            r = 8-z*.023
            if m.detail:
                m.profile(IRON,0,y,[(z,r+.87),(z+.63,r+.87)],16)
            for i in range(4):
                m.box(BEACON, r*cos(i*pi/2),y+r*sin(i*pi/2),z+.6,.84,.84,1.08)
        if m.near:
            m.rod(SLATE,(7.9,y,0),(4.6,y,149),.68)
        m.box(GRID,38,y,-3,45,39,39,solid=True)
        m.box(SLATE,38,y,36,46,40,2.3)
        m.rod(ALUMINIUM,(21,y,21),(0,y,16),7,10)
    m.box(STONE,72,0,-2,25,128,18,solid=True)


def moss(m):
    harbour(m, 4, 47, 182)
    for i in range(4):
        cottage(m, 99, i*41-63,1,23,32,6,BOARD,SLATE)
