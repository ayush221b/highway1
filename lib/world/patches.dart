import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import 'ground_tile.dart';

/// A flat unit square of [quads] x [quads], with a skirt. The ground and water
/// shaders give it its real shape.
MeshGeometry unitPatch(int quads) {
  final v = quads + 1, count = v * v + v * 4;
  final pos = Float32List(count * 3), nor = Float32List(count * 3);
  final idx = <int>[];
  for (var k = 0; k < v * v; k++) {
    pos.setAll(k * 3, [(k % v) / quads, 1, (k ~/ v) / quads]);
  }
  for (var j = 0; j < quads; j++) {
    for (var i = 0; i < quads; i++) {
      final a = j * v + i, b = a + 1, c = a + v, d = c + 1;
      idx.addAll([a, c, b, b, c, d]);
    }
  }
  var k = v * v;
  void skirt(int Function(int) at, bool flip) {
    final base = k;
    for (var i = 0; i < v; i++) {
      final q = at(i);
      pos.setAll(k++ * 3, [(q % v) / quads, 0, (q ~/ v) / quads]);
    }
    for (var i = 0; i < quads; i++) {
      final a = at(i), b = at(i + 1), c = base + i, d = base + i + 1;
      idx.addAll(flip ? [a, b, c, b, d, c] : [a, c, b, b, c, d]);
    }
  }

  skirt((i) => i, true);
  skirt((i) => quads * v + i, false);
  skirt((i) => i * v, false);
  skirt((i) => i * v + quads, true);
  for (var i = 0; i < count; i++) {
    nor[i * 3 + 1] = 1;
  }
  return MeshGeometry.fromArrays(
    positions: pos,
    normals: nor,
    indices: idx,
    bounds: vm.Aabb3.minMax(vm.Vector3.zero(), vm.Vector3.all(1)),
    retainCpuData: false,
  );
}

class _Patch {
  _Patch(this.node, this.x, this.z, this.size, this.low, this.high);
  final Node node;
  final double x, z, size, low, high;
  int seen = 0;

  void place(V3 o) => node.localTransform = vm.Matrix4.identity()
    ..setEntry(0, 0, size)
    ..setEntry(1, 1, high - low)
    ..setEntry(2, 2, size)
    ..setTranslationRaw(x - o.x, low, z - o.z);
}

/// Chooses which squares of ground and sea to draw, and how finely.
class PatchField {
  PatchField(this.root, this.openSea);

  final Node root;
  final FmatMaterial openSea;
  final _fine = unitPatch(64), _whole = unitPatch(128);
  final _small = unitPatch(16), _medium = unitPatch(32);
  (int, int, List<double>)? _last;

  // Two different tile sets can have the same coordinate sum.
  void invalidate() => _last = null;
  final _live = <int, _Patch>{};

  /// Whether each far square without ground is open sea. The answer takes a
  /// search along the whole road, and there are dozens in sight of the coast:
  /// asking again every six metres took 5 to 8 ms at a time.
  final _atSea = <int, bool>{};
  var _pass = 0;

  /// Distances at which a square splits into four, largest first.
  List<double> splits = const [1150, 540, 250];
  double get reachNear => 3000;

  int get count => _live.length;

  /// Draws all but the nearest squares with a quarter of the triangles.
  bool _coarse = false, _again = false;
  set coarse(bool value) {
    if (value == _coarse) return;
    _coarse = value;
    // Taken away here, the ground would be missing from the next picture.
    _again = true;
    _last = null;
  }

  void update(
    V3 eye,
    V3 origin,
    Map<int, GroundTile> near,
    Map<int, GroundTile> far,
    bool Function(double x, double z) seaward,
  ) {
    final here = ((eye.x / 6).floor(), (eye.z / 6).floor(), splits);
    if (here == _last) return;
    _last = here;
    _pass++;
    if (_again) {
      _again = false;
      for (final p in _live.values) {
        root.remove(p.node);
      }
      _live.clear();
    }
    for (final t in near.values) {
      if (t.ready && _distance(eye, t.x0, t.z0, t.size) < reachNear + 1800) {
        _split(t, t.x0, t.z0, t.size, 0, eye, origin);
      }
    }
    final cx = (eye.x / 8192).floor(), cz = (eye.z / 8192).floor();
    for (var j = cz - 5; j <= cz + 5; j++) {
      for (var i = cx - 5; i <= cx + 5; i++) {
        final t = far[tileKey(i, j)], x = i * 8192.0, z = j * 8192.0;
        if (t == null || !t.ready) {
          final close = _distance(eye, x, z, 8192) < 4200;
          if (!close &&
              (_atSea[tileKey(i, j)] ??= seaward(x + 4096, z + 4096))) {
            _show(3, x, z, 8192, _small, openSea, -1, 2, origin, false);
          }
          continue;
        }
        _spread(t, x, z, 8192, near, origin);
      }
    }
    _live.removeWhere((_, p) {
      if (p.seen == _pass) return false;
      root.remove(p.node);
      return true;
    });
  }

