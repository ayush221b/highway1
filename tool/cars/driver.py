"""Bake the driver from Blender Studio Human Base Meshes 1.0 (CC0).

blender -b --disable-autoexec -P tool/cars/driver.py -- /path/to/human_base_meshes_bundle.blend [preview-directory]

Work in car axes, millimetres, with the seated pose as the runtime bind pose.
Only the dressed, reduced meshes survive into the optional turntable renders.
"""
import json
import struct
import sys
import zlib
from math import cos, sin, pi, tau, sqrt
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

OUT = Path('assets/world/cars')
args = sys.argv[sys.argv.index('--')+1:]
with (OUT / 'concept.bin').open('rb') as f:
    car = json.loads(f.read(struct.unpack('<I', f.read(4))[0]))
V = Vector
T = Matrix.Translation
rx = lambda a: Matrix.Rotation(a, 4, 'X')
rz = lambda a: Matrix.Rotation(a, 4, 'Z')
column = T(V(car['steering'])*1000) @ rx(-car['rake'])
sides = [(-1, 'L'), (1, 'R')]


def unit(v):
    return v.normalized()


def ramp(a, b, x):
    t = np.clip((x-a)/(b-a), 0, 1)
    return t*t*(3-2*t)


def mix(a, b, w):
    return a+(b-a)*w


def apply(m, p):
    m = np.array(m)
    return p @ m[:3, :3].T + m[:3, 3]


def limb(a, b, c, d):
    """Rest endpoints a,b to seated endpoints c,d, scaling along the bone."""
    v = unit(b-a)
    q = v.rotation_difference(d-c)
    stretch = Matrix.Scale((d-c).length/(b-a).length, 4, v)
    return T(c) @ q.to_matrix().to_4x4() @ T(-a), T(a) @ stretch @ T(-a)


def arm_frame(base, end, normal):
    z = unit(end-base)
    return T(base) @ Matrix((normal, z.cross(normal), z)).transposed().to_4x4()


def arm(side):
    shoulder = V((184*side, 700, -285))
    palm = column @ rz(.105*side) @ T((148*side, 0, 241.5))
    wrist = palm @ V((22*side, -12, 79))
    axis = wrist-shoulder
    d = axis.length
    axis.normalize()
    normal = unit(axis.cross(V((.42*side, -1, 0))))
    along = (282**2-251**2+d*d)/(2*d)
    elbow = shoulder + along*axis + sqrt(282**2-along**2)*normal.cross(axis)
    print('shoulder, elbow, wrist', shoulder, elbow, wrist,
          'degrees', round((shoulder-elbow).angle(wrist-elbow)*180/pi, 2))
    return shoulder, elbow, wrist, palm, normal


def load():
    bpy.ops.wm.open_mainfile(filepath=str(Path(args[0]).resolve()), use_scripts=False)
    source = bpy.data.objects['GEO-body_male_realistic']
    source.modifiers['Multires'].levels = 1
    dg = bpy.context.evaluated_depsgraph_get()
    to_car = Matrix(((-1000, 0, 0, 0), (0, 0, 1000, 0),
                     (0, 1000, 0, 0), (0, 0, 0, 1)))
    eyes = []
    for _, suffix in sides:
        o = bpy.data.objects[source.name+'.eye.'+suffix]
        matrix = to_car @ source.matrix_world.inverted() @ o.matrix_world
        eyes.append(([matrix @ v.co for v in o.data.vertices],
                     [list(f.vertices) for f in o.data.polygons]))
    mesh = bpy.data.meshes.new_from_object(source.evaluated_get(dg))
    mesh.transform(to_car)
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    return mesh, eyes


def link(name, data):
    obj = bpy.data.objects.new(name, data)
    bpy.context.scene.collection.objects.link(obj)
    return obj


source, eyes = load()
rest = np.array([v.co[:] for v in source.vertices])
x, h, z = rest.T
side = np.sign(x)
ax = abs(x)
# Split across the gap beneath the armpit. Keep the shoulder cap continuous.
arm_share = ramp(162 + .22*(1330-h).clip(0, 220), 237, ax)
arm_share[h < 750] = 0
bend = ramp(1240, 1110, h-.52*(ax-333))
neck = ramp(1470, 1560, h)
leg = ramp(999, 861, h)*(1-arm_share)
knee = ramp(526, 409, h)
ankle = ramp(165, 70, h)
spine = T((0, 248, -457)) @ rx(.333) @ Matrix.Scale(.935, 4) @ T((0, -917, 0))
head = T((0, 872, -379)) @ Matrix.Scale(.875, 4) @ T((0, -1677, 110))
arms = {s: arm(s) for s, _ in sides}
bind = {'Seat': Matrix.Identity(4), 'Spine': T((0, 310, -450)),
        'Neck': T((0, 748, -284)), 'Head': T((0, 796, -288))}


def pose():
    """Fit the source with an armature. Retain the weights for the animated rig."""
    transforms = {'Spine': spine, 'Head': head}
    groups = {'Spine': (1-arm_share)*(1-neck)-leg, 'Head': neck*(1-arm_share)}
    for s, tag in sides:
        a, b, c, palm, n = arms[s]
        d, e, f = V((192*s, 1430, 10)), V((335*s, 1175, 3)), V((406*s, 990, -45))
        upper = limb(d, e, a, b)
        fore = limb(e, f, b, c)
        transforms['Upper'+tag] = upper
        transforms['Fore'+tag] = fore
        groups['Upper'+tag] = (side == s)*arm_share*(1-bend)
        groups['Fore'+tag] = (side == s)*arm_share*bend
        # The seat rises 150 mm towards the knees. Heels are on the 93 mm floor.
        hip, joint, heel = V((93*s, 246, -470)), V((129*s, 345, -935)), V((97*s, 170, -1260))
        u, v, w = V((95*s, 916, 0)), V((114*s, 465, 8)), V((122*s, 105, 8))
        transforms['Thigh'+tag] = limb(u, v, hip, joint)
        transforms['Shin'+tag] = limb(v, w, joint, heel)
        transforms['Foot'+tag] = T(heel) @ rx(1.08) @ T(-w)
        groups['Thigh'+tag] = leg*(side == s)*(1-knee)
        groups['Shin'+tag] = leg*(side == s)*knee*(1-ankle)
        groups['Foot'+tag] = leg*(side == s)*ankle
        bind.update({'Collar'+tag: T((s*65, 720, -290)),
                     'Upper'+tag: arm_frame(a, b, n), 'Fore'+tag: arm_frame(b, c, n),
                     'Twist'+tag: arm_frame(b.lerp(c, .65), c, n),
                     'Hand'+tag: palm, 'Fingers'+tag: palm @ T((s*28, 0, -5))})
    # Apply axial sizing in rest space. Pose bones decompose matrices into
    # scale and rotation, which would lose the shear in a tilted stretch.
    fitted = rest.copy()
    for name, transform in transforms.items():
        if isinstance(transform, tuple):
            transforms[name], stretch = transform
            fitted += (apply(stretch, rest)-rest)*groups[name][:, None]
    source.vertices.foreach_set('co', fitted.astype('f').ravel())
    source.update()
    body = link('Fitting', source)
    rig = link('Seated', bpy.data.armatures.new('Seated'))
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode='EDIT')
    for name in transforms:
        bone = rig.data.edit_bones.new(name)
        bone.head, bone.tail = (0, 0, 0), (0, 100, 0)
    bpy.ops.object.mode_set(mode='OBJECT')
    for name, matrix in transforms.items():
        rig.pose.bones[name].matrix = matrix
        g = body.vertex_groups.new(name=name)
        for i in np.flatnonzero(groups[name] > 0):
            g.add([int(i)], float(groups[name][i]), 'REPLACE')
    m = body.modifiers.new('Seat', 'ARMATURE')
    m.object = rig
    m.use_deform_preserve_volume = True
    dg = bpy.context.evaluated_depsgraph_get()
    mesh = body.evaluated_get(dg).data
    points = np.array([v.co[:] for v in mesh.vertices])
    for obj in (body, rig):
        bpy.data.objects.remove(obj, do_unlink=True)
    return mix(points, apply(head, rest), neck[:, None])


