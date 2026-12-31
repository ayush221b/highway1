import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';

/// Cables, wires, rails and struts. Once one of them is narrower than a pixel
/// of the picture, a plain mesh hits some pixels and misses others, and it
/// breaks into dashes. Here each is one flat strip that `wire.fmat` turns to
/// the camera, keeps at least a pixel wide, and fades by how much of a pixel
/// the real thing covers.
abstract final class Thin {
  static final _materials = <FmatMaterial>[];
  static double _pixel = 0;
  static Future<FmatMaterial>? _wires;

  /// Shared by the power lines and the trolley wires.
  static Future<FmatMaterial> wires() =>
      _wires ??= loadFmatMaterial('assets/materials/wire.fmat')
          .then(Thin.watch);

  /// Keeps [material] told how large a pixel is.
  static FmatMaterial watch(FmatMaterial material) {
    _materials.add(material);
    if (_pixel > 0) material.parameters.setFloat('pixel', _pixel);
    return material;
  }

  /// Metres a pixel covers one metre in front of the camera, which looks
  /// [fov] degrees up and down on [tall] drawn pixels.
  static double pixelOf(double fov, double tall) =>
      2 * math.tan(fov * math.pi / 360) / math.max(tall, 1);

  static set pixel(double value) {
    if ((value - _pixel).abs() <= _pixel * .002) return;
    _pixel = value;
    for (final material in _materials) {
      material.parameters.setFloat('pixel', value);
    }
  }
}

/// One end of a bar: its middle, from there to one side, and half its size
/// the other way (nothing for a flat slat).
typedef BarEnd = ({V3 at, V3 side, double other});

/// Strips for `wire.fmat`, four corners each.
class Strips {
  Strips({int capacity = 32}) : _room = capacity;
  int _room, count = 0;
  late var _p = Float32List(_room * 12), _n = Float32List(_room * 12);
  late var _uv = Float32List(_room * 8), _uv1 = Float32List(_room * 8);
  late var _color = Float32List(_room * 16), _along = Float32List(_room * 16);
  bool get empty => count == 0;

  /// A strip between two ends. [u] and [v] are its place in the paint.
  void add(
    BarEnd a,
    BarEnd b, {
    bool round = false,
    double u = 0,
    double v = 0,
    vm.Vector4? color,
  }) {
    final along = (b.at - a.at).unit;
    if (along == V3.zero) return;
    if (count == _room) _grow();
    var k = count++ * 4;
    void corner(BarEnd end, double edge) {
      final (p, n) = (end.at, end.side);
      _p[k * 3] = p.x;
      _p[k * 3 + 1] = p.y;
      _p[k * 3 + 2] = p.z;
      _n[k * 3] = n.x;
      _n[k * 3 + 1] = n.y;
      _n[k * 3 + 2] = n.z;
      _uv[k * 2] = u;
      _uv[k * 2 + 1] = v;
      _uv1[k * 2] = edge;
      _uv1[k * 2 + 1] = round ? 1 : 0;
      _color[k * 4] = color?.r ?? 1;
      _color[k * 4 + 1] = color?.g ?? 1;
      _color[k * 4 + 2] = color?.b ?? 1;
      _color[k * 4 + 3] = 1;
      _along[k * 4] = along.x;
      _along[k * 4 + 1] = along.y;
      _along[k * 4 + 2] = along.z;
      _along[k * 4 + 3] = end.other;
      k++;
    }

    corner(a, -1);
    corner(b, -1);
    corner(b, 1);
    corner(a, 1);
  }

  /// A round wire [thick] metres through.
  void wire(V3 a, V3 b, double thick, vm.Vector4 color) {
    final along = (b - a).unit;
    final side =
        along
            .cross(along.y.abs() < .9 ? const V3(0, 1, 0) : const V3(1, 0, 0))
            .unit *
        (thick / 2);
    add(
      (at: a, side: side, other: thick / 2),
      (at: b, side: side, other: thick / 2),
      round: true,
      color: color,
    );
  }

