"""Print shell-quoted camera arguments for tool/shoot.sh from the live road."""
import json
import os
from pathlib import Path
import shlex
import sys
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'route'))
from common import world, ROAD

route = Path(os.environ.get('ROUTE','route_data'))
road = np.fromfile(route/'road.bin', dtype=ROAD)
step = json.loads((route/'road.json').read_text())['step']
sites = json.loads(Path('assets/world/landmarks/sites.json').read_text())


def point(name):
    p = sites[name]
    return np.array([p['x'],p['y'],p['z']])


def station(p):
    return int(np.argmin((road['x']-p[0])**2+(road['z']-p[2])**2))


def lane(i,side=2.8,h=1.66):
    p = road[i]
    return np.array([p['x']+side*np.cos(p['heading']), p['y']+h,
                     p['z']+side*np.sin(p['heading'])])


def shot(name,eye,target,fov,hour=15.4):
    if len(sys.argv)>1 and name not in sys.argv[1:]:
        return
    cam = ','.join(f'{v:.3f}' for v in (*eye,*target,fov))
    print(shlex.quote(f'{name}=bare=1&weather=clear&go={station(eye)*step}&cam={cam}&hour={hour}'))


def overlook(lat, lon, height):
    x,z = world(lon,lat)
    return np.array([x,height,z])


mid = station(point('gate'))
def span(z, side=3.8, h=1.68):
    return lane(mid+round(z/step),side,h)

shot('vista',overlook(37.83246,-122.47928,74),point('gate')+[68,110,0],22,16)
shot('deck',span(-950),span(-606,0,61),38,15)
shot('night',span(-950),span(-606,0,61),38,22.1)
shot('toll',span(1454,0,1.65),span(1499,0,4.3),22,11)
shot('fort',overlook(37.81060,-122.47680,7.4),span(1051,0,-42),52,10)
shot('distance',overlook(37.777,-122.494,108),point('gate')+[0,109,0],12,16)
for name, z, h, angle in [('alcatraz',-105,30,2.68),
                           ('bay',452,83,5.4),('palace',721,27,3.2)]:
    shot(name,span(z,-10.8 if name=='palace' else -9.1,2.62),point(name)+[0,h,0],angle,16.5)

for name,hour in [('skyline',17),('citylights',21.4)]:
    shot(name,span(-702,-10.4,2.74),point('skyline')+[0,147,0],3.95,hour)

shot('isle',span(-105,-9.1,2.62),point('alcatraz')+[0,30,0],2.68,21.4)

# The corner at Judah and the park approach to Lincoln.
for name,index,side,eyeHeight,h,fov,hour in [('sutro',2215,-10.6,1.83,128,12,16),
                                             ('park',2086,-8.8,1.73,108,13.8,15.8)]:
    shot(name,lane(round(4*index/step),side,eyeHeight),point('sutro')+[0,h,0],fov,hour)

# Local drives along Beach Street and the wharf are nearer than the bypass.
shot('dipper',overlook(36.96538,-122.01598,5.1),point('dipper')+[-22,10,0],49)
shot('boardwalk',overlook(36.96337,-122.02223,7),point('boardwalk')+[0,8,0],9)
shot('wharf',overlook(36.96270,-122.0255,16),point('wharf')+[0,6,0],8)

# Metres along the road relative to a site's nearest point, shoulder offset,
# target height above site, vertical field of view. Long lenses for the ridge.
for name,offset,side,h,fov in [
    ('pillar',-48,6,5,12),('radar',-152,5,15,3.7),
    ('stacks',-312,-3,68,34),('moss',-180,6,9,13),
    ('sur',-228,4,62,9.3),('mcway',36,5,12,23),
    ('blancas',-104,5,11,5.6),('seals',-12,7,1,17),
    ('ranch',-28,-3,3,20),
    ('bunker',148,6,2,16),('montara',-20,5,4,34),
    ('stubs',-8,6,5,36),('cement',-132,-3,27,23),
    ('carmel',-124,4,-1,20),('bixby',-7,1,.9,17),
    ('nepenthe',48,4,4,19),('ragged',-60,4,4,22)]:
    p = point(name)
    eye = lane(station(p)+round(offset/step),side,1.94)
    # At the turnout edge, looking down from a stopped car or the path.
    offsets = dict(stubs=(45,-20,25),seals=(22,-22,7.4),mcway=(81,-127,46.4),
                   montara=(1,-25,1.65),bunker=(32,-26,1.6))
    if name in offsets:
        x,z,y=offsets[name]
        eye=p+[x,y,z]
    if name=='sur':
        p+=[104,0,55]
    if name=='bixby':
        p=lane(station(p),6.3,.83)
        h=0
    shot(name,eye,p+[0,h,0],fov,10 if side>0 else 16)

# Long views and closer looks from the marina and lighthouse access roads.
shot('coit',span(160,-8,2.65),point('coit')+[0,44,0],1.85,16)
shot('pyramid',span(8,-8,2.58),point('pyramid')+[0,159,0],2.87,16)
shot('salesforce',span(-220,-8,2.65),point('salesforce')+[0,181,0],3.4,16)
shot('marina',point('pillar')+[-151,5.6,-114],point('pillar')+[0,6,0],15,14)
shot('pigeon',lane(station(point('pigeon'))+round(100/step),4.9,1.92),
     point('pigeon')+[-8,14,-21],7.3,12)
shot('bluff',point('pigeon')+[43,-.2,-46],point('pigeon')+[-16,14,-3],43,10)
shot('signal',point('pigeon')+[-57,-.4,3],point('pigeon')+[-44,1.8,4],54,16)
shot('station',point('sur')+[33,88.55,16],point('sur')+[0,78,0],35,10)
shot('castle',lane(station(point('castle'))-round(272/step),-5,1.82),
     point('castle')+[0,17,0],1.39,16.4)
eye = overlook(37.7526,-122.4638,157.4)
shot('hillside',eye,point('sutro')+[0,163,0],min(38,25000/np.linalg.norm(point('sutro')-eye)),16)
shot('beacons',span(-1080,2,2),span(-640,0,135),11,22)