seated = pose()
faces = np.array([t.vertices[:] for t in source.loop_triangles])
uv = np.array([u.uv[:] for u in source.uv_layers.active.data])
uv = uv[np.array([t.loops[:] for t in source.loop_triangles])]
uv[:, :, 0] -= np.floor(uv.mean(1)[:, 0, None])
joints = list(bind)


def weights(**groups):
    w = np.zeros((len(x), len(joints)))
    for name, value in groups.items():
        w[:, joints.index(name)] = value
    return w


def joint(name):
    return np.eye(len(joints))[joints.index(name)]


def colour(rgb):
    return np.array([rgb >> 16, (rgb >> 8) & 255, rgb & 255], dtype=float)


# Each chunk contains triangles and per-point attributes. Merge by finish only
# after reduction, so a seam may have two normals without separating in motion.
chunks = {name: [] for name in ('Skin', 'Denim', 'Shirt', 'Trousers', 'Hair', 'Glasses', 'Hat')}


def surface(name, points, polygons, tint, w, limit=0, coords=None, inside=False,
            strands=False):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(points, [], polygons)
    mesh.update()
    if coords is not None:
        mesh.uv_layers.new().data.foreach_set('uv', coords.astype('f').ravel())
    if isinstance(tint, int):
        tint = colour(tint)
    tint = np.broadcast_to(tint, (len(points), 3))
    if isinstance(w, str):
        w = joint(w)
    w = np.broadcast_to(w, (len(points), len(joints)))
    columns = np.column_stack((tint, w))
    active = np.where(columns.any(axis=0))[0]
    if limit and len(mesh.loop_triangles) > limit:
        for j in active:
            attr = mesh.attributes.new('v%d' % j, 'FLOAT', 'POINT')
            attr.data.foreach_set('value', columns[:, j].astype('f'))
        obj = link(name, mesh)
        dec = obj.modifiers.new('Reduce', 'DECIMATE')
        dec.ratio = limit / len(mesh.loop_triangles)
        mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
        bpy.data.objects.remove(obj, do_unlink=True)
        columns = np.zeros((len(mesh.vertices), 3+len(joints)))
        for j in active:
            columns[:, j] = [d.value for d in mesh.attributes['v%d'%j].data]
    p = np.array([v.co[:] for v in mesh.vertices])
    normal = np.array([v.normal[:] for v in mesh.vertices])
    if strands:
        # Short swept-back crop, combed from the left part.
        normal += .135*np.sin(.91*p[:, 0:1]-.28*p[:, 2:3]+.1*p[:, 1:2])*[1, .1, -.25]
        normal /= np.maximum(.001, np.linalg.norm(normal, axis=1)[:, None])
    triangles = np.array([t.vertices[:] for t in mesh.loop_triangles])
    tex = np.zeros((len(p), 2))
    tangent = np.zeros((len(p), 4))
    tangent[:, 0] = tangent[:, 3] = 1
    if coords is not None:
        mesh.calc_tangents()
        loops = np.array([t.loops[:] for t in mesh.loop_triangles])
        st = np.array([d.uv[:] for d in mesh.uv_layers.active.data])
        # Split only where the UV chart changes.
        keys = np.column_stack((triangles.ravel(), st[loops.ravel()].round(6)))
        _, first, inv = np.unique(keys, axis=0, return_index=True, return_inverse=True)
        v = triangles.ravel()[first]
        p, normal, columns = p[v], normal[v], columns[v]
        idx = loops.ravel()[first]
        tex = st[idx]
        tangent = np.array([(*mesh.loops[int(i)].tangent, mesh.loops[int(i)].bitangent_sign) for i in idx])
        triangles = inv.reshape(-1, 3)
    chunks[name].append((inside, np.column_stack((p, normal, tex, tangent, columns)), triangles))
    bpy.data.meshes.remove(mesh)


def cut(name, mask, p, tint, w, limit, *, textured=False, inside=False, strands=False):
    select = mask[faces].sum(1) >= 2
    v, index = np.unique(faces[select], return_inverse=True)
    surface(name, p[v], index.reshape(-1, 3), tint if isinstance(tint, int) else tint[v],
            w if isinstance(w, str) else w[v], limit, uv[select] if textured else None,
            inside, strands)


def normals(p):
    a, b, c = p[faces].transpose(1, 0, 2)
    n = np.zeros_like(p)
    cross = np.cross(b-a, c-a)
    for i in range(3):
        np.add.at(n, faces[:, i], cross)
    return n / np.maximum(.001, np.linalg.norm(n, axis=1)[:, None])


def smooth(points, steps, amount):
    edges = np.array([e.vertices[:] for e in source.edges])
    a, b = np.vstack((edges, edges[:, ::-1])).T
    degree = np.bincount(a, minlength=len(points))[:, None].clip(1)
    for _ in range(steps):
        avg = np.zeros_like(points)
        np.add.at(avg, a, points[b])
        points = mix(points, avg/degree, amount)
    return points