  void _grow() {
    Float32List twice(Float32List v) => Float32List(v.length * 2)..setAll(0, v);
    _room *= 2;
    _p = twice(_p);
    _n = twice(_n);
    _uv = twice(_uv);
    _uv1 = twice(_uv1);
    _color = twice(_color);
    _along = twice(_along);
  }

  MeshGeometry mesh() {
    final indices = Uint32List(count * 6);
    for (var i = 0; i < count; i++) {
      final k = i * 4, at = i * 6;
      // Counter-clockwise as wire.fmat lays them out, seen from the camera.
      indices[at] = indices[at + 3] = k;
      indices[at + 1] = indices[at + 5] = k + 2;
      indices[at + 2] = k + 1;
      indices[at + 4] = k + 3;
    }
    Float32List part(Float32List v, int each) =>
        Float32List.sublistView(v, 0, count * 4 * each);
    return MeshGeometry.fromArrays(
      positions: part(_p, 3),
      normals: part(_n, 3),
      texCoords: part(_uv, 2),
      texCoords1: part(_uv1, 2),
      colors: part(_color, 4),
      tangents: part(_along, 4),
      indices: indices,
      retainCpuData: false,
    );
  }

  Node node(String name, FmatMaterial material) =>
      Node(name: name, mesh: Mesh(mesh(), material))
        ..shadowCastingMode = ShadowCastingMode.off;

  /// Strips blend with what is behind them, so far ones have to be drawn
  /// first. The order of [middles] seen from [eye], to within a thousandth of
  /// the longest distance.
  static Uint32List farthestFirst(List<V3> middles, V3 eye) {
    final far = Float32List(middles.length);
    var most = 1e-3;
    for (var i = 0; i < far.length; i++) {
      far[i] = (middles[i] - eye).length;
      if (far[i] > most) most = far[i];
    }
    const steps = 1024;
    int step(int i) =>
        steps - 1 - (far[i] / most * (steps - 1)).floor().clamp(0, steps - 1);
    final start = Uint32List(steps + 1);
    for (var i = 0; i < far.length; i++) {
      start[step(i) + 1]++;
    }
    for (var k = 0; k < steps; k++) {
      start[k + 1] += start[k];
    }
    final order = Uint32List(far.length);
    for (var i = 0; i < far.length; i++) {
      order[start[step(i)]++] = i;
    }
    return order;
  }
}

/// A long thin piece found in a mesh: between two rings of corners, [wide]
/// metres through.
class Bar {
  Bar(
    this.a,
    this.b,
    this.wide, {
    this.round = false,
    this.collar = false,
    this.face = -1,
  });
  final BarEnd a, b;
  final double wide;
  final bool round;

  /// Only a ring round a cable, which goes when the cable is a strip.
  final bool collar;

  /// One of its faces, for the paint.
  final int face;
  bool get flat => !round && a.other < 1e-4 && b.other < 1e-4;
  V3 get middle => (a.at + b.at) * .5;
}

/// The bars in one batch of a mesh, and which faces belong to each.
class Bars {
  Bars._(this.all, this._of, this._ends);
  final List<Bar> all;
  final Int32List _of;
  final Map<int, List<(int, bool)>> _ends;

  /// The bar that face [i] is part of, or null.
  Bar? of(int i) => _of[i] < 0 ? null : all[_of[i]];

  /// The middle of the end of [bar] that corner [p] stands on.
  V3 middle(Bar bar, int p) {
    for (final (k, far) in _ends[p]!) {
      if (identical(all[k], bar)) return (far ? bar.b : bar.a).at;
    }
    throw StateError('Corner $p is not on this bar');
  }

  /// Metres through, at most, for each level of a landmark. The second and
  /// third are drawn from so far away that even a mast is thin.
  static const widest = [2.0, 4.0, 12.0];

