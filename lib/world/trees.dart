import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

export 'tree_data.dart' show TreeSpecies;

/// Low-level mesh accumulator producing clean CCW-wound MeshGeometry.
class _MeshAcc {
  final pos = <double>[];
  final nor = <double>[];
  final uv0 = <double>[];
  final uv1 = <double>[];
  final idx = <int>[];

  int addVert(
    double x,
    double y,
    double z,
    double nx,
    double ny,
    double nz,
    double u0,
    double v0,
    double u1,
    double v1,
  ) {
    final k = pos.length ~/ 3;
    pos.addAll([x, y, z]);
    nor.addAll([nx, ny, nz]);
    uv0.addAll([u0, v0]);
    uv1.addAll([u1, v1]);
    return k;
  }

  void tri(int a, int b, int c) => idx.addAll([a, b, c]);

  void quad(int a, int b, int c, int d) {
    idx.addAll([a, b, c, a, c, d]);
  }

  /// Adds a tapered multi-segment 3D tube along [pts] with radii [radii].
  void tube(
    List<vm.Vector3> pts,
    List<double> radii,
    int sides,
    double materialKind, {
    double vScale = 2.5,
  }) {
    final rings = <List<int>>[];
    var dist = 0.0;
    vm.Vector3 prevSide = vm.Vector3(1, 0, 0);
    for (var s = 0; s < pts.length; s++) {
      final p = pts[s];
      if (s > 0) dist += (p - pts[s - 1]).length;
      final tang = s == 0
          ? (pts[1] - pts[0]).normalized()
          : (s == pts.length - 1
                ? (pts[s] - pts[s - 1]).normalized()
                : (pts[s + 1] - pts[s - 1]).normalized());
      var side = prevSide - tang * prevSide.dot(tang);
      if (side.length2 < 1e-5) {
        final ref = tang.y.abs() < 0.9
            ? vm.Vector3(0, 1, 0)
            : vm.Vector3(1, 0, 0);
        side = tang.cross(ref);
      }
      side.normalize();
      prevSide = side;
      final binorm = tang.cross(side)..normalize();
      final r = radii[s];
      final ring = <int>[];
      for (var i = 0; i <= sides; i++) {
        final a = i * math.pi * 2 / sides;
        final ca = math.cos(a), sa = math.sin(a);
        final n = (side * ca + binorm * sa)..normalize();
        final v = p + n * r;
        ring.add(
          addVert(
            v.x,
            v.y,
            v.z,
            n.x,
            n.y,
            n.z,
            i / sides,
            dist * vScale,
            materialKind,
            v.y.clamp(0.0, 1.0),
          ),
        );
      }
      rings.add(ring);
    }
    for (var s = 0; s < rings.length - 1; s++) {
      final r0 = rings[s], r1 = rings[s + 1];
      for (var i = 0; i < sides; i++) {
        // Outward-facing CCW winding around tube.
        quad(r0[i], r0[i + 1], r1[i + 1], r1[i]);
      }
    }
  }