def skin():
    # Warm the ears, nose and lips. Cool the jaw in the beard area.
    w = weights(Neck=1-ramp(1540, 1600, h), Head=ramp(1540, 1600, h))
    tone = np.broadcast_to(colour(0xcb875e), rest.shape).copy()
    ear = ramp(74, 91, ax)*ramp(-65, -29, z)
    nose = ramp(-128, -158, z)*np.exp(-((h-1644)/22)**2-(ax/21)**2)
    cheek = np.exp(-((h-1640)/27)**2-((ax-43)/20)**2)*ramp(-60, -118, z)
    tone += (ear+nose+.43*cheek)[:, None]*[14, -24, -12]
    # Stubble follows the cheekbone, breaks around the lips and fades at
    # the neck. Vary coverage per vertex without changing the bake on reruns.
    jaw = ramp(1618, 1588, h-.69*ax)*ramp(1535, 1573, h)*ramp(-11, -88, z)
    moustache = np.exp(-((h-1618)/9)**2-(ax/26)**4)*ramp(-127, -140, z)
    grain = .3+.1*np.sin(4.63*x+1.22*z+3.18*h)
    tone = mix(tone, colour(0x513630), (grain*np.maximum(jaw, .9*moustache))[:, None])
    lip = np.exp(-((h-1606)/7)**2-(ax/25)**4)*ramp(-124, -140, z)
    tone = mix(tone, colour(0xac5243), .84*lip[:, None])
    neckline = seated.copy()
    neckline[:, 0] *= 1-.17*ramp(1560, 1490, h)
    cut('Skin', (h > 1488) & (ax < 66+(h>1560)*44), neckline, tone, w, 6130)
    for vertices, polygons in eyes:
        surface('Skin', apply(head, np.array(vertices)), polygons, 0xd2bdab, 'Head', 140)
    for s, tag in sides:
        # The MCP row is just outside the roll. Curl the actual four digits
        # around its cross section, retaining the pads and nail beds.
        mask = (ax > 345) & (side == s) & (h < 1027)
        forward = -z
        down = 885-h
        u = ramp(994, 877, h)
        mid = np.interp(h, [790, 812, 850, 877, 910, 953, 990, 1030],
                        [422, 426, 434, 436, 428, 416, 406, 390])
        mid += (s+1)*1.3 - ramp(65, 39, forward)*ramp(920, 854, h)*9
        knuckle = mix(22, 29, u) - 7*np.exp(-((h-927)/27)**2)
        arc = np.maximum(0, down)*.033
        r = knuckle+(ax-mid)*.94
        radial = r*np.cos(arc)
        depth = np.maximum(0, -down)*.75-r*np.sin(arc)
        across = (forward-mix(46, 78, u))*.90 - 12*(1-u)
        # Close the splay at the tips, bending on the inside of the rim.
        across = mix(across, across*.755-1, ramp(874, 820, h))
        # Oppose the thumb to the other fingers. The web lies on the near
        # face of the rim and the distal phalanx runs along its inner edge.
        thumb = ramp(77, 122, forward)*ramp(440, 415, ax)*ramp(878, 902, h)
        # The distal pad is beyond the web, including the outside of the nail.
        thumb = np.maximum(thumb, ramp(118, 137, forward)*ramp(861, 886, h))
        along = ramp(72, 165, forward)
        tx = 12 - 32*along + (ax-409)
        ty = 15 + (forward-83)*.59 + (h - (960-62*along))*.42
        tz = 44 - 24*along + (h - (960-62*along))*.99
        # The fleshy pad at the thumb base fills the near side of the palm.
        web = np.exp(-((h-937)/33)**2-((forward-83)/27)**2)
        radial -= 13*web*ramp(433, 396, ax)
        depth += 7*web
        radial = mix(radial, tx, thumb)
        depth = mix(depth, tz, thumb)
        across = mix(across, ty, thumb)
        # Radial contact is measured relative to the curved, raked leather.
        radius = np.hypot(radial, depth)
        push = np.maximum(1, 17.3/np.maximum(.001, radius))
        local = np.column_stack((s*(radial*push-across**2/304),
                                 across, depth*push + across*.034))
        palm = arms[s][3]
        p = apply(palm, local)
        sleeve = ramp(980, 1024, h)
        p = mix(p, seated, sleeve[:, None])
        curl = ramp(891, 838, h)*(1-thumb)
        w = weights(**{'Hand'+tag: 1-sleeve-curl, 'Twist'+tag: sleeve, 'Fingers'+tag: curl})
        tone = colour(0xc48057) + np.exp(-((h[:, None]-882)/17)**2)*[6, -12, -9]
        tone += ramp(914, 814, h)[:, None]*[5, -4, -4]
        tone -= np.exp(-((h[:, None]-1002)/21)**2)*[35, 34, 29]
        tone += (thumb*ramp(142, 173, forward))[:, None]*[10, 10, 12]
        tone += (ramp(14, -6, ax-mid)*ramp(970, 870, h))[:, None]*[4, 8, 9]
        cut('Skin', mask, p, tone, w, 3020, inside=True)


def patch(name, points, tint, bone, thickness=1.8):
    """A cut piece with a sharp, closed edge. Points wind towards the viewer."""
    p = np.array(points)
    n = unit(V(p[1]-p[0]).cross(V(p[2]-p[0])))
    m = len(p)
    surface(name, p, [list(range(m))], tint, bone)
    q = p - thickness*np.array(n)
    surface(name, q, [list(reversed(range(m)))], tint, bone)
    surface(name, np.vstack((p, q)), [(i+m, (i+1)%m+m, (i+1)%m, i) for i in range(m)], tint, bone)


def strip(name, path, radius, tint, bone, inside=False, count=6):
    p = []
    for i, center in enumerate(path):
        d = unit(V(path[min(i+1, len(path)-1)])-V(path[max(0, i-1)]))
        a = d.orthogonal().normalized() if not i else unit(d.cross(b))
        b = a.cross(d)
        for j in range(count):
            t = tau*j/count
            p.append(V(center) + radius*(a*cos(t)+b*sin(t)))
    f = []
    for i in range(len(path)-1):
        for j in range(count):
            k = (j+1)%count
            f.append([i*count+j, (i+1)*count+j, (i+1)*count+k, i*count+k])
    surface(name, p, f, tint, bone, inside=inside)


