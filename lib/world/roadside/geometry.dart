import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import 'placement.dart';

const right = V3(1, 0, 0), forward = V3(0, 0, -1);
vm.Vector3 local(V3 p) => vm.Vector3(p.x, p.y, p.z);
vm.Vector4 linearColor(int rgb) => vm.Vector4(
  math.pow((rgb >> 16 & 255) / 255, 2.2).toDouble(),
  math.pow((rgb >> 8 & 255) / 255, 2.2).toDouble(),
  math.pow((rgb & 255) / 255, 2.2).toDouble(),
  1,
);

/// Flat faces with optional colour and two UV sets. World coordinates only
/// narrow to floats here, after removing the section origin.
class Blocks {
  // The streamer flushes around 1k vertices. Write into the render format
  // directly so a busy section doesn't box and copy every float on upload.
  Blocks({this.textured = false, this.painted = false, int capacity = 128})
    : _p = Float32List(capacity * 3),
      _n = Float32List(capacity * 3),
      _i = Uint32List(capacity * 2),
      _uv = Float32List(textured ? capacity * 2 : 0),
      _extra = Float32List(textured ? capacity * 2 : 0),
      _colors = Float32List(painted ? capacity * 4 : 0);
  Float32List _p, _n, _uv, _extra, _colors;
  Uint32List _i;
  final bool textured, painted;
  vm.Vector4 color = vm.Vector4.all(1);
  double tag = 0, detail = 0;

  /// In a tunnel, where a corner is in its bore: metres right of the middle,
  /// past the mouth, and above the road. These take the place of the UVs.
  (double, double, double) Function(V3)? locate;
  int vertices = 0, _indices = 0;
  bool get empty => vertices == 0;

  void _grow() {
    Float32List twice(Float32List v) => Float32List(v.length * 2)..setAll(0, v);
    _p = twice(_p);
    _n = twice(_n);
    _i = Uint32List(_i.length * 2)..setAll(0, _i);
    if (textured) {
      _uv = twice(_uv);
      _extra = twice(_extra);
    }
    if (painted) _colors = twice(_colors);
  }

  void _put(V3 p, V3 n, double u, double v) {
    final i = vertices++;
    if (3 * i == _p.length) _grow();
    _p[3 * i] = p.x;
    _p[3 * i + 1] = p.y;
    _p[3 * i + 2] = p.z;
    _n[3 * i] = n.x;
    _n[3 * i + 1] = n.y;
    _n[3 * i + 2] = n.z;
    if (textured) {
      var high = detail;
      if (locate case final locate?) (u, v, high) = locate(p);
      _uv[2 * i] = u;
      _uv[2 * i + 1] = v;
      _extra[2 * i] = tag;
      _extra[2 * i + 1] = high;
    }
    if (painted) {
      _colors[4 * i] = color.r;
      _colors[4 * i + 1] = color.g;
      _colors[4 * i + 2] = color.b;
      _colors[4 * i + 3] = color.a;
    }
  }

  void _triangle(int a, int b, int c) {
    _i[_indices++] = a;
    _i[_indices++] = b;
    _i[_indices++] = c;
  }

  void quad(
    V3 a,
    V3 b,
    V3 c,
    V3 d, {
    V3? lowerNormal,
    V3? upperNormal,
    double u0 = 0,
    double u1 = 1,
    double v0 = 0,
    double v1 = 1,
  }) {
    final n = (c - a).cross(d - b).unit;
    if (n == V3.zero) return;
    final i = vertices;
    _put(a, lowerNormal ?? n, u0, v0);
    _put(b, lowerNormal ?? n, u1, v0);
    _put(c, upperNormal ?? n, u1, v1);
    _put(d, upperNormal ?? n, u0, v1);
    _triangle(i, i + 1, i + 2);
    _triangle(i, i + 2, i + 3);
  }

  void triangle(V3 a, V3 b, V3 c) {
    final n = (b - a).cross(c - a).unit;
    final i = vertices;
    _put(a, n, 0, 0);
    _put(b, n, 1, 0);
    _put(c, n, .5, 1);
    _triangle(i, i + 1, i + 2);
  }

  /// Two rectangular sections looking down the road. Leave off interior
  /// caps on continuous beams to avoid coincident faces at segment joins.
  void beam(
    V3 a,
    V3 b,
    V3 r,
    V3 t,
    double half,
    double low,
    double high, {
    double? endLow,
    double? endHigh,
    double? endHalf,
    bool start = true,
    bool end = true,
  }) {
    final l = r * half, h = t * (endHalf ?? half);
    final x = a + up * low,
        y = a + up * high,
        z = b + up * (endLow ?? low),
        w = b + up * (endHigh ?? high);
    quad(y - l, y + l, w + h, w - h);
    quad(x - l, z - h, z + h, x + l);
    quad(x - l, y - l, w - h, z - h);
    quad(x + l, z + h, w + h, y + l);
    if (start) quad(x - l, x + l, y + l, y - l);
    if (end) quad(z + h, z - h, w - h, w + h);
  }

  /// Width, height and length are full dimensions. Base is bottom centre.
  void post(
    V3 base,
    V3 r,
    V3 f,
    double width,
    double height,
    double length, {
    double flare = 1,
  }) {
    final x = r * (width * .5), z = f * (length * .5);
    final top = base + up * height;
    final a = base - (x + z) * flare,
        b = base + (x - z) * flare,
        c = base + (x + z) * flare,
        d = base + (z - x) * flare;
    final e = top - x - z, g = top + x - z, h = top + x + z, j = top - x + z;
    quad(a, b, g, e);
    quad(b, c, h, g);
    quad(c, d, j, h);
    quad(d, a, e, j);
    quad(e, g, h, j);
    quad(a, d, c, b);
  }