  /// Adds an axis-aligned or oriented solid box centred at [c] with half-sizes [h].
  void box(
    vm.Vector3 c,
    vm.Vector3 h,
    double materialKind, {
    double metaY = 0.0,
    double yaw = 0.0,
  }) {
    final cy = math.cos(yaw), sy = math.sin(yaw);
    vm.Vector3 xform(double lx, double ly, double lz) =>
        vm.Vector3(c.x + lx * cy - lz * sy, c.y + ly, c.z + lx * sy + lz * cy);
    vm.Vector3 xnor(double nx, double ny, double nz) =>
        vm.Vector3(nx * cy - nz * sy, ny, nx * sy + nz * cy);

    void face(
      List<(double, double, double, double, double)> pts,
      double nx,
      double ny,
      double nz,
    ) {
      final n = xnor(nx, ny, nz);
      final k = [
        for (final (px, py, pz, u, v) in pts)
          (() {
            final p = xform(px * h.x, py * h.y, pz * h.z);
            return addVert(
              p.x,
              p.y,
              p.z,
              n.x,
              n.y,
              n.z,
              u,
              v,
              materialKind,
              metaY,
            );
          })(),
      ];
      quad(k[0], k[1], k[2], k[3]);
    }

    // +Y top
    face(
      [(-1, 1, 1, 0, 1), (1, 1, 1, 1, 1), (1, 1, -1, 1, 0), (-1, 1, -1, 0, 0)],
      0,
      1,
      0,
    );
    // -Y bottom
    face(
      [
        (-1, -1, -1, 0, 0),
        (1, -1, -1, 1, 0),
        (1, -1, 1, 1, 1),
        (-1, -1, 1, 0, 1),
      ],
      0,
      -1,
      0,
    );
    // +Z front
    face(
      [(-1, -1, 1, 0, 0), (1, -1, 1, 1, 0), (1, 1, 1, 1, 1), (-1, 1, 1, 0, 1)],
      0,
      0,
      1,
    );
    // -Z back
    face(
      [
        (1, -1, -1, 0, 0),
        (-1, -1, -1, 1, 0),
        (-1, 1, -1, 1, 1),
        (1, 1, -1, 0, 1),
      ],
      0,
      0,
      -1,
    );
    // +X right
    face(
      [(1, -1, 1, 0, 0), (1, -1, -1, 1, 0), (1, 1, -1, 1, 1), (1, 1, 1, 0, 1)],
      1,
      0,
      0,
    );
    // -X left
    face(
      [
        (-1, -1, -1, 0, 0),
        (-1, -1, 1, 1, 0),
        (-1, 1, 1, 1, 1),
        (-1, 1, -1, 0, 1),
      ],
      -1,
      0,
      0,
    );
  }

  /// Adds an arching 3D pinnate palm or fern frond radiating from [origin].
  void archedFrond(
    vm.Vector3 origin,
    double yaw,
    double length,
    double width,
    double lift,
    double droop,
    double ao,
  ) {
    final dx = math.cos(yaw), dz = math.sin(yaw);
    final sx = -dz, sz = dx;
    const segs = 5;
    final rows = <(int, int)>[];
    for (var i = 0; i <= segs; i++) {
      final t = i / segs;
      final r = length * t;
      final y = origin.y + lift * t - droop * t * t;
      final hw = width * 0.5 * (0.45 + 0.55 * math.sin(t * math.pi * 0.85));
      // Slight V-fold along the rachis for realistic 3D leaf cross-section
      final fold = hw * 0.18;
      final cx = origin.x + dx * r;
      final cz = origin.z + dz * r;
      final ny = (0.85 - droop * t * 0.45).clamp(0.2, 1.0);
      final nL = vm.Vector3(sx * 0.3, ny, sz * 0.3)..normalize();
      final nR = vm.Vector3(-sx * 0.3, ny, -sz * 0.3)..normalize();
      final vCoord = 1.0 - t;
      final tipAo = (ao * (0.55 + 0.45 * t)).clamp(0.25, 1.0);
      final a = addVert(
        cx - sx * hw,
        y - fold,
        cz - sz * hw,
        nL.x,
        nL.y,
        nL.z,
        0.02,
        vCoord,
        0.0,
        tipAo,
      );
      final b = addVert(
        cx + sx * hw,
        y - fold,
        cz + sz * hw,
        nR.x,
        nR.y,
        nR.z,
        0.98,
        vCoord,
        0.0,
        tipAo,
      );
      rows.add((a, b));
    }
    for (var i = 0; i < segs; i++) {
      quad(rows[i].$1, rows[i].$2, rows[i + 1].$2, rows[i + 1].$1);
    }
  }

  MeshGeometry build() => MeshGeometry.fromArrays(
    positions: Float32List.fromList(pos),
    normals: Float32List.fromList(nor),
    texCoords: Float32List.fromList(uv0),
    texCoords1: Float32List.fromList(uv1),
    indices: idx,
    retainCpuData: false,
  );
}