def haircut():
    # A close taper at the nape and temples, leaving a widow's peak.
    line = 1731 + 10*ramp(7, 46, ax) - 119*ramp(-94, 49, z)
    line -= 42*np.exp(-((z+59)/12)**2)*ramp(58, 74, ax)
    line += 15*np.exp(-((z+20)/19)**2)
    line += 18*ramp(27, 62, z)
    fade = ramp(-3, 38, h-line)
    origin = V((0, 889, -313))
    a, b, c = (seated-np.array(origin)).T
    angle = np.arctan2(b, -c)
    across = np.arctan2(a, np.hypot(b, c))
    volume = ramp(.27, .75, angle)*ramp(2.3, 1.1, angle)*ramp(1.07, .23, abs(across))
    crown = -1.7+4.6*ramp(0, 10, h-line)+fade*(2+4.9*volume)
    crop = seated + normals(seated)*crown[:, None]
    grain = .11*np.sin(x*.45-z*.22)+.06*np.cos(x*.29-z*.19)
    hair = colour(0x342017)*(1+grain[:, None])+(1-fade[:, None])*[61, 40, 27]
    cut('Hair', (h>line)&(ax<85), crop, hair, 'Head', 890, strands=True)

    # Arc the locks over the actual cranium. The two banks sweep away from
    # a side part, lifting over the forehead and lying flat at the crown.
    skull = BVHTree.FromPolygons(seated, faces[h[faces].min(1)>1610], all_triangles=True)
    locks, tints, quads = [], [], []
    for j, root in enumerate(np.linspace(-.93, .94, 22)):
        root += .013*cos(1.83*j)
        sign = -1 if root < .39 else 1
        sweep = -.50*(1-.76*abs(root))+.25*ramp(.01, .9, root)+.036*cos(2.25*j)
        lift = (17 if sign<0 else 13)*(1-.59*abs(root)) + 1.7*sin(4*j)
        start = .30+.14*abs(root)+.021*sin(5*j)
        for i, t in enumerate((0, .04, .10, .18, .3, .47, .68, .85, 1)):
            phi = mix(start, 2.43+.16*cos(j), t)
            turn = (sweep+.017*sign)*sin(pi*t**.72)
            for k, r in enumerate((-1, -.28, .32, 1)):
                beta = root*(1-.18*t)+turn + (.082+.016*sin(j))*r*(.64+.55*sin(pi*t**.63))
                ray = V((sin(beta), cos(beta)*sin(phi), -cos(beta)*cos(phi)))
                hit, normal, _, _ = skull.ray_cast(origin+ray*180, -ray)
                ridge = 1-.16*r*r
                length = lift*sin(pi*t**.62)**1.2*ridge
                height = -2 if i in (0, 8) else 4+length-1.45*abs(r)
                locks.append(hit+normal*height)
                shade = (.75+.07*sin(j*2.3)+.06*cos(i*.86+j))*(1-.25*r*r)
                tints.append(colour(0x65412d)*shade)
                if i and k:
                    v = len(locks)-1
                    quads.append((v-5, v-1, v, v-4))
    surface('Hair', locks, quads, tints, 'Head', strands=True)
    for s, _ in sides:
        # Wraparound tortoiseshell rim and smoke lenses.
        outline = [(5, 6), (8, 17), (29, 21), (55, 20), (68, 15),
                   (67, 4), (60, -12), (49, -18), (25, -18), (14, -12)]
        path = [(s*u, 873+v, -409+.005*u*u) for u, v in outline]
        if s < 0:
            path.reverse()
        patch('Glasses', path, 0x202b30, 'Head')
        strip('Glasses', path+[path[0]], 2.6, 0x271c17, 'Head')
        strip('Glasses', [(s*65, 885, -388), (s*72, 884, -366),
                          (s*75, 884, -314), (s*73, 871, -291)], 3.4, 0x231815, 'Head')
    strip('Glasses', [(-8, 881, -410), (0, 883, -414), (8, 881, -410)], 2.5, 0x473526, 'Head')


def hat():
    # Eight-gore tweed crown, folded ear flaps and the two peaks.
    n = 32
    rows = [(899, 86, 99), (909, 93, 108), (934, 94, 110),
            (961, 85, 99), (981, 66, 78), (995, 39, 45), (1000, 2, 3)]
    p, tint, f = [], [], []
    for i, (y, a, b) in enumerate(rows):
        for j in range(n):
            t = tau*j/n
            p.append((a*cos(t), y-8*sin(t)*(1-i/6), -310+b*sin(t)))
            tint.append(colour(0x685539 if j%4 == 0 else 0x837053))
            if i:
                k = (j+1)%n
                f.append(((i-1)*n+j, i*n+j, i*n+k, (i-1)*n+k))
    f.append(list(reversed(range(6*n, 7*n))))
    surface('Hat', p, f, tint, 'Head')
    for s, _ in sides:
        peak = [(76*cos(t), 904-12*s-9*sin(t), -310+s*(47+94*sin(t)))
                for t in np.linspace(0, pi, 14)]
        patch('Hat', peak[:: -s], 0x786345, 'Head', 5)
        flap = [(s*a, y, z) for a, y, z in [(100, 908, -353), (103, 917, -277),
                (100, 949, -271), (85, 978, -311), (99, 953, -354)]]
        patch('Hat', flap[::-s], 0x86704f, 'Head', 5)
        strip('Hat', flap+[flap[0]], 1.7, 0x624e36, 'Head')
        strip('Hat', [(s*86, 969, -311), (s*40, 997, -311), (0, 1003, -310),
                      (s*23, 1006, -299), (0, 1004, -310)], 3, 0x5b492e, 'Head')


def placket(y):
    # Inside fold and front depth, measured on the seated torso. Use the
    # same curve for the cloth edge, the facing and each button centre.
    depth = np.interp(y, [300, 360, 400, 470, 535, 600, 650, 690, 720, 752],
                        [-576, -570, -567, -545, -525, -503, -483, -459, -435, -400])
    return 10+45*ramp(542, 745, y), depth


