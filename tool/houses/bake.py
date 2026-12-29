"""Run with Blender --factory-startup -b -t <threads> --python-exit-code 1 -P tool/houses/bake.py.

The street is +Z in game space, -Y in Blender. Parts have a 1 x 1 m
front elevation, a bottom-centre pivot and metre depths. Keep the
openings first, in the same order as Opening in house_front.dart.
"""
from math import sin, cos, pi
from pathlib import Path
import struct

import bpy
import numpy as np

OUT = Path(__file__).resolve().parents[2] / "assets/world"
bpy.ops.wm.read_factory_settings(use_empty=True)
parts = {}
faces = []
WHITE, SHADE, IRON, OAK, GOLD = 0xffffff, 0x585653, 0x2f3a3c, 0x855337, 0xdca354
PANE, DISPLAY, PAINT, STONE, TIMBER = 33, 34, 35, 36, 38


def face(points, color=WHITE, role=32):
    faces.append((points, color, role))


def panel(l, b, r, t, z, color=WHITE, role=32):
    face([(l,b,z), (r,b,z), (r,t,z), (l,t,z)], color, role)


def box(l,b,r,t,z,d,color=WHITE,role=32):
    a,c,e,g = (l,b,z),(r,b,z),(r,t,z),(l,t,z)
    h,i,j,k = (l,b,d),(r,b,d),(r,t,d),(l,t,d)
    for quad in [(h,i,j,k),(c,a,g,e),(a,h,k,g),(i,c,e,j),(k,j,e,g),(a,c,i,h)]:
        face(quad,color,role)


def beam(x,y,x1,y1,w,z,d,color=WHITE):
    dx,dy=x1-x,y1-y
    s=w/(2*(dx*dx+dy*dy)**.5)
    p=[(a+b*dy*s,c-b*dx*s) for a,c,b in [(x,y,1),(x1,y1,1),(x1,y1,-1),(x,y,-1)]]
    front=[(*q,d) for q in p]
    back=[(*q,z) for q in p]
    face(front,color)
    face(back[::-1],color)
    for i in range(4):
        face([back[i-1],back[i],front[i],front[i-1]],color)


def arch(cx,cy,rx,ry,w,z,d,color=WHITE):
    for i in range(12):
        a,b=i*pi/12-.017,(i+1)*pi/12+.017
        beam(cx+rx*cos(a),cy+ry*sin(a),cx+rx*cos(b),cy+ry*sin(b),w,z,d,color)


def finish(name, flush=False):
    mesh = bpy.data.meshes.new(name)
    pts,polys=[],[]
    for poly,_,_ in faces:
        polys.append(list(range(len(pts),len(pts)+len(poly))))
        pts.extend((x,-z,y) for x,y,z in poly)
    mesh.from_pydata(pts,[],polys)
    assert not mesh.validate(), name
    mesh.update()
    obj=bpy.data.objects.new(name,mesh)
    bpy.context.collection.objects.link(obj)
    parts[name]=(mesh, list(faces), flush)
    faces.clear()


def frame(width=.039,depth=.155):
    box(-.5,0,-.5+width,1,.005,depth)
    box(.5-width,0,.5,1,.005,depth)
    box(-.5+width,.954,.5-width,1,.005,depth)
    box(-.5+width,0,.5-width,.045,.005,depth)
    box(-.52,-.017,.52,.018,.01,depth+.065,0xe0dcd2)


for name in ['sash','casement','picture','shop','ribbon','chapel']:
    shop=name=='shop'
    panel(-.49,.015,.49,.98,.032,WHITE,DISPLAY if shop else PANE)
    frame(.022 if shop or name in ('picture','ribbon') else .045)
    xs={'sash':[], 'casement':[0], 'picture':[-.24,.24], 'shop':[-.28,.28],
        'ribbon':[-.33,-.16,0,.16,.33], 'chapel':[-.22,0,.22]}[name]
    for x in xs:
        box(x-.009,.045,x+.009,.954,.045,.131)
    if name!='picture':
        y={'sash':.465,'casement':.65,'ribbon':.68,'shop':.78,'chapel':.55}[name]
        box(-.47,y,.47,y+.031,.06,.138)
    if name=='sash':
        for x in (-.15,.15):
            box(x-.01,.497,x+.01,.952,.06,.108)
    if shop:
        box(-.47,.045,.47,.124,.045,.13,IRON)
    if name=='chapel':
        arch(0,.678,.42,.28,.039,.12,.2)
        box(-.025,.639,.025,.88,.121,.197,GOLD)
    if shop:
        faces[:]=[(p,c,37 if c==WHITE and role==32 else role) for p,c,role in faces]
    finish(name,True)