/// Shared non-tree 3D landscape meshes: ferns, crop beds, pumpkins, fences,
/// tractors, crates, cattle, zebras, birds, and redwood sunbeams.
class LandPropMeshes {
  LandPropMeshes()
    : swordFern = _buildSwordFern(),
      cropTuft = _buildCropTuft(),
      cropBed = _buildCropBed(),
      pumpkin = _buildPumpkin(),
      fenceWood = _buildWoodFence(),
      fenceWire = _buildWireFence(),
      tractor = _buildTractor(),
      crates = _buildCrates(),
      cow = _buildQuadruped(zebra: false),
      zebra = _buildQuadruped(zebra: true),
      bird = _buildBird(),
      sunbeam = _buildSunbeam(),
      lawnPatch = _buildLawnPatch();

  final MeshGeometry swordFern;
  final MeshGeometry cropTuft;
  final MeshGeometry cropBed;
  final MeshGeometry pumpkin;
  final MeshGeometry fenceWood;
  final MeshGeometry fenceWire;
  final MeshGeometry tractor;
  final MeshGeometry crates;
  final MeshGeometry cow;
  final MeshGeometry zebra;
  final MeshGeometry bird;
  final MeshGeometry sunbeam;
  final MeshGeometry lawnPatch;

  static MeshGeometry _buildSwordFern() {
    final acc = _MeshAcc();
    const n = 8;
    for (var i = 0; i < n; i++) {
      final a = (i / n) * math.pi * 2 + (i.isEven ? 0.12 : -0.10);
      acc.archedFrond(
        vm.Vector3(0, 0.02, 0),
        a,
        1.55,
        0.52,
        0.92,
        0.64,
        0.82 + (i % 2) * 0.16,
      );
    }
    return acc.build();
  }

  static MeshGeometry _buildCropTuft() {
    final acc = _MeshAcc();
    final center = vm.Vector3(0, 0.35, 0);
    // Three angled cupped foliage sprays: lush 3D volume along crop rows.
    for (var i = 0; i < 3; i++) {
      final a = i * math.pi * 2 / 3;
      final ca = math.cos(a), sa = math.sin(a);
      final k = acc.pos.length ~/ 3;
      for (final (sx, sy, u, v) in const [
        (-0.55, 0.0, 0.02, 0.98),
        (0.55, 0.0, 0.98, 0.98),
        (0.62, 0.95, 0.98, 0.02),
        (-0.62, 0.95, 0.02, 0.02),
      ]) {
        final px = sx * ca;
        final pz = sx * sa;
        final n = (vm.Vector3(px, 0.65 + sy * 0.5, pz) - center * 0.3)
          ..normalize();
        acc.addVert(px, sy, pz, n.x, n.y, n.z, u, v, 0.0, 0.45 + sy * 0.55);
      }
      acc.quad(k, k + 1, k + 2, k + 3);
    }
    return acc.build();
  }

  /// One short section of furrow, including the tilled soil between rows.
  /// The outer banks and the two ends return below grade, so an exposed
  /// end at the edge of a parcel has the same closed profile on a slope.
  static MeshGeometry _buildCropBed() {
    final acc = _MeshAcc();
    const profile = [
      (-.50, -.20),
      (-.47, .086),
      (-.36, .108),
      (-.22, .078),
      (-.14, .165),
      (-.085, .215),
      (.085, .215),
      (.14, .165),
      (.22, .078),
      (.36, .108),
      (.47, .086),
      (.50, -.20),
    ];
    final rings = <List<int>>[];
    for (final z in [-1.25, 1.25]) {
      final ring = <int>[];
      // Both the cap and the bank use exactly the same lip. Only the
      // buried foot projects past it, so adjacent sections join flush.
      double end(double y) => y == -.20 ? z + z.sign * .22 : z;
      for (var i = 0; i < profile.length; i++) {
        final (x, y) = profile[i];
        final a = profile[math.max(0, i - 1)];
        final b = profile[math.min(profile.length - 1, i + 1)];
        final n = vm.Vector3(a.$2 - b.$2, 3 * (b.$1 - a.$1), 0)..normalize();
        ring.add(acc.addVert(x, y, end(y), n.x, n.y, 0, x * 2, z * .6, 3, 0));
      }
      rings.add(ring);
      // Individual quads under each interval keep the valleys between
      // ridges concave. A fan would bridge them and leave torn triangles.
      for (var i = 1; i < profile.length; i++) {
        final (x0, y0) = profile[i - 1];
        final (x1, y1) = profile[i];
        int edge(double x, double y) =>
            acc.addVert(x, y, end(y), 0, .625, .781 * z.sign, x * 2, y, 3, 0);
        final a = edge(x0, y0), b = edge(x1, y1);
        final c = edge(x1, -.20), d = edge(x0, -.20);
        if (z < 0) {
          acc.quad(a, b, c, d);
        } else {
          acc.quad(d, c, b, a);
        }
      }
    }
    for (var i = 1; i < profile.length; i++) {
      acc.quad(rings[0][i - 1], rings[1][i - 1], rings[1][i], rings[0][i]);
    }
    return acc.build();
  }

