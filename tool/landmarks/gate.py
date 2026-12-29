"""Golden Gate. Dimension and survey references in README.md."""
from math import sqrt, pi
from mesh import *

HALF = 640.08
BAY = 15.24
END = HALF + 22.5*BAY


def deck(y):
    # 1992 survey, quadratic crest and tangent through the approaches.
    a = abs(y)
    return 82.57 - 7.57*(min(a, HALF)/HALF)**2 - .02365*max(0, a-HALF)


def cable(y):
    # Normalise the hyperbolic centre to the saddles and the published sag.
    # End spans have a separate parabolic profile down to the tie-downs.
    a = abs(y)
    if a <= HALF:
        return 83 + 144*(sqrt(1 + .21*(a/HALF)**2)-1)/.1
    t = (END-a)/(END-HALF)
    return 74 + 153*t - 21*t*(1-t)


def tower(m, y):
    b, r = m.box, m.rod
    m.profile(GRANITE, 0, y, [(-5, 27), (9, 26), (13, 24)], 16, aspect=.51, solid=True)
    for s in [-1, 1]:
        x = s*13.7
        # Receding shafts, the exposed cell webs and their darker returns.
        for i, (z, h, width, depth) in enumerate([
                (13, 61, 9.2, 16), (74, 49, 7.35, 12.5), (123, 39, 6.9, 11.6),
                (162, 33, 6.55, 10.8), (195, 30, 6, 10)]):
            b(ORANGE, x, y, z, width, depth, h, solid=True)
            if m.detail:
                for side in [-1, 1]:
                    for dx in [-.37, 0, .37]:
                        b(SUN if dx else ORANGE, x+dx*width, y+side*depth/2,
                          z, width*.12, .48, h)
                    b(SHADE, x+side*width/2, y, z, .18, depth*.45, h)
                    if m.near:
                        for dx in [-.21, .21]:
                            b(RIVET, x+dx*width, y+side*(depth/2+.03), z,
                              width*.17, .1, h)
        b(ORANGE, x, y, 225, 5.5, 8, 2, taper=.76)
        b(BEACON, x, y, 227, 1.15, 1.15, 1.15)
        if m.detail:
            for side in [-1, 1]:
                b(OXIDE, x, y+side*7, 74, 7.5, 1.65, 3.6, taper=.84)
                b(SUN, x, y+side*7, 77.6, 7.1, 1.6, .3)
    for i, (z, h) in enumerate([(24, 2.4), (50, 2.4), (69, 5),
                                  (111, 10), (151, 10), (185, 8), (215, 8)]):
        depth = 9.6-i*.7
        b(ORANGE, 0, y, z, 21.7, depth, h)
        if z > 80:
            for s in [-1, 1]:
                for j in range(3):
                    b(ORANGE, s*(9.55-j*.96), y, z-4+j*1.32, 2.4, depth, 4-j*1.32)
                if m.detail:
                    b(SHADE, 0, y+s*depth/2, z+h*.2, 17.9, .14, .61*h)
                    for a in (z+.3, z+h-.62):
                        b(SUN, 0, y+s*depth/2, a, 21.4, .44, .3)
                    for x in range(-8, 9, 2):
                        b(ORANGE, x, y+s*(depth/2+.14), z+h*.16, .22, .33, h*.7)
        elif z < 60:
            for s in [-1, 1]:
                r(ORANGE, (s*11, y, z+h), (-s*11, y, min(68, z+26)), 1.5)


def suspension(m, s):
    x = 13.7*s
    r = m.rod
    for a, b, n in [(-END, -HALF, 23), (-HALF, HALF, 84), (HALF, END, 23)]:
        # Bands every 50 ft. One half bay at each tie-down.
        ys = [a+i*BAY for i in range(n)] + [b]
        if a == -END:
            ys = [a] + [b-i*BAY for i in reversed(range(n))]
        for i, (p, q) in enumerate(zip(ys, ys[1:])):
            r(ORANGE, (x, p, cable(p)), (x, q, cable(q)),
              .924 if m.detail else 1.44, 8 if m.near else 4)
            if i and (m.detail or i % 3 == 0):
                # The pair straddles the cable and lands on the same floor beam.
                for dx in ([-.41, .41] if m.near else [0]):
                    r(SHADE, (x+dx, p, deck(p)-.15), (x+dx, p, cable(p)),
                      .155 if m.near else .26 if m.detail else .48)
                if m.near:
                    r(OXIDE, (x, p-.36, cable(p-.36)), (x, p+.36, cable(p+.36)),
                      1.09, 8, caps=True)
            if m.detail:
                ex = s*13.05
                for z in (-7.6, -.84):
                    r(ORANGE, (ex, p, deck(p)+z), (ex, q, deck(q)+z), .63)
                for j in range(2):
                    y0 = p+j*(q-p)/2
                    y1 = y0+(q-p)/2
                    r(ORANGE, (ex, y0, deck(y0)-.82), (ex, y0, deck(y0)-7.6), .37)
                    r(ORANGE, (ex, y0, deck(y0)-(.8 if j else 7.6)),
                      (ex, y1, deck(y1)-(7.6 if j else .8)), .42)
                r(SHADE, (0, p, deck(p)-7.6), (ex, p, deck(p)-7.6), .48)


