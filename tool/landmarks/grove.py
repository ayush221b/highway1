"""Windswept crowns in the island gardens, on the hills and above the cove."""
from math import sin, cos, tau
from random import Random
from mesh import CEDAR, CYPRESS, PINE, LEAF, MOSS, LICHEN


def crown(m,rng,x,y,z,r,h,mat,n):
    # Offset the high points from the branches. The silhouette is different
    # on every crown even when the individual leaves are too small to see.
    offset = rng.random()*tau
    ring = []
    for i in range(n):
        a = offset+tau*i/n
        d = r*rng.uniform(.6,1.25)
        ring.append((x+d*cos(a),y+d*sin(a),z+h*rng.uniform(-.28,.32)))
    peak = x+r*rng.uniform(-.52,.52),y+r*rng.uniform(-.47,.47),z+h
    for i,q in enumerate(ring):
        m.face(mat,ring[i-1],q,peak)
        m.face(CYPRESS,q,ring[i-1],(x,y,z-h*.72))


def cypress(m,x,y,z,h,shrub=False):
    rng = Random(round(x*303+y*107))
    tilt = rng.uniform(-.26,.12)
    base = z+h*.44
    origin = (x+tilt*h,y,base)
    if not shrub:
        m.rod(CEDAR,(x,y,z-2.3),origin,.065*h,5,end=.04*h)
    limbs = 8 if m.near else 6 if m.detail else 4
    for k in range(limbs):
        a = k*2.4
        r = h*(.14 if k==0 else rng.uniform(.21,.48))
        u,v = origin[0]+r*cos(a),y+r*sin(a)
        t = base+(h*.33 if k==0 else rng.uniform(.01,.29)*h)
        if not shrub and m.detail:
            m.rod(CEDAR,origin,(u,v,t),h*.037,4,end=h*.018)
        mat = rng.choice([MOSS,LICHEN,LEAF] if shrub else [PINE,CYPRESS,PINE,LEAF])
        crown(m,rng,u,v,t,h*rng.uniform(.21,.42),h*rng.uniform(.14,.29),mat,7 if m.detail else 5)
        if m.near:
            for sign in (-1,1):
                crown(m,rng,u+h*.19*cos(a+sign),v+h*.19*sin(a+sign),t+h*.14,
                      h*.14,h*rng.uniform(.08,.17),mat,5)