  /// Low-poly ribbed sphere for San Mateo pumpkins (diameter ~0.52 m).
  static MeshGeometry _buildPumpkin() {
    final acc = _MeshAcc();
    const segs = 10, rings = 5;
    final grid = <List<int>>[];
    for (var j = 0; j <= rings; j++) {
      final v = j / rings;
      final phi = v * math.pi;
      final y = (0.5 - 0.5 * math.cos(phi)) * 0.40;
      final rBase = math.sin(phi) * 0.27;
      final row = <int>[];
      for (var i = 0; i <= segs; i++) {
        final u = i / segs;
        final th = u * math.pi * 2;
        final rib = 1.0 + 0.08 * math.cos(th * 8);
        final r = rBase * rib;
        final x = math.cos(th) * r;
        final z = math.sin(th) * r;
        final n = vm.Vector3(x, (y - 0.20) * 1.4, z);
        if (n.length2 > 1e-6) {
          n.normalize();
        } else {
          n.setValues(0, j == 0 ? -1 : 1, 0);
        }
        row.add(acc.addVert(x, y, z, n.x, n.y, n.z, u, v, 4.0, 1.0));
      }
      grid.add(row);
    }
    for (var j = 0; j < rings; j++) {
      for (var i = 0; i < segs; i++) {
        acc.quad(
          grid[j][i],
          grid[j][i + 1],
          grid[j + 1][i + 1],
          grid[j + 1][i],
        );
      }
    }
    return acc.build();
  }

  /// 4.0 m weathered wooden post-and-rail ranch fence section along +X.
  static MeshGeometry _buildWoodFence() {
    final acc = _MeshAcc();
    // Vertical post at x = 0 (spans x = 0..4.0 cleanly without overlap)
    acc.box(vm.Vector3(0, 0.58, 0), vm.Vector3(0.065, 0.66, 0.065), 2.0);
    // Two horizontal rails spanning x = 0.065 .. 3.935 (no z-fighting at post!)
    acc.box(vm.Vector3(2.0, 0.98, 0.045), vm.Vector3(1.93, 0.055, 0.025), 2.0);
    acc.box(vm.Vector3(2.0, 0.56, 0.045), vm.Vector3(1.93, 0.055, 0.025), 2.0);
    return acc.build();
  }

  /// 4.0 m ranch wire fence (wooden post + slim horizontal rails/wires).
  static MeshGeometry _buildWireFence() {
    final acc = _MeshAcc();
    acc.box(vm.Vector3(0, 0.56, 0), vm.Vector3(0.055, 0.64, 0.055), 2.0);
    for (final y in const [0.38, 0.68, 0.98]) {
      acc.box(vm.Vector3(2.0, y, 0), vm.Vector3(1.94, 0.014, 0.014), 2.0);
    }
    return acc.build();
  }