def roadway(m):
    n = 176 if m.detail else 44
    for i in range(n):
        p = -1320+2760*i/n
        q = -1320+2760*(i+1)/n
        def strip(x, w, z, h, mat):
            def ring(y):
                t = deck(y)+z
                return [(x-w/2, y, t), (x-w/2, y, t+h),
                        (x+w/2, y, t+h), (x+w/2, y, t)]
            m.skin(mat, ring(p), ring(q), False)
        # The live road's own surface and markings sit just above this slab.
        strip(0, 27.4, -1.08 if m.detail else -6, .91 if m.detail else 5.83, ROAD)
        if not m.detail:
            continue
        for s in [-1, 1]:
            strip(11.4*s, 4.5, -.43, .64, CONCRETE)
            strip(9.27*s, .22, .21, .62, ORANGE)
            strip(13.32*s, .16, .25, .22, OXIDE)
            if m.near:
                # Open balustrade. Two-sided slats share the same sill and cap.
                for j in range(28):
                    y = p+(q-p)*j/28
                    h = deck(y)
                    x = s*13.32
                    m.face(ORANGE, (x,y,h+.46), (x,y+.1,h+.46),
                           (x,y+.1,h+1.51), (x,y,h+1.51))
            else:
                for z in (.66, .97, 1.27):
                    strip(13.32*s, .14, z, .1, ORANGE)
            strip(13.33*s, .24, 1.49, .13, SUN)
            if m.near:
                strip(9.37*s, .14, .99, .16, SUN)
                for j in range(4):
                    y = p+(q-p)*j/4
                    m.box(ORANGE, 9.38*s, y, deck(y)+.22, .16, .16, .83)
            if i % 4 == 0:
                x, z = s*10.05, deck(p)
                m.rod(ORANGE, (x, p, z), (x, p, z+8.4), .28, end=.16)
                m.rod(ORANGE, (x, p, z+7.65), (x-s*2, p, z+9), .16)
                m.box(OXIDE, x-s*2, p, z+8.89, 1.6, .49, .25)
                m.box(SODIUM, x-s*2.15, p, z+8.72, 1.05, .44, .2)
                m.box(ORANGE, x, p, z, .56, .56, 1.7, taper=.6)