panel(-.5,0,.5,1,.014,SHADE)
for i in range(5):
    y=.013+i*.192
    box(-.48,y,.48,y+.18,.02,.046,0xdddcd6)
    for x in [-.46,-.225,.01,.245]:
        box(x,y+.026,x+.21,y+.154,.047,.061,
            WHITE, PANE if i==3 else 32)
frame(.021,.219)
finish('garage',True)

for name in ['door','arch','barnDoor']:
    if name=='barnDoor':
        panel(-.5,0,.5,1,.013,IRON)
        for x in [-.48,.015]:
            box(x,0,x+.463,.96,.02,.09,0x9c5041)
            beam(x+.025,.03,x+.439,.92,.014,.09,.128,0xb3aa96)
            beam(x+.439,.03,x+.025,.92,.013,.091,.129,0xc2b79d)
        faces[:]=[(p,c,TIMBER if c!=IRON else role) for p,c,role in faces]
        frame()
    else:
        curved=name=='arch'
        top=.747 if curved else .93
        panel(-.46,0,.46,top,.016,0x353032)
        if curved:
            for i in range(12):
                a,b=i*pi/12,(i+1)*pi/12
                face([(0,top,.018),(.45*cos(a),top+.23*sin(a),.018),
                      (.45*cos(b),top+.23*sin(b),.018)],IRON)
            arch(0,top,.455,.22,.075,.008,.26)
            for x in [-.46,.46]:
                box(x-.037,0,x+.037,top,.005,.26)
        else:
            frame(.07,.18)
        box(-.345,.012,.345,top-.012,.026,.074,WHITE,PAINT)
        box(-.263,top*.54,.263,top-.066,.079,.084,WHITE,PANE)
        for x in [-.279,.029]:
            box(x,.07,x+.25,top*.47,.075,.102,0xbdb5a4,PAINT)
        box(.25,.35,.29,.429,.094,.19,GOLD)
    finish(name,True)

# A three-sided bay with independent reveals on the angled cheeks.
p=[(-.5,.01),(-.31,.79),(.31,.79),(.5,.01)]
for (x,z),(u,d) in zip(p,p[1:]):
    def strip(l,b,r,t,offset=0,col=WHITE,role=32):
        def v(k,y):
            return (x+(u-x)*k,y,z+(d-z)*k+offset)
        face([v(l,b),v(r,b),v(r,t),v(l,t)],col,role)
    strip(0,0,1,1,0,0xe2dfd9)
    strip(.06,.198,.94,.84,.008,WHITE,PANE)
    for f in [.025,.95]+([.326,.658] if u-x>.4 else []):
        strip(f,.166,f+.026,.867,.038)
    for y in [.17,.57,.84]:
        strip(.03,y,.97,y+.025,.042)
for y in [0,.135,.872,.963]:
    box(-.34,y,.34,y+.036,.78,.883)
face([(x,0,z) for x,z in p],SHADE)
face([(x,1,z) for x,z in reversed(p)])
finish('bay',True)

# Three columns of pressed glass in a stepped bronze surround. Set each
# block proud of the mortar and catch the sun on the upper bevel.
panel(-.49,.085,.49,.915,.025,IRON)
box(-.21,.01,.21,.99,.008,.051,IRON)
for i in range(3):
    for j in range(7):
        l,b=-.46+.313*i,.10+.115*j
        panel(l,b,l+.285,b+.102,.072,WHITE,PANE)
        panel(l,b+.09,l+.285,b+.102,.079,0xc6cabe)
        panel(l,b,l+.033,b+.09,.078,0x667379)
        panel(l+.04,b+.006,l+.23,b+.061,.077,0x839897)