  /// Looks for long narrow faces that meet only each other along their long
  /// edges. A narrow face that shares a long edge with a wide one is the edge
  /// of a slab and stays as it is. [quads] has four corners a face, the last
  /// two the same for a triangle.
  static Bars find(List<V3> points, List<int> quads, {int level = 0}) {
    final faces = quads.length ~/ 4;
    final of = Int32List(faces)..fillRange(0, faces, -1);
    final all = <Bar>[];
    final ends = <int, List<(int, bool)>>{};
    int key(int a, int b) => a < b ? a << 16 | b : b << 16 | a;

    // Where the long edges start in each thin face: at corner 0 or 1, or -1
    // for all other faces.
    final long = Int8List(faces)..fillRange(0, faces, -1);
    final meets = <int, List<int>>{};
    for (var i = 0; i < faces; i++) {
      final a = quads[i * 4], b = quads[i * 4 + 1];
      final c = quads[i * 4 + 2], d = quads[i * 4 + 3];
      if (c == d) continue;
      final ab =
          (points[b] - points[a]).length + (points[d] - points[c]).length;
      final bc =
          (points[c] - points[b]).length + (points[a] - points[d]).length;
      if (math.max(ab, bc) < 3 * math.min(ab, bc) ||
          math.min(ab, bc) > 2 * widest[level]) {
        continue;
      }
      long[i] = ab > bc ? 0 : 1;
      for (final k in [long[i], long[i] + 2]) {
        final e = key(quads[i * 4 + k], quads[i * 4 + (k + 1) % 4]);
        (meets[e] ??= []).add(i);
      }
    }
    if (meets.isEmpty) return Bars._(all, of, ends);
    final solid = <int>{};
    for (var i = 0; i < faces; i++) {
      for (var k = 0; k < 4; k++) {
        if (long[i] >= 0 && k % 2 == long[i]) continue;
        final p = quads[i * 4 + k], q = quads[i * 4 + (k + 1) % 4];
        if (p == q) continue;
        final e = key(p, q);
        if (meets.containsKey(e)) solid.add(e);
      }
    }

    final seen = Uint8List(faces);
    for (var i = 0; i < faces; i++) {
      if (long[i] < 0 || seen[i] == 1) continue;
      final group = [i];
      seen[i] = 1;
      var alone = true;
      // Each face's near corners, on the same end as those of the first.
      final near = <int>{}, far = <int>{};
      final first = points[quads[i * 4 + long[i]]];
      final way = points[quads[i * 4 + long[i] + 1]] - first;
      for (var g = 0; g < group.length; g++) {
        final f = group[g];
        for (final k in [long[f], long[f] + 2]) {
          var p = quads[f * 4 + k], q = quads[f * 4 + (k + 1) % 4];
          final e = key(p, q);
          if (solid.contains(e)) alone = false;
          if ((points[q] - points[p]).dot(way) < 0) (p, q) = (q, p);
          near.add(p);
          far.add(q);
          for (final j in meets[e]!) {
            if (seen[j] == 1) continue;
            seen[j] = 1;
            group.add(j);
          }
        }
      }
      if (!alone || near.length != far.length) continue;
      final edge = (long[i] + 1) % 4;
      final cross =
          points[quads[i * 4 + (edge + 1) % 4]] - points[quads[i * 4 + edge]];
      final bar = _bar(points, near, far, cross, i, widest[level]);
      if (bar == null) continue;
      for (final f in group) {
        of[f] = all.length;
      }
      for (final p in near) {
        (ends[p] ??= []).add((all.length, false));
      }
      for (final p in far) {
        (ends[p] ??= []).add((all.length, true));
      }
      all.add(bar);
    }
    // The lids at their ends go with them.
    for (var i = 0; i < faces; i++) {
      if (of[i] >= 0) continue;
      final at = ends[quads[i * 4]];
      if (at == null) continue;
      for (final end in at) {
        if ([
          1,
          2,
          3,
        ].every((k) => ends[quads[i * 4 + k]]?.contains(end) ?? false)) {
          of[i] = end.$1;
          break;
        }
      }
    }
    _collars(points, quads, of, all, ends);
    return Bars._(all, of, ends);
  }