  void recentre(V3 origin) {
    for (final p in _live.values) {
      p.place(origin);
    }
  }

  /// Distant ground, in the largest squares that leave out the near tiles.
  void _spread(
    GroundTile t,
    double x,
    double z,
    double size,
    Map<int, GroundTile> near,
    V3 origin,
  ) {
    final n = (size / 1024).round();
    final ix = (x / 1024).round(), iz = (z / 1024).round();
    var covered = false;
    for (var b = 0; b < n && !covered; b++) {
      for (var a = 0; a < n && !covered; a++) {
        covered = near[tileKey(ix + a, iz + b)]?.ready ?? false;
      }
    }
    if (covered) {
      if (n == 1) return;
      final h = size / 2;
      _spread(t, x, z, h, near, origin);
      _spread(t, x + h, z, h, near, origin);
      _spread(t, x, z + h, h, near, origin);
      _spread(t, x + h, z + h, h, near, origin);
      return;
    }
    final mesh = switch (n) {
      8 => _whole,
      4 => _fine,
      2 => _medium,
      _ => _small,
    };
    final (low, high) = t.range(x, z, size);
    if (high > -3) {
      _show(0, x, z, size, mesh, t.ground, low - 90, high, origin, true);
    }
    if (t.hasSea && low < .9) {
      _show(3, x, z, size, _small, openSea, -1, 2, origin, false);
    }
  }

  void _split(
    GroundTile t,
    double x,
    double z,
    double size,
    int level,
    V3 eye,
    V3 origin,
  ) {
    if (level < splits.length && _distance(eye, x, z, size) < splits[level]) {
      final h = size / 2;
      _split(t, x, z, h, level + 1, eye, origin);
      _split(t, x + h, z, h, level + 1, eye, origin);
      _split(t, x, z + h, h, level + 1, eye, origin);
      _split(t, x + h, z + h, h, level + 1, eye, origin);
      return;
    }
    final mesh = _coarse && level < splits.length ? _medium : _fine;
    final (low, high) = t.range(x, z, size);
    // Leave out seabed nobody can see, and sea under dry land.
    if (high > -3) {
      _show(1, x, z, size, mesh, t.ground, low - 7, high + .5, origin, true);
    }
    if (t.hasSea && low < .9) {
      _show(2, x, z, size, mesh, t.water ?? openSea, -2, 3, origin, false);
    }
  }

  static double _distance(V3 e, double x, double z, double size) {
    final dx = math.max(0.0, math.max(x - e.x, e.x - x - size));
    final dz = math.max(0.0, math.max(z - e.z, e.z - z - size));
    return math.sqrt(dx * dx + dz * dz + e.y * e.y * .2);
  }

  void _show(
    int kind,
    double x,
    double z,
    double size,
    MeshGeometry g,
    FmatMaterial m,
    double low,
    double high,
    V3 origin,
    bool still,
  ) {
    final key =
        (((x / 128).round() + 4096) * 16384 + (z / 128).round() + 8192) * 32 +
        kind * 8 +
        (math.log(size / 128) / math.ln2).round();
    final had = _live[key];
    if (had != null) {
      had.seen = _pass;
      return;
    }
    final node = Node(mesh: Mesh(g, m))..shadowStatic = still;
    final p = _Patch(node, x, z, size, low, math.max(high, low + 1))
      ..seen = _pass
      ..place(origin);
    _live[key] = p;
    root.add(node);
  }
}

int tileKey(int ix, int iz) => (ix + 4096) * 16384 + iz + 8192;