finish('stair',True)

# Diamond grille in front of the recessed vestibule.
for x in [-.47,-.31,0,.31,.47]:
    box(x-.012,0,x+.012,1-.15*(x/.47)**2,.105,.151,IRON)
for y in [.021,.89]:
    box(-.48,y,.48,y+.022,.11,.15,IRON)
for x in [-.234,.234]:
    for i in range(4):
        y=.03+i*.215
        for sign in [-1,1]:
            beam(x,y,x+sign*.188,y+.108,.019,.15,.176,IRON)
            beam(x+sign*.188,y+.108,x,y+.215,.019,.15,.176,IRON)
        box(x-.032,y+.086,x+.032,y+.124,.155,.187,0x956d40)
finish('gate',True)

for i in range(3):
    box(-.5,0,.5,1-i/3,-.02,.35+i*.33,0xb6aea4)
finish('steps')
for x in [-.44,.44]:
    box(x-.034,0,x+.034,.9,.91,1.04)
    box(x-.062,0,x+.062,.34,.85,1.1,0xb5a796)
box(-.5,.89,.5,.96,-.02,1.26)
box(-.5,.96,.5,1,-.02,1.27,IRON)
finish('porch')

for name in ['railing','balcony']:
    if name=='balcony':
        box(-.5,0,.5,.119,-.03,1.16,0xb49d83)
    for i in range(15):
        x=-.483+i*.069
        box(x-.009,.08,x+.009,.951,1,1.06)
    for y in [.08,.92]:
        box(-.5,y,.5,y+.079,.97,1.1)
    for x in [-.49,.47]:
        box(x,.92,x+.02,.999,0,.965)
    finish(name)

for i in range(12):
    x=-.5+i/12
    c=WHITE if i%2 else 0xabaaa3
    face([(x,.24,1.24),(x+1/12,.24,1.24),(x+1/12,1,0),(x,1,0)],c)
    panel(x,0,x+1/12,.24,1.24,c)
face([(-.5,1,0),(.5,1,0),(.5,.24,1.24),(-.5,.24,1.24)],SHADE)
for x in [-.5,.5]:
    q=[(x,.24,1.24),(x,.24,0),(x,1,0)]
    face(q if x<0 else q[::-1])
finish('awning')

for i in range(4):
    box(-.5,i*.25,.5,(i+1)*.25,-.12,.12+i*.09,[0xb1aba0,WHITE,0xd3cec2,WHITE][i])
for i in range(18):
    x=-.485+i*.055
    box(x,.08,x+.025,.456,.23,.304)
finish('cornice',True)
box(-.5,0,.5,.55,-.19,.42,0xb05332)
for i in range(16):
    x=-.469+i*.0625
    for j in range(5):
        def pt(k,z):
            return (x+.031*cos(k*pi/5),.5+.5*sin(k*pi/5)-.22*z,z)
        face([pt(j,.51),pt(j,-.18),pt(j+1,-.18),pt(j+1,.51)],0xc26743)
finish('tiles',True)
for i in range(3):
    for j in range(8):
        x=-.5+j*.125
        box(x,i/3,x+.121,(i+1)/3,.013,.12-i*.025,0xcac2b6 if (i+j)%3 else WHITE)
finish('shingles',True)
box(-.5,.16,.5,.82,-.08,.66)
box(-.5,.8,.5,1,-.09,.68,0x645a50)
# Half-round gutter and rolled bead under the roof edge.
for j in range(6):
    def channel(k,x):
        return (x,.69-.33*sin(k*pi/6),.748-.078*cos(k*pi/6))
    face([channel(j,-.5),channel(j,.5),channel(j+1,.5),channel(j+1,-.5)],0xaba99e)
box(-.5,.66,.5,.75,.815,.84,0xcabfb1)
for i in range(8):
    x=-.47+i*.132
    box(x,0,x+.017,.15,.018,.59,0x998771)
finish('eave',True)
# Downpipe, two elbows under the gutter and two metal straps.
for t,b,u,v in [(0,.04,.21,.085),(.04,.88,.085,.085),(.88,.967,.085,.745),(.967,1,.745,.745)]:
    for i in range(8):
        def tube(k,y,z):
            return (.4*cos(k*pi/4),y,z+.043*sin(k*pi/4))
        face([tube(i,t,u),tube(i,b,v),tube(i+1,b,v),tube(i+1,t,u)],0xccc9c3)