def jacket():
    # Relax fine anatomy first. The shell and T-shirt come from the same
    # fabric pattern so their armholes and neckline register.
    base = smooth(seated, 5, .42)
    n = normals(base)
    shirt = base + n*6
    shirt[:, 0] *= .93
    tee = (h>939)&(h<1506)&(ax<73)&(z<-26)
    cut('Shirt', tee, shirt, 0xe3ddcb, 'Spine', 510)
    collar = BVHTree.FromPolygons(shirt, faces[tee[faces].sum(1)>=2], all_triangles=True)
    neckband = [collar.ray_cast((u, 734+.006*u*u, -500), (0, 0, 1))[0]
                for u in range(-45, 46, 5)]
    strip('Shirt', [(-59, 754, -395)]+neckband+[(59, 754, -395)], 2.3, 0xd4cbb8, 'Spine', count=5)
    jacket = base+n*(14-5*arm_share[:, None])
    # The shoulder seam drops away from the base of the neck. Ease the
    # excess across the deltoid and taper the sleeve to the wrist.
    cap = ramp(1250, 1428, h)*ramp(106, 221, ax)
    jacket[:, 1] -= cap*24
    jacket[:, 0] -= cap*side*23
    jacket[:, 2] += cap*(base[:, 2]+310)*-.106
    hem = ramp(1090, 969, h)*(1-arm_share)
    jacket += n*hem[:, None]*4
    pull = 4*np.sin(.095*h+.065*ax)*np.exp(-((h-1310)/60)**2)*ramp(55, 152, ax)
    fold = pull + (1-arm_share)*(2*np.sin(.055*ax+.012*h)+
            5*np.sin(h*.078+.027*ax)*np.exp(-((h-1040)/94)**2))
    # Keep back panels clear of the seat and stand the two front edges
    # away from the shirt. Draw the edge vertices to a clean opening.
    opening, _ = placket(jacket[:, 1])
    front = (z < -27)&(ax < 120)
    edge = ax-opening-6
    yoke = ramp(120, 210, ax)
    w = weights(Spine=(1-yoke)*(1-arm_share))
    wash = .09*np.cos(x*.057+h*.009)*(1-arm_share)
    visible = (h>994)&(h<1541)&(~front | (edge>0))
    for s, tag in sides:
        a, b, c = arms[s][:3]
        rows = side == s
        up, fore = unit(b-a), unit(c-b)
        d = (base-b) @ np.array(fore)
        along = mix((base-b) @ np.array(up), d, bend)
        hand = ramp(196, 262, d)*bend
        twist = ramp(32, 219, d)*bend
        for name, share in [('Collar', yoke*(1-arm_share)),
                            ('Upper', arm_share*(1-bend)),
                            ('Fore', arm_share*(bend-twist)),
                            ('Twist', arm_share*(twist-hand)),
                            ('Hand', arm_share*hand)]:
            w[:, joints.index(name+tag)] = share*rows
        circ = (base-b) @ np.array(unit(up.cross(fore)))
        inside = ramp(-.5, .7, n @ np.array(unit(fore-up)))
        creases = np.exp(-((along+7)/68)**2)*inside
        stack = np.exp(-((d-157)/48)**2)*bend
        # Oblique folds die out on the outside of the elbow. At the cuff
        # successive folds run in opposite directions under the placket.
        ripple = (5.6*np.sin(.149*along+.049*circ)+2*np.sin(.23*along-.04*circ))*creases
        ripple += (5.4*np.cos(.134*d-.036*circ)+2.9*np.sin(.207*d+.056*circ))*stack
        ripple += 1.6*np.sin(.072*circ+.033*along)*ramp(190, 115, along)
        fold += ripple*arm_share*rows
        wash += rows*arm_share*(.43*np.exp(-(along/75)**2)*(1-inside)+.032*ripple)
        sleeve = rows & (arm_share > .98) & (bend > .9)
        visible[sleeve] = d[sleeve] < 217
        # Turn back a cuff from the cross section of the actual wrist.
        # Two rows of topstitching and a folded lip keep the edge crisp.
        axis = unit(fore.cross(V((0, 1, 0))))
        high = fore.cross(axis)
        local = base[sleeve]-b
        near = local[abs(d[sleeve]-207)<22]
        radii = [np.percentile(abs(near @ np.array(v)), 98)+10 for v in (axis, high)]
        loops = []
        for t in np.arange(20)*tau/20:
            loops.append(axis*float(radii[0]*cos(t))+high*float(radii[1]*sin(t)))
        cuff = [(196, .74, 0x151d2a), (193, 1.04, 0x263956), (195, 1.08, 0x627487),
                (198, 1.08, 0x435976), (201, 1.07, 0x947954), (203, 1.065, 0x2c415d),
                (231, .91, 0x24354f), (233, .91, 0x967b59), (235, .91, 0x39516d),
                (238, .92, 0x627588), (239, .82, 0x1b2c42), (228, .72, 0x172439), (222, .50, 0x101620)]
        p, tint, f, cw = [], [], [], []
        for i, (t, scale, rgb) in enumerate(cuff):
            for j, v in enumerate(loops):
                p.append(b+fore*t+v*scale)
                # Wider overlap at the buttoned end of the cuff.
                seam = j == (6 if s>0 else 4)
                tint.append(colour(rgb)*(.72 if seam else 1))
                cw.append(mix(joint('Twist'+tag), joint('Hand'+tag), ramp(196, 262, t)))
                if i:
                    k = (j+1)%20
                    f.append(((i-1)*20+j, (i-1)*20+k, i*20+k, i*20+j))
        surface('Denim', p, f, np.array(tint), np.array(cw), inside=True)
        radial = unit(high-axis*s*.46)
        center = b+fore*216+radial*float(.99*max(radii)+1)
        across = fore.cross(radial)
        ring = [center+fore*(5*cos(t))+across*(5*sin(t)) for t in np.arange(10)*tau/10]
        button = [center+radial*2]+ring
        button_w = mix(joint('Twist'+tag), joint('Hand'+tag), ramp(196, 262, 216))
        surface('Denim', button, [(0, i+1, (i+1)%10+1) for i in range(10)],
                0xb6976c, button_w, inside=True)
    jacket += n*fold[:, None]
    # Project just the cut boundary onto the hem and the curved plackets.
    boundary = np.unique(faces[visible[faces].sum(1)==2])
    bottom = boundary[(h[boundary]<1020)&(arm_share[boundary]<.1)]
    jacket[bottom, 1] = 306 + (jacket[bottom, 2]+441)*.04
    jacket[bottom, 2] -= 9*ramp(-390, -510, jacket[bottom, 2])
    opening, depth = placket(jacket[:, 1])
    seam = boundary[front[boundary] & (abs(edge[boundary]) < 16)]
    jacket[seam, 0] = side[seam]*(opening[seam]+6)
    u = abs(jacket[:, 0])-opening
    facing = front*ramp(60, 18, u)*ramp(750, 706, jacket[:, 1])
    jacket[:, 2] = mix(jacket[:, 2], depth+4+.18*u, facing)
    jacket[:, 1] -= 12*ramp(715, 760, jacket[:, 1])*ramp(130, 78, ax)
    # Light wears into the high points of the twill and shoulder seams.
    saddle = np.exp(-((ax+.15*(h-1420)-174)/10)**2)*ramp(1280, 1380, h)
    saddle += .33*ramp(144, 174, ax)*ramp(211, 169, ax)*ramp(1280, 1380, h)
    wear = saddle + .72*front*ramp(39, 25, u)+.55*ramp(1060, 1000, h)*(1-arm_share)
    tint = colour(0x243858)*(1+wash[:, None])+wear[:, None]*[35, 37, 35]
    tint += np.maximum(0, wash[:, None])*[18, 18, 13]
    cut('Denim', visible, jacket, tint, w, 7000, textured=True)
    details(jacket, visible)