  /// Iconic low-poly farm tractor (~3.4 m long) for San Mateo & Monterey fields.
  static MeshGeometry _buildTractor() {
    final acc = _MeshAcc();
    // Engine hood & chassis
    acc.box(vm.Vector3(0, 1.05, 0.55), vm.Vector3(0.46, 0.42, 0.95), 4.0);
    acc.box(vm.Vector3(0, 0.68, -0.35), vm.Vector3(0.55, 0.24, 0.72), 4.0);
    // Open canopy / roll cage & seat
    acc.box(vm.Vector3(0, 1.15, -0.62), vm.Vector3(0.32, 0.16, 0.28), 2.0);
    acc.box(vm.Vector3(-0.48, 1.68, -0.78), vm.Vector3(0.04, 0.62, 0.04), 4.0);
    acc.box(vm.Vector3(0.48, 1.68, -0.78), vm.Vector3(0.04, 0.62, 0.04), 4.0);
    acc.box(vm.Vector3(0, 2.30, -0.58), vm.Vector3(0.56, 0.05, 0.44), 4.0);
    // Exhaust stack
    acc.box(vm.Vector3(0.34, 1.78, 0.92), vm.Vector3(0.045, 0.42, 0.045), 2.0);
    // Large rear tractor wheels (8-sided cylinders) & smaller front wheels
    void wheel(double cx, double cy, double cz, double r, double w) {
      acc.tube(
        [vm.Vector3(cx - w, cy, cz), vm.Vector3(cx + w, cy, cz)],
        [r, r],
        8,
        2.0,
      );
    }

    wheel(-0.82, 0.72, -0.62, 0.72, 0.22);
    wheel(0.82, 0.72, -0.62, 0.72, 0.22);
    wheel(-0.68, 0.42, 1.18, 0.42, 0.14);
    wheel(0.68, 0.42, 1.18, 0.42, 0.14);
    return acc.build();
  }

  /// Small stack of 3 wooden harvest crates beside farm roads.
  static MeshGeometry _buildCrates() {
    final acc = _MeshAcc();
    acc.box(
      vm.Vector3(-0.48, 0.36, 0),
      vm.Vector3(0.44, 0.36, 0.40),
      2.0,
      yaw: 0.06,
    );
    acc.box(
      vm.Vector3(0.46, 0.36, 0.08),
      vm.Vector3(0.44, 0.36, 0.40),
      2.0,
      yaw: -0.09,
    );
    acc.box(
      vm.Vector3(-0.04, 1.08, 0.02),
      vm.Vector3(0.43, 0.35, 0.39),
      2.0,
      yaw: 0.14,
    );
    return acc.build();
  }

  /// Sculpted grazing cow or Hearst Ranch zebra (aligned along +Z, height ~1.35 m).
  static MeshGeometry _buildQuadruped({required bool zebra}) {
    final acc = _MeshAcc();
    final metaY = zebra ? 1.0 : 0.0;
    // Barrel torso
    final bodyW = zebra ? 0.28 : 0.36;
    final bodyH = zebra ? 0.32 : 0.40;
    final bodyY = zebra ? 1.06 : 1.02;
    acc.box(
      vm.Vector3(0, bodyY, 0),
      vm.Vector3(bodyW, bodyH, 0.78),
      5.0,
      metaY: metaY,
    );
    // Neck & head (grazing slightly down for cows, upright/alert for zebras)
    if (zebra) {
      acc.box(
        vm.Vector3(0, 1.42, 0.80),
        vm.Vector3(0.14, 0.32, 0.20),
        5.0,
        metaY: metaY,
      );
      acc.box(
        vm.Vector3(0, 1.62, 1.02),
        vm.Vector3(0.12, 0.14, 0.28),
        5.0,
        metaY: metaY,
      );
      // Upright zebra mane ridge
      acc.box(
        vm.Vector3(0, 1.54, 0.68),
        vm.Vector3(0.04, 0.24, 0.18),
        5.0,
        metaY: metaY,
      );
    } else {
      acc.box(
        vm.Vector3(0, 0.96, 0.90),
        vm.Vector3(0.20, 0.24, 0.26),
        5.0,
        metaY: metaY,
      );
      acc.box(
        vm.Vector3(0, 0.80, 1.18),
        vm.Vector3(0.16, 0.16, 0.22),
        5.0,
        metaY: metaY,
      );
    }
    // Four tapered legs
    final lx = zebra ? 0.18 : 0.24;
    final legR = zebra ? 0.065 : 0.085;
    for (final (x, z) in [(-lx, 0.56), (lx, 0.56), (-lx, -0.58), (lx, -0.58)]) {
      acc.box(
        vm.Vector3(x, bodyY * 0.44, z),
        vm.Vector3(legR, bodyY * 0.48, legR),
        5.0,
        metaY: metaY,
      );
    }
    // Tail
    acc.box(
      vm.Vector3(0, bodyY - 0.18, -0.84),
      vm.Vector3(0.04, 0.34, 0.04),
      5.0,
      metaY: metaY,
    );
    return acc.build();
  }