for y in [.16,.77]:
    box(-.5,y,.5,y+.014,.001,.14,0xb3afa5)
finish('drain',True)
box(-.43,0,.43,.91,-.33,.33,0xc2b29d,STONE)
box(-.5,.91,.5,.96,-.41,.41,0x766956)
for x in [-.24,.1]:
    box(x,.96,x+.15,1,-.14,.14,0x884f35)
finish('chimney')
box(-.48,0,.48,.86,-.23,.23,0x74726e)
box(-.5,.86,.5,1,-.32,.32,0x3d3936)
finish('vent')
for name in ['solar','air']:
    box(-.5,0,.5,1,-.42,.42,0xb2afa9)
    for i in range(10):
        panel(-.46,.04+i*.094,.46,.10+i*.094,.429,IRON)
    if name=='solar':
        for j in range(5):
            x=-.485+j*.196
            face([(x,1.02,.42),(x+.191,1.02,.42),(x+.191,1.02,-.42),(x,1.02,-.42)],0x223344)
    finish(name)

box(-.48,0,.48,.9,.02,.6,0x365953)
box(-.5,.9,.5,1,.01,.65,0x283f39)
finish('bin')
# Turned earthenware, a glazed bowl and a redwood trough. Fold the
# leaves about the midrib, with a second side visible from the street.
plants=np.random.default_rng(6153)
def turned(rings):
    def vertex(i,y,r):
        a=i*pi/7
        return r*cos(a),y,.38+.84*r*sin(a)
    for i in range(14):
        for (y,r,c),(top,w,_) in zip(rings,rings[1:]):
            face([vertex(i,y,r),vertex(i,top,w),vertex(i+1,top,w),vertex(i+1,y,r)],c)
        h,r,_=rings[-1]
        face([vertex(i,h,r),(0,h,.38),vertex(i+1,h,r)],0x483a30)

def leaf(points,tint):
    face(points,tint)
    face(points[::-1],tint)