def details(p, mask):
    # Fold the collar back over its stand at the nape.
    band = []
    for t in np.linspace(-.86, pi+.86, 23):
        band.extend([(99*cos(t), 733, -307+100*sin(t)), (66*cos(t), 789, -310+75*sin(t))])
    surface('Denim', band, [(i,i+1,i+3,i+2) for i in range(0,len(band)-2,2)], 0x23374e, 'Spine')
    strip('Denim', band[1::2], 2.5, 0x53677a, 'Spine', count=4)
    underside = [(109*cos(t), 742, -295+63*sin(t)) for t in np.arange(32)*tau/32]
    surface('Denim', underside, [list(range(31,-1,-1))], 0x1e2d42, 'Spine')
    facing = []
    for t in np.linspace(-.73, pi+.73, 25):
        facing.extend([(112*cos(t), 749, -306+109*sin(t)),
                       (96*cos(t), 771, -306+98*sin(t)),
                       (67*cos(t), 790, -310+75*sin(t))])
    surface('Denim', facing, [(v, v+1, v+4, v+3) for v in range(72) if v%3<2],
            0x304663, 'Spine')
    strip('Denim', facing[::3], 1.6, 0x52657a, 'Spine', count=4)
    chest = BVHTree.FromPolygons(p, faces[mask[faces].sum(1)>=2], all_triangles=True)
    for s, _ in sides:
        def front(u, y, lift=5):
            pos = chest.ray_cast((s*u, y, -640), (0, 0, 1))[0]
            return (s*u, y, (pos.z if pos else -423)-lift)

        # One continuous turned placket, including the dark inside return.
        path, colors, faces_band = [], [], []
        profile = [(3, 12, 0x142438), (0, 1, 0x526883), (2, -1, 0x688099),
                   (5, -1, 0x354b6a), (23, 3, 0x2e4360), (27, 4, 0x475e76),
                   (28, 9, 0x1a2940)]
        n = len(profile)
        for i, y in enumerate([298, 344, 360, 400, 470, 535, 560, 600, 625, 650, 690, 720, 752]):
            u, depth = placket(y)
            for j, (du, dz, rgb) in enumerate(profile):
                path.append((s*(u+du), y, depth+dz))
                colors.append(colour(rgb))
                if i and j:
                    v = i*n+j
                    faces_band.append((v-n-1, v-1, v, v-n)[::s])
        surface('Denim', path, faces_band, colors, 'Spine')
        strip('Denim', path[5::n], .88, 0x897254, 'Spine', count=4)

        # Pick up the lower band from the fitted shell around both hips.
        hem, colors, panels = [], [], []
        for i, t in enumerate(np.linspace(.215, pi, 19)):
            direction = V((s*sin(t), 0, -cos(t)))
            for j, (y, lift, rgb) in enumerate([(298, 1, 0x152338), (301, 7, 0x536579),
                    (305, 7, 0x344968), (334, 6, 0x273b58), (338, 7, 0x465c74),
                    (341, 2, 0x1a2941)]):
                center = V((0, y, -441))
                hit = chest.ray_cast(V((0, max(y, 315), -441)), direction)[3]
                point = center+direction*((hit or 130)+lift)
                point.y += (point.z+441)*.04
                hem.append(point)
                colors.append(colour(rgb))
                if i and j:
                    v = i*6+j
                    panels.append((v-7, v-6, v, v-1)[::s])
        surface('Denim', hem, panels, colors, 'Spine')

        flap = [front(u, y, 12) for u, y in [(61, 622), (136, 626), (133, 602),
                                           (101, 587), (65, 598)]]
        patch('Denim', flap[::s], 0x3d536e, 'Spine', 5)
        strip('Denim', [front(u, 640+.08*u, 2.3) for u in range(68, 150, 10)],
              1.3, 0x65768a, 'Spine', count=4)

        # Turn the points down over the front. Keep the roll continuous
        # across the face of the collar, with a pressed free edge.
        rows = [((40, 790, -370), (68, 787, -340)),
                ((40, 774, -401), (90, 772, -372)),
                ((39, 753, -422), (98, 749, -398)),
                ((38, 724, -450), (99, 721, -428)),
                ((37, 697, -473), (91, 693, -461)),
                ((73, 660, -486), (76, 660, -485))]
        collar, facets = [], []
        for i, (a, b) in enumerate(rows):
            for j, r in enumerate((0, .32, .72, 1)):
                u, y, depth = V(a).lerp(V(b), r)
                collar.append((s*u, y, depth-(6 if i<5 else 0)*sin(pi*r)))
                if i and j:
                    v = 4*i+j
                    facets.append((v-5, v-4, v, v-1)[::s])
        surface('Denim', collar, facets, 0x374f6d, 'Spine')
        surface('Denim', [(a,b,c+4) for a,b,c in collar], [f[::-1] for f in facets],
                0x15263e, 'Spine')
        strip('Denim', collar[0::4]+collar[3::4][::-1], 1.6, 0x53677c, 'Spine', count=5)
        # Dark underside where the pressed edge lifts off the shoulder.
        lower = [(u, y-17, z+21) for u, y, z in collar[3::4]]
        edge = collar[3::4]+lower
        surface('Denim', edge, [(k, k+1, k+7, k+6)[::-s] for k in range(5)], 0x1b2e46, 'Spine')

        def snap(u, y, depth):
            patch('Denim', [(s*u+5*cos(t), y-5*sin(t), depth) for t in np.arange(8)*tau/8],
                  0xc6a576, 'Spine', 3)

        snap(101, 603, (flap[2][2]+flap[3][2]+flap[4][2])/3-6)
        if s == 1:
            for y in range(320, 658, 62):
                u, depth = placket(y)
                snap(u+14, y, depth-3)