def approaches(m):
    for s in [-1, 1]:
        y = s*END
        for side in [-1, 1]:
            x = side*14.7
            m.box(STONE, x, y, -4, 12, 24, 85, taper=.76, solid=True)
            m.box(CONCRETE, x, y, 81, 8, 17, 2)
            m.rod(ORANGE, (side*13.7, y, cable(y)), (side*13.7, y+s*72, 42), 1.16)
            m.box(GRANITE, x, y+s*69, -4, 11, 53, 68, solid=True)
            if m.detail:
                for dx in [-2.8, 0, 2.8]:
                    m.box(CREAM, x+dx, y-s*10, 56, .75, 1.6, 24)
    # The arch spanning the masonry fort. Its crown nearly touches the truss.
    for side in [-1, 1]:
        x = side*11
        def arch(t):
            return (x, -1051+t*49, 53-33*t*t)
        for j in range(-10, 10):
            a, b = arch(j/10), arch((j+1)/10)
            m.rod(ORANGE, a, b, 2.6)
            m.rod(ORANGE, a, (x, a[1], deck(a[1])-1), .68)
        for y in (-1100, -1002, -1160, -1212, -1274, 1046, 1112, 1178, 1244, 1310, 1376):
            m.box(ORANGE, x, y, 1, 2.3, 3, deck(y)-2, solid=True)
            if m.detail:
                for z in range(8, int(deck(y)-14), 14):
                    m.rod(SHADE, (x,y,z), (-x,y,z+14), .81)
                    m.rod(ORANGE, (x,y,z), (0,y,z), .93)
    if m.detail:
        for x in (-12.9, 12.9):
            for a,b in ((-1320,-END),(END,1440)):
                for j in range(24):
                    p, q = a+(b-a)*j/24, a+(b-a)*(j+1)/24
                    m.rod(ORANGE,(x,p,deck(p)-6),(x,q,deck(q)-6),.62)
                    m.rod(ORANGE,(x,p,deck(p)-6),(x,(p+q)/2,deck(p)-1),.49)
                    m.rod(ORANGE,(x,q,deck(q)-6),(x,(p+q)/2,deck(p)-1),.49)
    for y in (-1076, -1026):
        m.box(BRICK, 3, y, 4, 78, 12, 15, solid=True)
    for x in (-30, 36):
        m.box(BRICK, x, -1051, 4, 12, 42, 15, solid=True)
    for j in range(4):
        m.box(STONE, 3, -1051, 7+4*j, 79, 63, .32)
        if m.detail:
            for x in (-36, 42):
                for i in range(14):
                    m.box(BLACK, x, -1078+4*i, 4.8+4*j, .45, 1.6, 1.62)
            for i in range(17):
                m.box(BLACK, -29+4*i, -1020, 4.8+4*j, 1.5, .35, 1.62)
    m.profile(IRON, 26, -1028, [(19, 2.2), (24, 2), (25, 2.5), (27, 1.6), (29, 0)], 10)


def toll(m):
    y = -1499
    z = deck(y)
    m.box(ORANGE, 0, y, z+5.3, 56, 9, 1.5)
    m.box(SUN, 0, y, z+6.8, 57, 10, .31)
    for x in (-26, -21, -16, -11, 11, 16, 21, 26):
        m.box(STONE, x, y, z-.6, 1.75, 12, .81, solid=True)
        m.box(ORANGE, x, y, z, 1.36, 4, 5.4, solid=True)
        m.box(GLASS, x, y, z+1, 1.41, 4.1, 1.25)
    for x in range(-24, 26, 4):
        m.box(SODIUM, x, y+3.9, z+5.1, 1.4, .66, .26)
    m.rod(OXIDE, (0, y, z+8), (0, y+4.6, z+8), 4.1, 20, caps=True)
    m.face(DIAL, (1.88, y+4.65, z+6.12), (-1.88, y+4.65, z+6.12),
           (-1.88, y+4.65, z+9.88), (1.88, y+4.65, z+9.88))


def footprints():
    # The town survey also treats the concrete tower bases, anchorages,
    # approach piers, Fort Point and Lime Point as ordinary houses. Cover
    # their lot centres, preserving the unrelated shore and plaza buildings.
    # Coordinates are east and south, transformed by the same fitted deck.
    lots = [(0,-640,46,28),(0,640,46,28),(75,-636,16,21),
            (0,-1036,50,122),(0,984,44,28),(0,1098,44,26),
            (0,1152,46,105),(30,1027,84,78)]
    return [[x-w/2,z-d/2,x+w/2,z-d/2,x+w/2,z+d/2,x-w/2,z+d/2]
            for x,z,w,d in lots]


def lime_point(m):
    # L-shaped former fog signal station at the foot of the north tower.
    for x,y,w,d in [(72.5,638,5.6,8.1),(77.7,633.8,5.9,13.6)]:
        m.box(GRANITE,x,y,-2,w+.9,d+.9,7,turn=.205,solid=True)
        m.box(PLASTER,x,y,5,w,d,3.6,turn=.205,solid=True)
        m.box(IRON,x,y,8.6,w+.39,d+.39,.29,turn=.205)
    if m.detail:
        for i in range(3):
            m.box(DARK,81.53-i*.78,630.6+i*3.8,6,.22,1.51,1.5,turn=.205)
        m.rod(IRON,(79,629,8.76),(79,629,12),.22)
        m.box(LENS,79,629,12,.75,.75,.55)


def gate(m):
    for s in (-1, 1):
        tower(m, s*HALF)
        suspension(m, s)
    roadway(m)
    approaches(m)
    toll(m)
    lime_point(m)
    # Barrier volumes, divided into short chords to follow the live route.
    for s in (-1, 1):
        for y in range(-1320, 1440, 40):
            m.solid([(s*9.16,y),(s*9.39,y),(s*9.39,y+40),(s*9.16,y+40)],
                    deck(y+20)-.7,deck(y+20)+1.3)