def foliage(x,y,z,count,spread,height,colors,flowers):
    for j in range(count):
        a=j*2.39996
        radius=spread*plants.uniform(.16,1)
        h=height*(1.27-radius/spread*.83)*plants.uniform(.74,1.08)
        w=plants.uniform(.024,.065)
        def pt(r,t,s):
            return (x+radius*cos(a)*r-w*sin(a)*s, y+t*h, z+radius*sin(a)*r+w*cos(a)*s)
        tip=pt(1,1,0)
        leaf([pt(0,0,0),pt(.54,.77,1),tip,pt(.56,.61,-1)],colors[j%len(colors)])
        if flowers and j%3==0:
            u,v,q=tip
            tint=flowers[(j//3)%len(flowers)]
            # Individually tilted petal fans around a small dark centre.
            for k in range(5):
                ang=k*pi*.4
                def petal(t,r,depth):
                    return u+cos(t)*r,v+sin(t)*r,q+depth
                face([tip,petal(ang-.48,.044,.012),petal(ang,.058,.023),
                      petal(ang+.48,.044,.012)],tint)
            face([(u-.014,v-.012,q+.016),(u+.014,v-.012,q+.016),
                  (u,v+.016,q+.018)],0xe0a047)

turned([(0,.235,0x8a4530),(.07,.24,0x984e32),(.23,.369,0xb76541),
        (.42,.33,0xbb704a),(.47,.29,0x81422e),(.5,.34,0xbc6b44),
        (.55,.34,0xd88959),(.55,.269,0x9b593c),(.505,.26,0)])
foliage(0,.5,.38,36,.425,.45,[0x384d28,0x607739,0x80954e],[0xda613f,0xbb3830,0xe47748])
finish('planter')
turned([(0,.193,0x334949),(.08,.213,0x446062),(.21,.394,0x426769),
        (.326,.449,0x6b9690),(.36,.449,0x99b0a0),(.36,.397,0x38535a),
        (.32,.38,0)])
for ox,oz,h in [(-.15,.39,.45),(.12,.31,.53),(.105,.54,.28)]:
    foliage(ox,.314,oz,22,.306,h,[0x659188,0x44665d,0x88a697,0x597873],None)
finish('aloe')
for i in range(4):
    y=.038+i*.087
    box(-.46,y,.46,y+.084,.12,.576,[0x835538,0xa56d4a,0x916041,0xb07548][i])
for x in [-.418,.418]:
    box(x-.029,0,x+.029,.387,.09,.616,0x513d2f)
box(-.49,.39,.49,.428,.09,.6,0x936341)
box(-.446,.428,.446,.439,.128,.563,0x433e31)
for j in range(3):
    foliage(-.286+j*.286,.43,.35,15,.238,.51-j*.074,
            [0x547343,0x3e582c,0x788747],[0xe9bf59,0xf3e4ba,0xd69c40])
finish('trough')
# Overlapping mounds and groups of leaves break the hedge silhouette.
prune=np.random.default_rng(531)
for i in range(8):
    x=-.43+i*.122
    z=prune.uniform(.36,.54)
    h=prune.uniform(.54,.84)
    w=prune.uniform(.107,.154)
    deep=(0x3b492d,0x455236,0x414d35)[i%3]
    mid=(0x5d663c,0x525e39,0x556840)[i%3]
    def shrub(j,level,r):
        a=j*pi/4
        return (x+r*w*cos(a),h*level,z+r*.32*sin(a))
    for j in range(8):
        a,b=shrub(j,.78,1),shrub(j+1,.78,1)
        c,d=shrub(j,1,.58),shrub(j+1,1,.58)
        face([shrub(j,0,.78),a,b,shrub(j+1,0,.78)],deep)
        face([a,c,d,b],mid)
        face([c,(x,h+.03,z),d],mid)
    for j in range(28):
        a=prune.uniform(.12,pi-.12)
        y=prune.uniform(.19,1.08)
        r=1.08 if y<.8 else .83
        u,v=x+r*w*cos(a),z+r*.32*sin(a)
        hue=(0x899056,0x738053,0x596738,mid,deep)[j%5]
        face([(u-.029,h*y,v),(u+.029,h*y,v+.023),
              (u+prune.uniform(-.055,.055),h*y+.108,v+.062)],hue)
finish('hedge')
box(-.5,.96,.5,1,.53,.553,IRON)
for i in range(5):
    x=-.47+i*.194
    box(x,.12+.17*sin(i),x+.165,.966,.51,.57,[WHITE,0x8098b8,0xebe4ce,0xbb7e75,WHITE][i])
finish('laundry')
for i in range(18):
    def oval(i):
        t=i*pi/9
        return (.34*cos(t)+.165*sin(t),.5+.5*sin(t),.34-.28*sin(t))
    face([(0,.5,.34),oval(i),oval(i+1)],0xf2e2b0)
    face([oval(i),oval(i+1),(0,.5,.29)],0xcd673b)
face([(-.21,0,.626),(-.12,0,.626),(.21,1,.066),(.12,1,.066)],0xb65939)
finish('board')
# Compact flat-shaded mesh stream. Face-corner vertices retain hard edges.
with (OUT/'house.bin').open('wb') as file:
    file.write(b'HPT1')
    for name,(mesh,source,flush) in parts.items():
        file.write(struct.pack('<B',len(name))+name.encode())
        file.write(struct.pack('<H',len(mesh.polygons)))
        for poly,(_,color,role) in zip(mesh.polygons,source):
            file.write(struct.pack('<BBBIB',len(poly.vertices),role,int(flush),color,0))
            for idx in poly.vertices:
                x,y,z=mesh.vertices[idx].co
                file.write(struct.pack('<fff',x,z,-y))
print('Baked',len(parts),'parts')

def save(name, pixels):
    h,w,_=pixels.shape
    im=bpy.data.images.new(name,width=w,height=h,alpha=False)
    im.colorspace_settings.name='Non-Color'
    rgba=np.ones((h,w,4),np.float32)
    rgba[:,:,:3]=np.clip(pixels,0,1)
    im.pixels.foreach_set(rgba[::-1].flatten())
    im.filepath_raw=str(OUT/(name+'.png'))
    im.file_format='PNG'
    im.save()

# Bake orthographic elevation, window mask and depth from the same meshes.
N=128
atlas=np.zeros((N*4,N*4,3))
yy,xx=np.mgrid[0:N,0:N]
x,y=(xx+.5)/N-.5,1-(yy+.5)/N
for index,(mesh,src,_) in enumerate(list(parts.values())[:12]):
    img=atlas[index//4*N:index//4*N+N,index%4*N:index%4*N+N]
    mesh.calc_loop_triangles()
    for tri in mesh.loop_triangles:
        _,color,role=src[tri.polygon_index]
        (a,b,c),(d,e,f),(g,h,i)=[(v.x,v.z,-v.y) for v in (mesh.vertices[j].co for j in tri.vertices)]
        det=(d-a)*(h-b)-(g-a)*(e-b)
        if det<=1e-7: continue
        u=((x-a)*(h-b)-(y-b)*(g-a))/det
        v=((d-a)*(y-b)-(e-b)*(x-a))/det
        z=c*(1-u-v)+u*f+v*i
        take=(u>=0)&(v>=0)&(u+v<=1)&(z>img[:,:,2])
        img[take,0]=.25 if role==PAINT else ((color>>8)&255)/255
        img[take,1]=role in (PANE,DISPLAY)
        img[take,2]=z[take]
# Small hand-laid block capitals above the display windows.
save('elevations',atlas)

# Ten tileable height fields. Bake relief into grazing light and occlusion.
N=256
rng=np.random.default_rng(1024)
atlas=np.zeros((N*4,N*4,3))
y,x=np.mgrid[0:N,0:N]/N
def noise(w,h):
    field=rng.normal(size=(h,w))
    def smooth(t):
        return t*t*(3-2*t)
    u,v=x*w,y*h
    i,j=u.astype(int),v.astype(int)
    def row(offset):
        return field[(j+offset)%h,i]*(1-smooth(u%1))+field[(j+offset)%h,(i+1)%w]*smooth(u%1)
    return row(0)*(1-smooth(v%1))+row(1)*smooth(v%1)

grain=noise(240,240)
stain=noise(6,4)+.55*noise(14,19)
runoff=noise(79,3)+.67*noise(37,7)+.36*noise(177,8)
for idx in range(10):
    base=.81+.042*stain+.047*grain
    relief=grain*.009
    if idx==0:
        relief+=.015*noise(128,128)
    if idx in [1,2,3,6]:
        rows=[0,14,12,22,0,0,9][idx]
        r=np.floor(y*rows)
        v=y*rows-r
        u=(x*10+r*.5)%1
        if idx==1:
            base+=noise(12,185)*.026
            relief+=v*.21
        elif idx in [2,6]:
            if idx==2: base+=noise(150,12)*.049
            relief+=v*.14
            base+=rng.normal(0,.054,size=(rows,10))[r.astype(int),((x*10+r*.5)%10).astype(int)]
            base-=.37*(u<.046)
        else:
            seam=(u<.051)|(v<.103)
            relief+=.103*~seam
            base+=.06*noise(23,19)+.145*seam
        base-=.22*(v<.056)
    if idx==4:
        relief+=.112*((x*11)%1<.17)
        base+=.054*noise(201,7)
    if idx==5:
        relief+=.16*abs(np.cos(14*pi*x))+.16*((y*8)%1)
        base+=.08*noise(15,8)
    if idx==7: relief+=.049*np.sin(x*pi*62)
    if idx==8:
        # Split fieldstone. Warp a toroidal Voronoi diagram, then recess
        # the joints using distance to the second nearest stone.
        u=x*8+.11*noise(10,12)+.025*noise(43,40)
        v=y*12+.15*noise(13,12)+.046*noise(48,59)
        i,j=np.floor(u).astype(int),np.floor(v).astype(int)
        seeds=rng.uniform(.045,.955,(12,8,3))
        nearest,second,tone=10.,10.,0.
        for du in (-1,0,1):
            for dv in (-1,0,1):
                sx,sy,c=seeds[(j+dv)%12,(i+du)%8].transpose(2,0,1)
                dist=np.hypot(u-i-du-sx,v-j-dv-sy)
                tone=np.where(dist<nearest,c,tone)
                second=np.minimum(second,np.maximum(dist,nearest))
                nearest=np.minimum(nearest,dist)
        edge=np.clip((second-nearest-.013)*6,0,1)
        relief+=edge*(.16+.082*tone)+.034*noise(90,81)
        base+=.34*(tone-.56)-.19*(1-edge)+.066*noise(29,32)
    if idx==9:
        base=.56+.139*noise(9,5)+.37*(((x*7)%1<.049)|((y*4)%1<.062))
    slope=.86*(np.roll(relief,1,axis=1)-relief)+1.18*(np.roll(relief,1,axis=0)-relief)
    img=atlas[idx//4*N:idx//4*N+N,idx%4*N:idx%4*N+N]
    img[:,:,0]=base+slope
    img[:,:,1]=.5+.176*stain+.034*grain
    img[:,:,2]=.5+.176*runoff+.06*grain
# The remaining six cells are recessed shop displays. Project these
# behind the mullions in camera space. Keep the lamps in the top range
# of red for the emissive pass, with a dark reveal around the outside.
for k in range(6):
    img=atlas[(k+10)//4*N:(k+10)//4*N+N,(k+10)%4*N:(k+10)%4*N+N]
    def fill(mask, color):
        img[mask]=np.array(color)/255
    def rect(l,t,r,b,color):
        fill((x>=l)&(x<=r)&(y>=t)&(y<=b),color)
    def disk(px,py,r,color):
        fill(((x-px)**2+(y-py)**2)<r*r,color)
    timber=(79,47,29)
    img[:]=np.array([(78,47,31),(49,66,58),(103,76,53),
                     (42,37,39),(91,69,53),(33,44,45)][k])/255
    if k==0 or k==4:  # cafe or counter
        rect(.13,.34,.55,.62,timber)
        rect(.15,.36,.53,.6,(26,33,34))
        for j in range(6):
            rect(.18,.39+j*.031,.4+rng.random()*.1,.398+j*.031,(153,131,102))
        rect(0,.67,1,1,timber)
        rect(0,.65,1,.69,(164,108,67))
        for px in ([.32,.73] if k==0 else [.64,.81]):
            rect(px-.004,0,px+.004,.3,(16,16,17))
            disk(px,.345,.034,(255,226,136))
            fill((abs(x-px)<.026+.71*(y-.27))&(y>.26)&(y<.344),(184,109,52))
    if k==1 or k==5:  # partly drawn wood or linen blinds
        stop=.83 if k==1 else .56
        fill(y<stop,(158,137,107) if k==1 else (125,136,118))
        fill((y<stop)&((y*33)%1<.19),(75,64,52))
        for px in (.18,.82):
            rect(px,0,px+.006,stop,(100,86,65))
    if k==2:  # books in two bays
        for j in range(3):
            top=.47+j*.188
            for px in np.arange(.1,.9,.033):
                rect(px,top-rng.uniform(.07,.17),px+.029,top,[(102,67,44),(64,87,90),(97,55,37),(128,110,74),(54,68,62)][rng.integers(5)])
            rect(.055,top,.945,top+.029,timber)
        rect(.475,.21,.515,.92,timber)
    if k==3 or k==5:
        rect(.047,.876,.953,.91,timber)
        for px,bottom,w,pot in [(.19,.705,.053,(126,75,53)),
                                 (.73,.752,.082,(65,92,86)),(.474,.81,.134,(119,78,41))]:
            for j in range(88):
                a=px+rng.normal(0,w*.69)
                b=bottom+rng.uniform(-.19,.026)
                disk(a,b,rng.uniform(.009,.028),[(47,76,34),(68,91,55),(38,54,29)][j%3])
                if j%4==0:
                    disk(a,b,.01,(185,86,53) if k==3 else (213,178,113))
            rect(px-w,bottom,px+w,.876,pot)
            rect(px-w-.008,bottom,px+w+.008,bottom+.022,np.array(pot)*1.33)
    img*=np.clip(7*np.minimum(x,1-x),.23,1)[:,:,None]
save('siding',atlas)