def trousers():
    # Crease from the raised knee towards the inseam, bunch at the hip.
    base = smooth(seated, 8, .5)
    n = normals(base)
    # Offset the two legs slightly. Each fold has a raised lip and a shaded
    # valley. Stop it at the side or inseam before it wraps around the leg.
    def crease(center, slope, width, start, end):
        d = (h-center+slope*(ax-110)+side*6)/width
        return (np.exp(-d*d)-.68*np.exp(-(d-1.38)**2))*ramp(start, end, ax)

    front = ramp(20, -38, z)
    q = front*(5*crease(815, -.61, 19, 180, 72)
               + 4*crease(758, -.25, 15, 143, 55)
               + 3*crease(550, .48, 18, 180, 105))
    q += ramp(-64, 5, z)*(4*crease(830, .65, 18, 107, 173)
                           + 5*crease(454, -.53, 12, 82, 150)
                           + 3*crease(493, .28, 13, 95, 156))
    q += 3.6*crease(177, .78, 13, 77, 143)*ramp(-37, 20, z)
    p = base + n*(9+1.32*q[:, None])
    p[:, 1] -= ramp(745, 910, h)*16
    # Tuck the waistband up under the hem around the seat back.
    p[:, 1] += 81*ramp(908, 1000, h)*ramp(-545, -418, p[:, 2])
    p[:, 2] -= 22*ramp(928, 1000, h)*ramp(-502, -355, p[:, 2])
    p[:, 0] *= 1-.065*ramp(860, 980, h)

    p[:, 1] = np.maximum(p[:, 1], 94)
    # Square off the trouser opening perpendicular to the shin. Leave
    # some ease around the boot shaft and a narrow turned hem.
    cuff = ramp(227, 153, h)
    p[:, 0] += cuff*(p[:, 0]-101*side)*.18
    for s, _ in sides:
        center = V((101*s, 190, -1224))
        axis = unit(V((32*s, 175, 325)))
        distance = (p-np.array(center)) @ np.array(axis)
        edge = (side==s)&(h<172)
        p[edge] -= np.minimum(0, distance[edge])[:, None]*np.array(axis)
    tint = colour(0x756753)*(1+.044*q[:, None])
    cut('Trousers', (arm_share<.1)&(h<997)&(h>145), p, tint, 'Seat', 2640, inside=True)
    for s, _ in sides:
        boot(s)


def boot(s):
    # Section through the last, from the heel around the outside to the
    # toe and back along the instep. Each offset is in the local foot frame.
    outline = [(0, -31), (25, -27), (39, -9), (43, 34), (48, 90), (53, 133),
               (46, 167), (33, 188), (10, 202), (-18, 203), (-40, 192),
               (-51, 168), (-54, 134), (-44, 76), (-40, 13), (-31, -21)]
    frame = T((s*97, 170, -1260)) @ rx(1.08)
    p, tint, f = [], [], []
    n = len(outline)
    # Hard rubber outsole, welt, rounded leather toe and ankle shaft.
    for i, (y, width, length, rgb) in enumerate([
            (1, .94, .98, 0x151416), (5, 1, 1, 0x201e1b), (17, 1, 1, 0x231e1a),
            (19, 1.01, 1, 0x805f43), (22, .95, .98, 0x493327),
            (45, .94, .96, 0x4d3527), (68, .84, .88, 0x5e4130),
            (90, .88, .50, 0x493227), (129, .79, .25, 0x402d24),
            (184, .69, .21, 0x392821)]):
        for j, (u, v) in enumerate(outline):
            toe = max(0, (v-128)/77)**2
            height = y+7*toe-10*toe*(i==6)
            along = v*length-24*(1-length)
            point = frame @ V((s*u*width, height-105, -along))
            point.y = max(93, point.y)
            p.append(point)
            tint.append(colour(rgb))
            if i:
                k = (j+1)%n
                f.append(((i-1)*n+j, (i-1)*n+k, i*n+k, i*n+j)[::s])
    f.extend([list(range(n))[::-s], list(range(9*n, 10*n))[::s]])
    surface('Trousers', p, f, tint, 'Seat', inside=True)


# Bake output
skin()
haircut()
hat()
jacket()
trousers()


def combine(name):
    # Cockpit triangles form a prefix. The shader can draw that range from
    # the same vertex buffer without a second copy of the sleeves or hands.
    vertices, indices, count = [], [], 0
    for inside, v, t in chunks[name]:
        if name == 'Denim' and len(t)>2000:
            inside = v[t, 15+joints.index('UpperL'):].sum(2).mean(1) > .47
        indices.append((np.broadcast_to(inside, len(t)), t+count))
        vertices.append(v)
        count += len(v)
    mask = np.concatenate([m for m, _ in indices])
    t = np.vstack([tri for _, tri in indices])
    return np.vstack(vertices), np.vstack((t[mask], t[~mask])), int(mask.sum())*3


def occlusion(parts):
    p, t, start = [], [], 0
    for name, (v, f, _) in parts.items():
        if name != 'Hat':
            p.extend(v[:, :3])
            t.extend(f+start)
            start += len(v)
    bvh = BVHTree.FromPolygons(p, t, all_triangles=True)
    rays = []
    for i in range(20):
        z = (i+.5)/20
        r = sqrt(1-z*z)
        rays.append((cos(2.4*i)*r, sin(2.4*i)*r, z))
    for name, (v, f, _) in parts.items():
        if name in ('Hat', 'Glasses'):
            continue
        shade = np.ones(len(v))
        for i, row in enumerate(v):
            n = V(row[3:6])
            a = unit(n.orthogonal())
            b = a.cross(n)
            pos = V(row[:3])+n*.9
            for x, y, z in rays:
                d = bvh.ray_cast(pos, a*x+b*y+n*z, 85)[3]
                if d is not None:
                    shade[i] -= .034*(1-d/85)
        if name == 'Denim':
            atlas(v, f, shade)
        else:
            v[:, 12:15] *= shade[:, None]


def png(filename, pixels):
    def block(kind, data):
        return struct.pack('>I', len(data))+kind+data+struct.pack('>I', zlib.crc32(kind+data))
    data = b''.join(b'\0'+row.tobytes() for row in pixels.astype('B'))
    header = struct.pack('>IIBBBBB', 1024, 1024, 8, 2 if pixels.ndim==3 else 0, 0, 0, 0)
    (OUT/filename).write_bytes(b'\x89PNG\r\n\x1a\n'+block(b'IHDR', header)
                               +block(b'IDAT', zlib.compress(data, 9))+block(b'IEND', b''))