  /// Rings round the joints of a cable. Left alone they would hide most of
  /// the strip that takes the cable's place.
  static void _collars(
    List<V3> points,
    List<int> quads,
    Int32List of,
    List<Bar> all,
    Map<int, List<(int, bool)>> ends,
  ) {
    final cables = [
      for (final bar in all)
        if (bar.round) bar,
    ];
    if (cables.isEmpty) return;
    // Corners joined by faces are one piece.
    final piece = Int32List.fromList(List.generate(points.length, (i) => i));
    int root(int i) {
      while (piece[i] != i) {
        i = piece[i] = piece[piece[i]];
      }
      return i;
    }

    for (var i = 0; i < of.length; i++) {
      if (of[i] >= 0) continue;
      final first = root(quads[i * 4]);
      for (var k = 1; k < 4; k++) {
        piece[root(quads[i * 4 + k])] = first;
      }
    }
    final pieces = <int, List<int>>{};
    for (var p = 0; p < points.length; p++) {
      (pieces[root(p)] ??= []).add(p);
    }
    final collars = <int, int>{};
    for (final MapEntry(:key, value: ring) in pieces.entries) {
      // A box has eight corners, and may be a lamp.
      if (ring.length < 10 || ring.length > 64) continue;
      final at =
          ring.fold(V3.zero, (sum, p) => sum + points[p]) * (1 / ring.length);
      final reach = ring.map((p) => (points[p] - at).length).reduce(math.max);
      for (final cable in cables) {
        if (reach > cable.wide ||
            ((cable.a.at - at).length > .2 * cable.wide &&
                (cable.b.at - at).length > .2 * cable.wide)) {
          continue;
        }
        final end = (at: at, side: V3.zero, other: 0.0);
        collars[key] = all.length;
        for (final p in ring) {
          (ends[p] ??= []).add((all.length, false));
        }
        all.add(Bar(end, end, cable.wide, round: true, collar: true));
        break;
      }
    }
    if (collars.isEmpty) return;
    for (var i = 0; i < of.length; i++) {
      if (of[i] < 0) of[i] = collars[root(quads[i * 4])] ?? -1;
    }
  }

  static Bar? _bar(
    List<V3> points,
    Set<int> near,
    Set<int> far,
    V3 cross,
    int face,
    double widest,
  ) {
    V3 middle(Set<int> ring) =>
        ring.fold(V3.zero, (sum, p) => sum + points[p]) * (1 / ring.length);
    final a = middle(near), b = middle(far), along = (b - a).unit;
    final one = (cross - along * cross.dot(along)).unit;
    if (along == V3.zero || one == V3.zero) return null;
    final other = along.cross(one);
    (double, double) size(Set<int> ring, V3 at) {
      var x = 0.0, y = 0.0;
      for (final p in ring) {
        final d = points[p] - at;
        x = math.max(x, d.dot(one).abs());
        y = math.max(y, d.dot(other).abs());
      }
      return (x, y);
    }

    final (ax, ay) = size(near, a);
    final (bx, by) = size(far, b);
    final x = math.max(ax, bx), y = math.max(ay, by);
    final wide = math.max(x, y) * 2;
    if (wide > widest || (b - a).length < 3 * wide) return null;
    // Five corners or more, about as deep as wide, are a rounded cable.
    final round = near.length > 4 && math.min(x, y) > .7 * math.max(x, y);
    // The strip needs a direction even where a bar runs out into a point.
    BarEnd end(V3 at, double p, double q) {
      if (round) p = q = (p + q) / 2;
      final (side, half, rest) = x >= y ? (one, p, q) : (other, q, p);
      return (at: at, side: side * math.max(half, .001), other: rest);
    }

    return Bar(end(a, ax, ay), end(b, bx, by), wide, round: round, face: face);
  }
}
