"""Blender modelling tools. Metres, +X east, +Y local north, Z up."""
from math import cos, sin, tau
from mathutils import Vector
import bpy

# Eight columns in paint.py. Keep similar colours together at the mip tail.
(ORANGE, SHADE, SUN, OXIDE, BRICK, TILE, RED, BEACON,
 CONCRETE, STONE, GRANITE, ROAD, IRON, BLACK, WHITE, SODIUM,
 WALL, CREAM, PLASTER, SAND, GOLD, BRASS, WOOD, CEDAR,
 GLASS, BLUE, CYAN, MINT, NAVY, SLATE, WINDOW, LENS,
 ROCK, EARTH, GRASS, FOAM, FUR, PUP, PINE, LEAF,
 OFFICE, TINT, GRID, HOTEL, CELLS, BOARD, RIVET, STRIPE,
 YELLOW, TEAL, CORAL, MAROON, SEA, ALUMINIUM, IVORY, DARK,
 SIGN, DIAL, PLAQUE, SURF, LIGHT, RUST, CHALK, PANEL) = range(64)
(LIMESTONE, CHARCOAL, AQUA, CLAY, QUARTZ, SILVER, STEEL, SKY,
 OCHRE, STUCCO, JADE, PASTEL, SHINGLE, ZINC, MORTAR, TAR,
 MOSS, LICHEN, CYPRESS, SUCCULENT, RUSSET, PINK, POLLEN, SHALE,
 CLIFF, SIENNA, BASALT, SCHIST, WET, DUNE, MIST, SPRAY) = range(64,96)


class Model:
    def __init__(self, level):
        self.near = level == 0
        self.detail = level < 2
        self.vertices, self.faces, self.paint, self.blocks = [], [], [], []
        self.index = {}

    def face(self, mat, *points):
        face = []
        for p in points:
            key = tuple(round(x, 5) for x in p)
            if key not in self.index:
                self.index[key] = len(self.vertices)
                self.vertices.append(key)
            if self.index[key] not in face:
                face.append(self.index[key])
        if len(face) >= 3:
            self.faces.append(face)
            self.paint.append(mat)

    def solid(self, ring, lo, hi):
        if self.near:
            self.blocks.append([lo, hi, *[a for x, y, *_ in ring for a in (x, -y)]])

    def skin(self, mat, bottom, top, caps=True, solid=False):
        for i, b in enumerate(bottom):
            self.face(mat, bottom[i-1], b, top[i], top[i-1])
        if caps:
            for r in (list(reversed(bottom)), top):
                if len(r) <= 4:
                    self.face(mat, *r)
                else:
                    for i in range(2, len(r)):
                        self.face(mat, r[0], r[i-1], r[i])
        if solid:
            self.solid(bottom, min(p[2] for p in bottom), max(p[2] for p in top))

    def box(self, mat, x, y, z, w, d, h, *, turn=0, taper=1, solid=False):
        """z is the sill. turn is mathematical (counterclockwise)."""
        def ring(t, scale):
            return [(x + scale*(a*cos(turn)-b*sin(turn)),
                     y + scale*(a*sin(turn)+b*cos(turn)), t)
                    for a, b in ((-w/2, -d/2), (w/2, -d/2), (w/2, d/2), (-w/2, d/2))]
        self.skin(mat, ring(z, 1), ring(z+h, taper), solid=solid)

    def profile(self, mat, x, y, sections, n=12, *, aspect=1, solid=False, turn=0):
        """Lathe from (height, radius) pairs, optionally one finish per course."""
        angles = [turn + tau*i/n for i in range(n)]
        rings = [[(x+r*cos(a), y+r*sin(a)*aspect, z) for a in angles]
                 for z, r in sections]
        for i, (p, q) in enumerate(zip(rings, rings[1:])):
            self.skin(mat[i] if isinstance(mat, list) else mat, p, q, False)
        for i, r in enumerate((rings[0][::-1], rings[-1])):
            c = mat[-1 if i else 0] if isinstance(mat, list) else mat
            if sections[-1 if i else 0][1] > 0:
                for j in range(2, n):
                    self.face(c, r[0], r[j-1], r[j])
        if solid:
            self.solid(rings[0], sections[0][0], sections[-1][0])

    def rod(self, mat, p, q, width, sides=4, end=None, caps=False):
        p, q = Vector(p), Vector(q)
        axis = (q-p).normalized()
        u = axis.cross(Vector((0, 0, 1) if abs(axis.z) < .98 else (0, 1, 0))).normalized()
        v = axis.cross(u)
        def ring(o, w):
            scale = w / (2*cos(tau/(2*sides))) if sides == 4 else w/2
            return [o + (u*cos(a) + v*sin(a))*scale
                    for a in ((i+.5)*tau/sides for i in range(sides))]
        self.skin(mat, ring(p, width), ring(q, end or width), caps)

    def blender(self, name):
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(self.vertices, [], self.faces)
        mesh.update()
        assert len(mesh.polygons) == len(self.paint) and mesh.polygons
        return mesh