  void box(
    double x,
    double y,
    double z,
    double w,
    double h,
    double d, {
    double flare = 1,
  }) => post(V3(x, y, z), right, forward, w, h, d, flare: flare);

  /// Stamps all vertices & triangles of [proto] transformed by basis (r, up, localZ)
  /// at [p] directly into this batch — collapses dozens of per-prop draw calls
  /// into one static mesh per tile with zero per-vertex boxing.
  void stamp(
    Blocks proto,
    V3 p,
    V3 r, {
    double width = 1,
    double height = 1,
    double depth = 1,
  }) {
    final vCount = proto.vertices;
    final iCount = proto._indices;
    if (vCount == 0 || iCount == 0) return;
    while (vertices + vCount > _p.length ~/ 3 ||
        _indices + iCount > _i.length) {
      _grow();
    }
    final baseV = vertices;
    final rx = r.x, rz = r.z;
    final zx = -rz, zz = rx;
    final m00 = rx * width, m02 = rz * width;
    final m20 = zx * depth, m22 = zz * depth;
    final pp = proto._p, pn = proto._n, pc = proto._colors;
    for (var k = 0; k < vCount; k++) {
      final k3 = k * 3;
      final lx = pp[k3], ly = pp[k3 + 1], lz = pp[k3 + 2];
      final d3 = (baseV + k) * 3;
      _p[d3] = p.x + lx * m00 + lz * m20;
      _p[d3 + 1] = p.y + ly * height;
      _p[d3 + 2] = p.z + lx * m02 + lz * m22;
      final nx = pn[k3], ny = pn[k3 + 1], nz = pn[k3 + 2];
      _n[d3] = nx * rx + nz * zx;
      _n[d3 + 1] = ny;
      _n[d3 + 2] = nx * rz + nz * zz;
      if (painted && proto.painted) {
        final k4 = k * 4, d4 = (baseV + k) * 4;
        _colors[d4] = pc[k4];
        _colors[d4 + 1] = pc[k4 + 1];
        _colors[d4 + 2] = pc[k4 + 2];
        _colors[d4 + 3] = pc[k4 + 3];
      }
    }
    final pi = proto._i;
    for (var k = 0; k < iCount; k++) {
      _i[_indices + k] = baseV + pi[k];
    }
    vertices += vCount;
    _indices += iCount;
  }

  MeshGeometry mesh() => MeshGeometry.fromArrays(
    positions: Float32List.sublistView(_p, 0, vertices * 3),
    normals: Float32List.sublistView(_n, 0, vertices * 3),
    indices: Uint32List.sublistView(_i, 0, _indices),
    retainCpuData: false,
    texCoords: textured ? Float32List.sublistView(_uv, 0, vertices * 2) : null,
    texCoords1: textured
        ? Float32List.sublistView(_extra, 0, vertices * 2)
        : null,
    colors: painted ? Float32List.sublistView(_colors, 0, vertices * 4) : null,
  );
}

/// Next to nothing, drawn wherever the camera looks. Shown for a moment behind
/// the loading cover, it has the shader of [material] made there and not at
/// first sight on the road.
Node speck(Material material) => Node(mesh: Mesh(_speck, material))
  ..frustumCulled = false
  ..shadowCastingMode = ShadowCastingMode.off;
final _speck = MeshGeometry.fromArrays(
  positions: Float32List.fromList([0, 0, 0, .01, 0, 0, 0, .01, 0]),
  normals: Float32List.fromList([0, 1, 0, 0, 1, 0, 0, 1, 0]),
  texCoords: Float32List.fromList([0, 0, 1, 0, 0, 1]),
  indices: const [0, 1, 2],
  retainCpuData: false,
);

void attach(
  Node parent,
  Blocks blocks,
  Material material,
  String name, {
  bool shadow = true,
}) {
  if (!blocks.empty) {
    final node = Node(name: name, mesh: Mesh(blocks.mesh(), material));
    if (shadow) {
      node.shadowStatic = true;
    } else {
      node.shadowCastingMode = ShadowCastingMode.off;
    }
    parent.add(node);
  }
}

/// Shared immutable geometry, one instance buffer per section and type.
class Copies {
  final _batches = <Mesh, InstancedMesh>{};
  void put(
    Mesh model,
    V3 p,
    V3 r, {
    double width = 1,
    double height = 1,
    double depth = 1,
    double slope = 0,
    vm.Vector4? tint,
  }) {
    // Local +Z points back along the road. Shear sloped balustrades to
    // meet the cap and sill without tilting the uprights.
    final m = vm.Matrix4.identity();
    final a = m.storage;
    a[0] = r.x * width;
    a[2] = r.z * width;
    a[5] = height;
    a[8] = -r.z * depth;
    a[9] = -slope * depth;
    a[10] = r.x * depth;
    a[12] = p.x;
    a[13] = p.y;
    a[14] = p.z;
    final batch = _batches.putIfAbsent(
      model,
      () => InstancedMesh(
        geometry: model.primitives.single.geometry,
        material: model.primitives.single.material,
      ),
    );
    batch.addInstance(m, color: tint);
  }

  Iterable<void> finish(Node parent, {Set<Mesh> noShadow = const {}}) sync* {
    for (final entry in _batches.entries) {
      final node = Node(name: 'Repeats')
        ..addComponent(InstancedMeshComponent(entry.value));
      if (noShadow.contains(entry.key)) {
        node.shadowCastingMode = ShadowCastingMode.off;
      } else {
        node.shadowStatic = true;
      }
      parent.add(node);
      yield null;
    }
  }
}