def atlas(v, faces, shade):
    # Rasterize the posed folds and short-range visibility into the original
    # UV islands. Bleed the shadow across each border for the lower mip levels.
    image = np.zeros((1024, 1024))
    st = v[:, 6:8]*1024-.5
    shade *= .92+.045*v[:, 4]
    # Flat-felled sleeve seam. Measure distance on the posed cloth and
    # bake it in UV space, so it bends with exactly the weights of the elbow.
    seam = np.full(len(v), 90.)
    for s, tag in sides:
        _, b, c, _, n = arms[s]
        sleeve = v[:, 15+joints.index('Upper'+tag):15+joints.index('Hand'+tag)].sum(1)
        points = v[:, :3] - np.array(b)
        axis = np.array(unit(c-b))
        cross = np.cross(axis, np.array(n))
        d = points @ axis
        inner = points @ np.array(n)*s
        top = points @ cross
        line = inner-.5*top
        keep = (sleeve>.4)&(top>0)&(d>15)
        seam[keep] = line[keep]
    for triangle in faces:
        coords = st[triangle]
        a, b, c = coords
        u, w = b-a, c-a
        det = u[0]*w[1]-u[1]*w[0]
        if abs(det) < 1e-6:
            continue
        x0, y0 = np.maximum(0, np.ceil(coords.min(0)).astype(int))
        x1, y1 = np.minimum(1024, np.ceil(coords.max(0)).astype(int))
        y, x = np.mgrid[y0:y1, x0:x1]
        s = ((x-a[0])*w[1]-(y-a[1])*w[0])/det
        t = (u[0]*(y-a[1])-u[1]*(x-a[0]))/det
        zone = (s>=0)&(t>=0)&(s+t<=1)
        l, m, n = shade[triangle]
        value = l+(m-l)*s[zone]+(n-l)*t[zone]
        if (abs(seam[triangle])<80).all():
            l, m, n = seam[triangle]
            distance = abs(l+(m-l)*s[zone]+(n-l)*t[zone])
            value += .17*np.exp(-((distance-4)/1.7)**2)-.22*np.exp(-(distance/2.1)**2)
        image[y[zone], x[zone]] = value
    for _ in range(5):
        image = np.where(image>0, image, np.maximum.reduce(
            [np.roll(image, k, axis=j) for j in (0, 1) for k in (-1, 1)]))
    y, x = np.mgrid[:1024, :1024]
    twill = np.sin((x+y)*pi/2)*np.cos(pi*y)
    weave = .5*np.cos(x*pi)+.5*twill
    image[image==0] = 1
    png('driver_denim.png', (image*246+weave*2).clip(0, 255))
    png('driver_weave.png', np.stack((128+7*twill, 128+6*weave,
                                     255-1.4*twill**2), axis=2))
    v[:, 12:15] *= np.where(np.all(st==-.5, axis=1), shade, 1)[:, None]


def export(parts):
    def matrix(m):
        a = np.array(m)
        a[:3, 3] *= .001
        return a.T.ravel().tolist()

    header = dict(steering=car['steering'], rake=car['rake'],
                  bones={name: matrix(bind[name]) for name in joints}, parts=[])
    data = bytearray()
    total = 0
    for name, (v, f, inside) in parts.items():
        print(name, len(v), 'vertices', len(f), 'triangles', inside//3, 'inside')
        total += len(f)
        header['parts'].append(dict(name=name, vertices=len(v), indices=f.size, inside=inside))
        floats = v[:, :12].astype('<f')
        floats[:, :3] *= .001
        # Scene's interleaved stream with byte colours and four byte influences.
        # Quantize by cumulative rounding so the sum is always exactly 255.
        w = v[:, 15:].clip(0)
        ids = np.argsort(-w, axis=1)[:, :4]
        weights = np.take_along_axis(w, ids, axis=1)
        assert np.all(weights.sum(1)>.9)
        cumulative = (weights.cumsum(1)*255/weights.sum(1)[:, None]).round()
        packed = np.diff(cumulative, prepend=0, axis=1)
        colors = np.column_stack((v[:, 12:15].clip(0, 255), np.full(len(v), 255)))
        data.extend(np.column_stack((floats.view('B'), colors, ids, packed)).astype('B').tobytes())
        data.extend(f.astype('<u2').tobytes())
        data.extend(bytes(-len(data)%4))
    meta = json.dumps(header, separators=(',', ':')).encode()
    meta += b' '*(-len(meta)%4)
    assert total < 30000
    print(total, 'triangles', len(data), 'stream bytes')
    (OUT/'driver.bin').write_bytes(struct.pack('<I', len(meta))+meta+data)


def preview(parts, directory):
    directory.mkdir(parents=True, exist_ok=True)
    scene = bpy.context.scene
    scene.render.engine = 'CYCLES'
    scene.cycles.samples = 4
    scene.cycles.use_denoising = True
    scene.render.resolution_percentage = 100
    scene.render.resolution_x = 850
    scene.render.resolution_y = 850
    scene.render.image_settings.file_format = 'PNG'
    scene.world = bpy.data.worlds.new('Studio')
    scene.render.film_transparent = False
    scene.world.color = (.39, .42, .47)
    for name, (v, f, _) in parts.items():
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(v[:, :3]*.001, [], f)
        mesh.polygons.foreach_set('use_smooth', np.ones(len(f), dtype=bool))
        attr = mesh.color_attributes.new('Albedo', 'FLOAT_COLOR', 'POINT')
        rgb = (v[:, 12:15]/255)**2.2
        attr.data.foreach_set('color', np.column_stack((rgb, np.ones(len(v)))).astype('f').ravel())
        mat = bpy.data.materials.new(name)
        if bpy.app.version < (5, 0, 0):
            mat.use_nodes = True
        nodes = mat.node_tree.nodes
        bsdf = nodes.get('Principled BSDF')
        bsdf.inputs['Roughness'].default_value = {'Skin': .55, 'Glasses': .16}.get(name, .96)
        color = nodes.new('ShaderNodeVertexColor')
        color.layer_name = 'Albedo'
        mat.node_tree.links.new(color.outputs[0], bsdf.inputs[0])
        mesh.materials.append(mat)
        obj = link(name, mesh)
        if name == 'Hat':
            cap = obj
            cap.hide_render = True
    focus = V((0, .54, -.68))
    for pos, energy in [((-2, 3, -3), 182), ((1, 2, .3), 65)]:
        light = link('Softbox', bpy.data.lights.new('Softbox', 'AREA'))
        light.data.energy, light.data.shape, light.data.size = energy, 'DISK', 2.1
        light.location = pos
        light.rotation_euler = (focus-V(pos)).to_track_quat('-Z', 'Y').to_euler()
    cam = scene.camera = link('Turntable', bpy.data.cameras.new('Turntable'))
    cam.data.type, cam.data.ortho_scale = 'ORTHO', 1.63
    for i, name in enumerate(('front', 'right', 'back', 'left', 'hat')):
        if name == 'hat':
            i, focus = .42, V((0, .796, -.35))
            cam.data.ortho_scale = .55
            cap.hide_render = False
        cam.location = focus+V((sin(i*pi/2)*3, .54, -cos(i*pi/2)*3))
        direction = unit(cam.location-focus)
        right = unit(V((0, 1, 0)).cross(direction))
        cam.rotation_euler = Matrix((right, direction.cross(right), direction)).transposed().to_euler()
        scene.render.filepath = str((directory/(name+'.png')).resolve())
        bpy.ops.render.render(write_still=True)


parts = {name: combine(name) for name in chunks}
occlusion(parts)
export(parts)
if len(args)>1:
    preview(parts, Path(args[1]))