  /// Soaring coastal gull / hawk (wingspan ~1.3 m; vertex shader flaps wings).
  static MeshGeometry _buildBird() {
    final acc = _MeshAcc();
    // Slender body along +Z
    acc.box(vm.Vector3(0, 0, 0), vm.Vector3(0.07, 0.05, 0.34), 6.0, metaY: 0.3);
    // Left and right swept wings (vertex shader displaces y by |x|^2 * sin(t))
    void wing(double sign) {
      final a = acc.addVert(
        sign * 0.05,
        0.02,
        0.16,
        0,
        1,
        0,
        0.5,
        0.8,
        6.0,
        0.5,
      );
      final b = acc.addVert(
        sign * 0.05,
        0.01,
        -0.14,
        0,
        1,
        0,
        0.5,
        0.4,
        6.0,
        0.5,
      );
      final c = acc.addVert(
        sign * 0.44,
        0.08,
        0.06,
        0,
        1,
        0,
        0.8,
        0.7,
        6.0,
        0.5,
      );
      final d = acc.addVert(
        sign * 0.42,
        0.05,
        -0.14,
        0,
        1,
        0,
        0.8,
        0.3,
        6.0,
        0.5,
      );
      final tip = acc.addVert(
        sign * 0.78,
        0.04,
        -0.18,
        0,
        1,
        0,
        1.0,
        0.2,
        6.0,
        0.5,
      );
      if (sign > 0) {
        acc.quad(a, c, d, b);
        acc.tri(c, tip, d);
        // Underside so birds are visible looking up from below!
        acc.quad(b, d, c, a);
        acc.tri(d, tip, c);
      } else {
        acc.quad(a, b, d, c);
        acc.tri(c, d, tip);
        acc.quad(c, d, b, a);
        acc.tri(tip, d, c);
      }
    }

    wing(1.0);
    wing(-1.0);
    return acc.build();
  }

  /// Slanted volumetric redwood sunbeam (pair of soft crossed light ribbons).
  static MeshGeometry _buildSunbeam() {
    final acc = _MeshAcc();
    const h = 42.0, wTop = 3.2, wBot = 7.4;
    for (var c = 0; c < 2; c++) {
      final a = c * math.pi * 0.5;
      final ca = math.cos(a), sa = math.sin(a);
      final nx = -sa, nz = ca;
      final k = acc.pos.length ~/ 3;
      acc.addVert(-wBot * ca, 0, -wBot * sa, nx, 0, nz, 0, 0, 0, 0);
      acc.addVert(wBot * ca, 0, wBot * sa, nx, 0, nz, 1, 0, 0, 0);
      acc.addVert(wTop * ca, h, wTop * sa, nx, 0, nz, 1, 1, 0, 1);
      acc.addVert(-wTop * ca, h, -wTop * sa, nx, 0, nz, 0, 1, 0, 1);
      acc.quad(k, k + 1, k + 2, k + 3);
    }
    return acc.build();
  }

  /// 6 m x 6 m flat urban playground / basketball court patch (unstriped matte).
  static MeshGeometry _buildLawnPatch() {
    final acc = _MeshAcc();
    const h = 3.05;
    final a = acc.addVert(-h, 0.04, -h, 0, 1, 0, 0, 0, 6.0, 0);
    final b = acc.addVert(h, 0.04, -h, 0, 1, 0, 1, 0, 6.0, 0);
    final c = acc.addVert(h, 0.04, h, 0, 1, 0, 1, 1, 6.0, 0);
    final d = acc.addVert(-h, 0.04, h, 0, 1, 0, 0, 1, 6.0, 0);
    acc.quad(a, d, c, b);
    return acc.build();
  }
}
