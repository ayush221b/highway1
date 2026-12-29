import 'dart:math' as math;
import 'dart:typed_data';

import 'contracts.dart';

/// Vertical ray against a tile's rendered triangles. Keep the inverse XZ
/// transform and the two height gradients so a wheel only needs dot products.
class _Face<T> {
  _Face(V3 a, V3 ab, V3 ac, double det, this.material)
    : x = a.x,
      y = a.y,
      z = a.z,
      ux = ac.z / det,
      uz = -ac.x / det,
      vx = -ab.z / det,
      vz = ab.x / det,
      dx = (ab.y * ac.z - ac.y * ab.z) / det,
      dz = (ac.y * ab.x - ab.y * ac.x) / det;
  final double x, y, z, ux, uz, vx, vz, dx, dz;
  final T material;

  double height(double px, double pz) {
    final s = px - x, t = pz - z;
    final u = ux * s + uz * t;
    if (u < -1e-9 || u > 1 + 1e-9) return double.negativeInfinity;
    final v = vx * s + vz * t;
    return v < -1e-9 || u + v > 1 + 1e-9
        ? double.negativeInfinity
        : y + dx * s + dz * t;
  }
}

typedef PavedHit<T> = ({double height, V3 normal, T material});

/// Positions are narrowed to floats *after* subtracting the render origin,
/// just like the vertex buffer. Vertical kerb faces have no support area.
class PavedSurface<T> {
  PavedSurface(this.origin);
  final V3 origin;
  final _bins = <int, List<_Face<T>>>{};
  final _float = Float32List(3);
  V3 vertex(V3 p) {
    _float[0] = p.x;
    _float[1] = p.y;
    _float[2] = p.z;
    return V3(_float[0], _float[1], _float[2]);
  }

  static int _cell(double x) => (x / 6).floor();
  static int _bin(int x, int z) => x * 65536 + z;

  void add(V3 a, V3 b, V3 c, T material) {
    final ab = b - a, ac = c - a;
    final det = ab.x * ac.z - ac.x * ab.z;
    if (det.abs() < 1e-9) return;
    final f = _Face(a, ab, ac, det, material);
    final x0 = _cell(math.min(a.x, math.min(b.x, c.x))),
        x1 = _cell(math.max(a.x, math.max(b.x, c.x)));
    final z0 = _cell(math.min(a.z, math.min(b.z, c.z))),
        z1 = _cell(math.max(a.z, math.max(b.z, c.z)));
    for (var x = x0; x <= x1; x++) {
      for (var z = z0; z <= z1; z++) {
        (_bins[_bin(x, z)] ??= []).add(f);
      }
    }
  }

  PavedHit<T>? at(double x, double z) {
    x -= origin.x;
    z -= origin.z;
    final faces = _bins[_bin(_cell(x), _cell(z))];
    if (faces == null) return null;
    var high = double.negativeInfinity;
    _Face<T>? top;
    for (final face in faces) {
      final y = face.height(x, z);
      if (y > high) {
        high = y;
        top = face;
      }
    }
    if (top == null) return null;
    return (
      height: origin.y + high,
      normal: V3(-top.dx, 1, -top.dz).unit,
      material: top.material,
    );
  }
}
