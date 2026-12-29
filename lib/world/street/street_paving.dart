part of 'street_graph.dart';

const _up = V3(0, 1, 0);

/// Surface height sampler that smoothly joins side streets onto Highway 1
/// without any dip from `RoadBed.grade` or z-fighting against terrain.
///
/// Pre-indexes only the highway samples inside this tile into a 16 m spatial
/// grid so every vertex lookup is O(1) (~100 ns) with zero full-route scans.
class StreetElevations {
  StreetElevations(this.ground, this.highways, double x0, double z0) {
    final minX = x0 - 48, maxX = x0 + 1072;
    final minZ = z0 - 48, maxZ = z0 + 1072;
    double? sMin, sMax;
    for (var hi = 0; hi < highways.length; hi++) {
      final r = highways[hi];
      // Fast stride-16 coarse scan, then refine ±16 around any hit so an
      // 84,441-sample route costs <0.1 ms instead of scanning every point.
      var lastAdded = -1;
      for (var c = 0; c < r.count; c += 16) {
        final cx0 = r.x[c], cz0 = r.z[c];
        if (cx0 < minX - 180 ||
            cx0 > maxX + 180 ||
            cz0 < minZ - 180 ||
            cz0 > maxZ + 180) {
          continue;
        }
        final lo = math.max(lastAdded + 1, c - 16);
        final hiIdx = math.min(r.count - 1, c + 16);
        for (var i = lo; i <= hiIdx; i++) {
          final x = r.x[i], z = r.z[i];
          if (x < minX || x > maxX || z < minZ || z > maxZ) continue;
          final s = i * r.step;
          if (hi == 0) {
            sMin ??= s;
            sMax = s;
          }
          final p = r.at(s);
          // A street beneath a bridge or above a tunnel stays at its own
          // level. The deck has a separate surface chosen by wheel height.
          if (p.kind == RoadKind.bridge || p.kind == RoadKind.tunnel) continue;
          final gx = (x / _cell).floor(), gz = (z / _cell).floor();
          for (var dz = -1; dz <= 1; dz++) {
            for (var dx = -1; dx <= 1; dx++) {
              (_hwGrid[(gx + dx, gz + dz)] ??= []).add(p);
            }
          }
        }
        lastAdded = hiIdx;
      }
    }
    southSRange = sMin != null && sMax != null ? (sMin, sMax) : null;
  }

  static const _cell = 16.0;
  final double Function(double x, double z) ground;
  final List<RoadLine> highways;
  late final (double, double)? southSRange;
  final _hwGrid = <(int, int), List<RoadPoint>>{};

  static const _lift = .035;

  /// Street asphalt height at (x, z).
  double asphaltY(double x, double z) {
    final g = ground(x, z);
    final hw = _highwayBlend(x, z);
    if (hw == null) return g + _lift;
    final (roadY, blend) = hw;
    // Ease into the highway from the graded verge.
    return (g + _lift) * (1 - blend) + (roadY + 0.004) * blend;
  }

  /// Extend under the highway paint, rising to meet the exposed lip. On a
  /// grade, include the rise between stored highway samples.
  double ribbonY(V3 point, double crown) {
    final x = point.x, z = point.z;
    final hw = _highwayBlend(x, z);
    final street = ground(x, z) + _lift + crown;
    if (hw == null) return street;
    final (road, blend) = hw;
    return street * (1 - blend) + (road - .012) * blend;
  }

  /// Exact pavement height for markings on top of either Highway 1 or a street.
  double markingY(double x, double z) {
    final hw = _highwayBlend(x, z);
    if (hw != null && hw.$2 > 0.5) return hw.$1 + 0.018;
    return asphaltY(x, z) + 0.018;
  }

  /// Returns `(highwayY, blend 0..1)` if (x, z) is near a Highway 1 carriageway.
  (double, double)? _highwayBlend(double x, double z) {
    final bucket = _hwGrid[((x / _cell).floor(), (z / _cell).floor())];
    if (bucket == null) return null;
    var bestBlend = 0.0;
    var bestY = 0.0;
    for (final p in bucket) {
      final dx = x - p.position.x, dz = z - p.position.z;
      final along = dx * p.forward.x + dz * p.forward.z;
      if (along.abs() > 3.5) continue;
      final off = dx * p.right.x + dz * p.right.z;
      final pave = Pavement.of(p);
      final over = math.max(pave.left - off, off - pave.right);
      if (over > 3.2) continue;
      final t =
          1.0 -
          ((over - DriveSurface.spill) / (3.2 - DriveSurface.spill)).clamp(
            0.0,
            1.0,
          );
      final smooth = t * t * (3 - 2 * t);
      if (smooth > bestBlend) {
        bestBlend = smooth;
        bestY = DriveSurface.heightAcross(p, off) + p.grade * along;
      }
    }
    return bestBlend > 0 ? (bestY, bestBlend) : null;
  }

  /// Round out the mouth of a side street so the turning path crosses
  /// asphalt all the way to the highway instead of the lowered road bed.
  double flare(V3 p, V3 dir) {
    final bucket = _hwGrid[((p.x / _cell).floor(), (p.z / _cell).floor())];
    if (bucket == null) return 0;
    var reach = 0.0;
    for (final q in bucket) {
      final d = p - q.position;
      if (d.dot(q.forward).abs() > 3.5 || dir.dot(q.right).abs() < .4) continue;
      final off = d.dot(q.right), pave = Pavement.of(q);
      final over = math.max(pave.left - off, off - pave.right);
      reach = math.max(
        reach,
        DriveSurface.walkWide + DriveSurface.spill - over,
      );
    }
    return math.min(reach, DriveSurface.walkWide);
  }

  /// True if (x, z) sits on top of Highway 1's own pavement (where roadRibbon
  /// already draws the asphalt).
  bool onHighwayPavement(double x, double z, {double margin = 0.25}) {
    final bucket = _hwGrid[((x / _cell).floor(), (z / _cell).floor())];
    if (bucket == null) return false;
    for (final p in bucket) {
      final dx = x - p.position.x, dz = z - p.position.z;
      if ((dx * p.forward.x + dz * p.forward.z).abs() > 3.0) continue;
      final off = dx * p.right.x + dz * p.right.z;
      final pave = Pavement.of(p);
      if (off >= pave.left - margin && off <= pave.right + margin) {
        return true;
      }
    }
    return false;
  }
}

/// The vertex and index streams sent to the renderer, in tile-local metres.
/// Sidewalk and median quads use the same a-c diagonal as Blocks.quad.
enum StreetPart {
  asphalt,
  junction,
  walk,
  apron,
  corner,
  island,
  median,
  crossing;

  SurfaceKind get kind => switch (this) {
    asphalt || junction || crossing => SurfaceKind.asphalt,
    _ => SurfaceKind.concrete,
  };
}

typedef SlabSink = void Function(
  V3 a,
  V3 b,
  V3 c,
  V3 d, {
  required StreetPart part,
  required int? color,
  required V3? lowerNormal,
  required V3? upperNormal,
  required double u0,
  required double u1,
  required double v0,
  required double v1,
});

/// How high the ground may stand under a tile's paving. Streets follow the
/// ground only at their own vertices, some 5 m apart, so every bump in between
/// would come up through the asphalt as a patch of grass.
class StreetBed {
  StreetBed(this.x0, this.z0);
  final double x0, z0;

  static const cell = 2.0, _rim = 36, _side = 513 + 2 * _rim;

  /// The ground stays this far under the paving, metres: more than half of the
  /// 2.5 cm steps heights are drawn in, and no lip a tyre would feel.
  static const under = .018;

  /// A corner of a ground square can be this far from the paving over it.
  static const _reach = 2.83;

  Float32List? _cap = Float32List(_side * _side)
    ..fillRange(0, _side * _side, double.infinity);

  /// What is left after [trim]: only what lies on or past the tile's edge.
  Int32List _at = Int32List(0);
  Float32List _y = Float32List(0);

  /// One drawn triangle, in tile-local metres.
  void add(V3 a, V3 b, V3 c) {
    final ab = b - a, ac = c - a;
    final det = ab.x * ac.z - ac.x * ab.z;
    if (det.abs() < 1e-6) return;
    final dx = (ab.y * ac.z - ac.y * ab.z) / det;
    final dz = (ac.y * ab.x - ab.y * ac.x) / det;
    // Kerbs and skirts hold nothing up.
    if (dx * dx + dz * dz > 1) return;
    final out = det > 0 ? 1.0 : -1.0;
    final p = [a, b, c, a];
    final nx = Float64List(3), nz = Float64List(3), nd = Float64List(3);
    for (var i = 0; i < 3; i++) {
      final ex = p[i + 1].x - p[i].x, ez = p[i + 1].z - p[i].z;
      final l = math.sqrt(ex * ex + ez * ez);
      if (l < 1e-6) return;
      nx[i] = ez / l * out;
      nz[i] = -ex / l * out;
      nd[i] = nx[i] * p[i].x + nz[i] * p[i].z + _reach;
    }
    int from(double u, double v, double w) => math.max(
      0,
      ((math.min(u, math.min(v, w)) - cell) / cell).ceil() + _rim,
    );
    int to(double u, double v, double w) => math.min(
      _side - 1,
      ((math.max(u, math.max(v, w)) + cell) / cell).floor() + _rim,
    );
    final i1 = to(a.x, b.x, c.x), j1 = to(a.z, b.z, c.z), cap = _cap!;
    for (var j = from(a.z, b.z, c.z); j <= j1; j++) {
      final z = (j - _rim) * cell;
      for (var i = from(a.x, b.x, c.x); i <= i1; i++) {
        final x = (i - _rim) * cell;
        if (nx[0] * x + nz[0] * z > nd[0] ||
            nx[1] * x + nz[1] * z > nd[1] ||
            nx[2] * x + nz[2] * z > nd[2]) {
          continue;
        }
        final y = a.y + dx * (x - a.x) + dz * (z - a.z) - under;
        final k = j * _side + i;
        if (y < cap[k]) cap[k] = y;
      }
    }
  }

  /// Lowers the ground of [t], this tile's or a neighbour's, where it stands
  /// too high. True if anything moved. Doing it twice changes nothing.
  bool press(HeightGrid t) {
    final di = ((x0 - t.x0) / cell).round() - _rim;
    final dj = ((z0 - t.z0) / cell).round() - _rim;
    final n = t.samples, h = t.heights;
    var moved = false;
    if (_cap case final cap?) {
      for (var j = math.max(0, -dj); j < math.min(_side, n - dj); j++) {
        for (var i = math.max(0, -di); i < math.min(_side, n - di); i++) {
          final y = cap[j * _side + i], k = (j + dj) * n + i + di;
          if (h[k] <= y) continue;
          h[k] = y;
          moved = true;
        }
      }
      return moved;
    }
    for (var e = 0; e < _at.length; e++) {
      final i = _at[e] % _side + di, j = _at[e] ~/ _side + dj;
      if (i < 0 || j < 0 || i >= n || j >= n) continue;
      final k = j * n + i;
      if (h[k] <= _y[e]) continue;
      h[k] = _y[e];
      moved = true;
    }
    return moved;
  }

  /// Keeps only what a neighbour that loads later will need.
  void trim() {
    final cap = _cap;
    if (cap == null) return;
    final at = <int>[];
    for (var k = 0; k < cap.length; k++) {
      if (cap[k] == double.infinity) continue;
      final i = k % _side, j = k ~/ _side;
      if (i > _rim &&
          i < _side - 1 - _rim &&
          j > _rim &&
          j < _side - 1 - _rim) {
        continue;
      }
      at.add(k);
    }
    _at = Int32List.fromList(at);
    _y = Float32List.fromList([for (final k in at) cap[k]]);
    _cap = null;
  }
}

class StreetPaving {
  StreetPaving({this.drawSlab, this.canPave});
  final bool Function(V3, V3, V3, V3)? canPave;
  late final V3 _origin;
  bool _clear(V3 a, V3 b, V3 c, V3 d) =>
      canPave?.call(_origin + a, _origin + b, _origin + c, _origin + d) ?? true;

  final SlabSink? drawSlab;
  final asphalt = StreetAsphalt();

  late final PavedSurface<StreetPart> _surface;
  late final StreetBed _bed;
  StreetPart _part = StreetPart.walk;
  void _quad(
    V3 a,
    V3 b,
    V3 c,
    V3 d, {
    int? color,
    V3? lowerNormal,
    V3? upperNormal,
    double u0 = 0,
    double u1 = 1,
    double v0 = 0,
    double v1 = 1,
  }) {
    final p = _surface.vertex(a),
        q = _surface.vertex(b),
        r = _surface.vertex(c),
        s = _surface.vertex(d);
    _surface.add(p, q, r, _part);
    _surface.add(p, r, s, _part);
    _bed
      ..add(p, q, r)
      ..add(p, r, s);
    drawSlab?.call(
      a,
      b,
      c,
      d,
      part: _part,
      color: color,
      lowerNormal: lowerNormal,
      upperNormal: upperNormal,
      u0: u0,
      u1: u1,
      v0: v0,
      v1: v1,
    );
  }
}

/// Direct-indexed builder for `StreetPavement` meshes (needs UV0, UV1, color).
class StreetAsphalt {
  final p = <double>[], n = <double>[], uv0 = <double>[], uv1 = <double>[];
  final col = <double>[];
  final idx = <int>[];

  bool get isEmpty => idx.isEmpty;

  int addVert(
    V3 pos,
    V3 nor,
    double u,
    double v,
    double halfW,
    double mode,
    double r,
    double g,
    double b,
    double a,
  ) {
    final id = p.length ~/ 3;
    p.addAll([pos.x, pos.y, pos.z]);
    n.addAll([nor.x, nor.y, nor.z]);
    uv0.addAll([u, v]);
    uv1.addAll([halfW, mode]);
    col.addAll([r, g, b, a]);
    return id;
  }

  void tri(int a, int b, int c) => idx.addAll([a, b, c]);

  void quad(int a, int b, int c, int d) => idx.addAll([a, b, c, a, c, d]);

  int junctionStart = 0;
}

/// One 3D planting spot along a curbed planted town median (shrub or tree).
typedef MedianPlantSpot = ({V3 position, V3 right, bool wantsTree});

/// Generates all load-bearing faces. Paint, overhead wires and props are
/// separate so this can run on the Dart VM without the scene engine.
Iterable<void> buildStreetPaving(
  StreetGraph graph,
  StreetElevations elev,
  V3 origin,
  StreetPaving paving, {
  List<MedianPlantSpot>? medianPlantings,
}) sync* {
  paving._origin = origin;
  final asphalt = paving.asphalt;
  final surface = paving._surface = PavedSurface<StreetPart>(origin);
  final bed = paving._bed = StreetBed(origin.x, origin.z);
  final openings = _walkOpenings(graph);
  final highwayNodes = {
    for (final j in graph.junctions)
      if (j.isHighway)
        for (final a in j.arms)
          a.atStart ? a.segment.startNodeId : a.segment.endNodeId,
  };
  // 1. Non-highway street ribbons (clipped at intersection setbacks).
  for (var si = 0; si < graph.segments.length; si++) {
    final seg = graph.segments[si];
    if (seg.street.isHighway || !seg.street.drivable) continue;
    if (seg.usableLength < 0.4) continue;

    final st = seg.street;
    final hw = st.halfWidth;
    final gutterL = st.walkLeft > 0 ? 1 : 0;
    final gutterR = st.walkRight > 0 ? 1 : 0;
    final mode =
        gutterL +
        gutterR * 2 +
        (st.oneWay ? 4 : 0) +
        ((st.parkLeft || st.parkRight) ? 8 : 0) +
        (st.tram ? 16 : 0);
    final seed =
        ((seg.start.x * 13 + seg.start.z * 29).round().abs() % 997) / 997.0;
    final cR = st.lanesFwd / 8.0;
    final cG = st.lanesBack / 8.0;
    final cB = st.roadClass / 8.0;

    // A normal junction has a fan to fill its setbacks. At Highway 1 the
    // side ribbon itself must reach across the graded verge to the lip.
    final startS = highwayNodes.contains(seg.startNodeId)
        ? 0.0
        : seg.startSetback;
    final endS =
        seg.length -
        (highwayNodes.contains(seg.endNodeId) ? 0.0 : seg.endSetback);
    final steps = math.max(1, ((endS - startS) / 5.5).ceil());

    // Subdivide only the approach. Otherwise a five-metre chord from the
    // street to a buried vertex can leave a step at the highway edge.
    final stations = <double>[startS];
    for (var k = 1; k <= steps; k++) {
      final end = startS + (endS - startS) * (k / steps), start = stations.last;
      final m = seg.pointAt((start + end) * .5);
      if (elev.onHighwayPavement(m.x, m.z, margin: hw + 6)) {
        final count = ((end - start) / .8).ceil();
        for (var i = 1; i < count; i++) {
          stations.add(start + (end - start) * i / count);
        }
      }
      stations.add(end);
    }
    var buried = false;
    int? prevL, prevC, prevR, prevSkL, prevSkR;
    for (final along in stations) {
      final pC = seg.pointAt(along);
      final edge = hw + elev.flare(pC, seg.forward);
      final pL = seg.pointAt(along, -edge);
      final pR = seg.pointAt(along, edge);

      final inside = elev.onHighwayPavement(pC.x, pC.z, margin: -hw);
      final yL = elev.ribbonY(pL, st.walkLeft > 0 ? 0 : -.03),
          yR = elev.ribbonY(pR, st.walkRight > 0 ? 0 : -.03);
      final yC = elev.ribbonY(pC, st.roadClass >= 2 ? .02 : 0);

      final vL = asphalt.addVert(
        V3(pL.x - origin.x, yL - origin.y, pL.z - origin.z),
        _up,
        -hw,
        along,
        hw,
        mode.toDouble(),
        cR,
        cG,
        cB,
        seed,
      );
      final vC = asphalt.addVert(
        V3(pC.x - origin.x, yC - origin.y, pC.z - origin.z),
        _up,
        0,
        along,
        hw,
        mode.toDouble(),
        cR,
        cG,
        cB,
        seed,
      );
      final vR = asphalt.addVert(
        V3(pR.x - origin.x, yR - origin.y, pR.z - origin.z),
        _up,
        hw,
        along,
        hw,
        mode.toDouble(),
        cR,
        cG,
        cB,
        seed,
      );

      // Edge skirts on uncurbed streets prevent gaps on sloped terrain.
      int? skL, skR;
      if (st.walkLeft <= 0) {
        skL = asphalt.addVert(
          V3(pL.x - origin.x, yL - 0.16 - origin.y, pL.z - origin.z),
          seg.right * -1,
          -hw,
          along,
          hw,
          mode.toDouble(),
          cR,
          cG,
          cB,
          seed,
        );
      }
      if (st.walkRight <= 0) {
        skR = asphalt.addVert(
          V3(pR.x - origin.x, yR - 0.16 - origin.y, pR.z - origin.z),
          seg.right,
          hw,
          along,
          hw,
          mode.toDouble(),
          cR,
          cG,
          cB,
          seed,
        );
      }

      if (!(buried && inside) &&
          prevL != null &&
          prevC != null &&
          prevR != null) {
        // Winding order: +y up in XZ (+x right, +z south).
        asphalt.quad(prevL, prevC, vC, vL);
        asphalt.quad(prevC, prevR, vR, vC);
        if (prevSkL != null && skL != null) {
          asphalt.quad(prevSkL, prevL, vL, skL);
        }
        if (prevSkR != null && skR != null) {
          asphalt.quad(prevR, prevSkR, skR, vR);
        }
      }
      buried = inside;
      prevL = vL;
      prevC = vC;
      prevR = vR;
      prevSkL = skL;
      prevSkR = skR;
    }

    // 2. Sidewalks with curbs & garage driveway apron cuts.
    for (final side in const [-1, 1]) {
      final w = side > 0 ? st.walkRight : st.walkLeft;
      if (w <= 0) continue;
      _buildSidewalkRun(
        paving,
        seg,
        side,
        w,
        elev,
        origin,
        openings[(seg, side)] ?? const [],
      );
    }

    if (si % 4 == 3) yield null;
  }

  asphalt.junctionStart = asphalt.idx.length;
  paving._part = StreetPart.corner;
  for (var ji = 0; ji < graph.junctions.length; ji++) {
    final junc = graph.junctions[ji];
    if (!junc.isHighway && junc.polygon.length >= 3) {
      _buildJunctionAsphalt(asphalt, junc, elev, origin);
    }
    for (final fillet in junc.fillets) {
      _buildCornerCurbAndRamp(paving, fillet, elev, origin);
    }

    if (ji % 4 == 3) yield null;
  }

  // Planted / concrete medians along divided town stretches of Highway 1
  //    where `.st` says `med != barrier`, plus Muni concrete boarding islands
  //    between parallel opposite-direction tram corridors (e.g. Judah St).
  if (graph.highwayMedian != MedianKind.barrier) {
    yield* _buildTownMediansAsync(paving, graph, elev, origin, medianPlantings);
  }
  paving._part = StreetPart.median;
  _buildPairMedians(paving, graph, elev, origin);
  paving._part = StreetPart.island;
  _buildTramIslands(paving, graph, elev, origin);
  yield null;

  final p = asphalt.p, idx = asphalt.idx;
  V3 point(int i) => surface.vertex(V3(p[i * 3], p[i * 3 + 1], p[i * 3 + 2]));
  for (var i = 0; i < idx.length; i += 3) {
    final a = point(idx[i]), b = point(idx[i + 1]), c = point(idx[i + 2]);
    surface.add(
      a,
      b,
      c,
      i < asphalt.junctionStart ? StreetPart.asphalt : StreetPart.junction,
    );
    bed.add(a, b, c);
    if (i % 1536 == 1533) yield null;
  }
  graph._ground = elev.ground;
  graph._paving = surface;
  graph.bed = bed;
}

void _buildJunctionAsphalt(
  StreetAsphalt asphalt,
  StreetJunction junc,
  StreetElevations elev,
  V3 origin,
) {
  // Include the crown vertex at each setback. An edge-to-edge chord can
  // cut straight through a steep crest even if both kerbs meet perfectly.
  final poly = <V3>[];
  final crowns = <int, double>{};
  var arm = 0;
  for (final v in junc.polygon) {
    poly.add(v);
    if (arm >= junc.arms.length) continue;
    final a = junc.arms[arm];
    if (xzDist(v, a.leftCurbAtSetback) > .001) continue;
    crowns[poly.length] = a.segment.street.roadClass >= 2 ? .02 : 0;
    poly.add(junc.center + a.outDir * a.setback);
    arm++;
  }
  final c = junc.center;
  if (elev.onHighwayPavement(c.x, c.z, margin: -0.5)) return;
  final cy = elev.asphaltY(c.x, c.z) + 0.005;
  final seed = ((c.x * 11 + c.z * 19).round().abs() % 997) / 997.0;

  final centerIdx = asphalt.addVert(
    V3(c.x - origin.x, cy - origin.y, c.z - origin.z),
    _up,
    c.x,
    c.z,
    6.0,
    -1.0, // isJunction flag
    0,
    0,
    0.35,
    seed,
  );
  final ringIdx = <int>[];
  for (final v in poly) {
    final vy = elev.ribbonY(v, crowns[ringIdx.length] ?? 0);
    ringIdx.add(
      asphalt.addVert(
        V3(v.x - origin.x, vy - origin.y, v.z - origin.z),
        _up,
        v.x,
        v.z,
        6.0,
        -1.0,
        0,
        0,
        0.35,
        seed,
      ),
    );
  }
  final n = ringIdx.length;
  for (var i = 0; i < n; i++) {
    final a = poly[i], b = poly[(i + 1) % n];
    // Ensure upward-facing winding (+y normal).
    final crossY = (a.z - c.z) * (b.x - c.x) - (a.x - c.x) * (b.z - c.z);
    if (crossY >= 0) {
      asphalt.tri(centerIdx, ringIdx[i], ringIdx[(i + 1) % n]);
    } else {
      asphalt.tri(centerIdx, ringIdx[(i + 1) % n], ringIdx[i]);
    }
  }
}

/// Some mapped crossings lie in the middle of a simplified straight
/// polyline. Remove the intervening slab on the side the arm reaches.
Map<(StreetSegment, int), List<(double, double)>> _walkOpenings(
  StreetGraph graph,
) {
  final byStreet = <int, List<StreetSegment>>{};
  for (final seg in graph.segments) {
    (byStreet[seg.street.index] ??= []).add(seg);
  }
  final out = <(StreetSegment, int), List<(double, double)>>{};
  for (final n in graph.tile.nodes) {
    final near = [
      for (final i in n.streetIndices)
        for (final s in byStreet[i] ?? const <StreetSegment>[])
          if (s.project(n.x, n.z).distSq <= 4) s,
    ];
    for (final a in near) {
      if (a.street.isHighway) continue;
      for (final b in near) {
        final sin = b.forward.dot(a.right);
        if (sin.abs() < .25) continue;
        final cos = b.forward.dot(a.forward);
        final t = b.project(n.x, n.z).along;
        for (final side in [-1, 1]) {
          final length = side * sin > 0 ? b.length - t : t;
          if (length < 1) continue;
          final width = side > 0 ? a.street.walkRight : a.street.walkLeft;
          final from = (b.start - a.start).dot(a.right);
          final d = (side * (a.street.halfWidth + width * .5) - from) / sin;
          final mid = (b.start - a.start).dot(a.forward) + d * cos;
          final half =
              (b.street.halfWidth + width * .5 * cos.abs()) / sin.abs();
          (out[(a, side)] ??= []).add((mid - half, mid + half));
        }
      }
    }
  }
  return out;
}

void _buildSidewalkRun(
  StreetPaving walk,
  StreetSegment seg,
  int side,
  double width,
  StreetElevations elev,
  V3 origin,
  List<(double, double)> openings,
) {
  final startS = seg.startSetback;
  final endS = seg.length - seg.endSetback;
  if (endS - startS < 0.6) return;

  // Collect station knots including driveway apron transition points!
  final knots = <double>{startS, endS};
  final steps = math.max(1, ((endS - startS) / 6.0).ceil());
  for (var k = 1; k < steps; k++) {
    knots.add(startS + (endS - startS) * (k / steps));
  }
  final cuts = [
    for (final d in seg.driveways)
      if (d.side == side) d,
  ];
  for (final d in cuts) {
    for (final s in [
      d.along - d.halfWidth - 0.65,
      d.along - d.halfWidth,
      d.along + d.halfWidth,
      d.along + d.halfWidth + 0.65,
    ]) {
      if (s > startS + 0.1 && s < endS - 0.1) knots.add(s);
    }
  }
  for (final (a, b) in openings) {
    if (a > startS && a < endS) knots.add(a);
    if (b > startS && b < endS) knots.add(b);
  }
  final sorted = knots.toList()..sort();

  double kerbAt(double along) {
    var k = 0.16;
    for (final d in cuts) {
      final dist = (along - d.along).abs();
      if (dist <= d.halfWidth) return 0.025;
      if (dist < d.halfWidth + 0.65) {
        final t = (dist - d.halfWidth) / 0.65;
        k = math.min(k, 0.025 + (0.16 - 0.025) * t);
      }
    }
    return k;
  }

  final hw = seg.street.halfWidth;
  final outDir = seg.right * side.toDouble();
  final faceN = outDir * -1;

  for (var i = 0; i < sorted.length - 1; i++) {
    final s0 = sorted[i], s1 = sorted[i + 1];
    if (s1 - s0 < 1e-6) continue;
    final m = (s0 + s1) * .5;
    if (openings.any((gap) => gap.$1 < m && gap.$2 > m)) continue;
    final p0In = seg.pointAt(s0, side * hw);
    final p1In = seg.pointAt(s1, side * hw);
    final mid = (p0In + p1In) * 0.5;
    if (elev.onHighwayPavement(mid.x, mid.z, margin: DriveSurface.walkWide)) {
      continue;
    }

    final p0Out = seg.pointAt(s0, side * (hw + width));
    final p1Out = seg.pointAt(s1, side * (hw + width));

    final y0 = elev.asphaltY(p0In.x, p0In.z);
    final y1 = elev.asphaltY(p1In.x, p1In.z);
    final k0 = kerbAt(s0), k1 = kerbAt(s1);
    final y0Out = math.max(elev.asphaltY(p0Out.x, p0Out.z) + 0.16, y0 + 0.185);
    final y1Out = math.max(elev.asphaltY(p1Out.x, p1Out.z) + 0.16, y1 + 0.185);

    V3 l(V3 p, double y) => V3(p.x - origin.x, y - origin.y, p.z - origin.z);

    final aBot = l(p0In, y0 - 0.12);
    final bBot = l(p1In, y1 - 0.12);
    final aTop = l(p0In, y0 + k0);
    final bTop = l(p1In, y1 + k1);
    final aBack = l(p0Out, y0Out);
    final bBack = l(p1Out, y1Out);
    final aSkirt = l(p0Out, y0Out - 0.75);
    final bSkirt = l(p1Out, y1Out - 0.75);

    walk._part = k0 < 0.16 || k1 < 0.16 ? StreetPart.apron : StreetPart.walk;
    // Decide once for top, kerb and skirt. The highway blend deliberately
    // skips bridges, even where a walk reaches deck height at an abutment.
    if (!walk._clear(aTop, aBack, bBack, bTop)) continue;
    // Curb vertical face + top slab + back skirt.
    if (side > 0) {
      walk._quad(
        aBot,
        aTop,
        bTop,
        bBot,
        lowerNormal: faceN,
        upperNormal: faceN,
        u0: 0,
        u1: 0.16,
        v0: s0,
        v1: s1,
      );
      walk._quad(
        aTop,
        aBack,
        bBack,
        bTop,
        lowerNormal: _up,
        upperNormal: _up,
        u0: 0,
        u1: width,
        v0: s0,
        v1: s1,
      );
      walk._quad(
        aBack,
        aSkirt,
        bSkirt,
        bBack,
        lowerNormal: outDir,
        upperNormal: outDir,
        u0: 0,
        u1: 0.75,
        v0: s0,
        v1: s1,
      );
    } else {
      walk._quad(
        bBot,
        bTop,
        aTop,
        aBot,
        lowerNormal: faceN,
        upperNormal: faceN,
        u0: 0,
        u1: 0.16,
        v0: s1,
        v1: s0,
      );
      walk._quad(
        bTop,
        bBack,
        aBack,
        aTop,
        lowerNormal: _up,
        upperNormal: _up,
        u0: 0,
        u1: width,
        v0: s1,
        v1: s0,
      );
      walk._quad(
        bBack,
        bSkirt,
        aSkirt,
        aBack,
        lowerNormal: outDir,
        upperNormal: outDir,
        u0: 0,
        u1: 0.75,
        v0: s1,
        v1: s0,
      );
    }
  }
}

void _buildCornerCurbAndRamp(
  StreetPaving walk,
  CornerFillet fillet,
  StreetElevations elev,
  V3 origin,
) {
  final curb = fillet.curbArc;
  final outer = fillet.outerArc;
  if (curb.length < 2 || outer.length != curb.length) return;
  final n = curb.length;
  var dist = 0.0;

  for (var i = 0; i < n - 1; i++) {
    final c0 = curb[i], c1 = curb[i + 1];
    final o0 = outer[i], o1 = outer[i + 1];
    final mid = (c0 + c1) * 0.5;
    if (elev.onHighwayPavement(mid.x, mid.z, margin: 0.2)) continue;
    final segLen = (c1 - c0).length;
    final y0 = elev.asphaltY(c0.x, c0.z);
    final y1 = elev.asphaltY(c1.x, c1.z);

    // Depress curb in the middle of the corner arc for an ADA curb ramp.
    double kAt(int idx) {
      if (!fillet.hasRamp) return 0.16;
      final t = idx / (n - 1);
      final dMid = (t - 0.5).abs();
      if (dMid < 0.18) return 0.025;
      if (dMid < 0.36) return 0.025 + (0.16 - 0.025) * ((dMid - 0.18) / 0.18);
      return 0.16;
    }

    final k0 = kAt(i), k1 = kAt(i + 1);
    final w = (o0 - c0).length;
    V3 l(V3 p, double y) => V3(p.x - origin.x, y - origin.y, p.z - origin.z);

    final aBot = l(c0, y0 - 0.12), bBot = l(c1, y1 - 0.12);
    final aTop = l(c0, y0 + k0), bTop = l(c1, y1 + k1);
    final aBack = l(o0, y0 + 0.18), bBack = l(o1, y1 + 0.18);

    if (!walk._clear(aTop, aBack, bBack, bTop)) continue;
    // Ensure top face points up (+y).
    final crossY =
        (bTop.z - aTop.z) * (aBack.x - aTop.x) -
        (bTop.x - aTop.x) * (aBack.z - aTop.z);
    if (crossY <= 0) {
      walk._quad(
        aBot,
        aTop,
        bTop,
        bBot,
        u0: 0,
        u1: 0.16,
        v0: dist,
        v1: dist + segLen,
      );
      walk._quad(
        aTop,
        aBack,
        bBack,
        bTop,
        lowerNormal: _up,
        upperNormal: _up,
        u0: 0,
        u1: w,
        v0: dist,
        v1: dist + segLen,
      );
    } else {
      walk._quad(
        bBot,
        bTop,
        aTop,
        aBot,
        u0: 0,
        u1: 0.16,
        v0: dist + segLen,
        v1: dist,
      );
      walk._quad(
        bTop,
        bBack,
        aBack,
        aTop,
        lowerNormal: _up,
        upperNormal: _up,
        u0: 0,
        u1: w,
        v0: dist + segLen,
        v1: dist,
      );
    }
    dist += segLen;
  }
}

/// A divided street is mapped as two one-way lines. Where little room is left
/// between them the real street has a concrete median. Without one the ground
/// showed there: a strip of lawn down Geary Boulevard and over its crossings.
void _buildPairMedians(
  StreetPaving walk,
  StreetGraph graph,
  StreetElevations elev,
  V3 origin,
) {
  const widest = 4.5, step = 2.0, kerb = .16;
  final ways = [
    for (final s in graph.segments)
      if (s.street.oneWay &&
          s.street.drivable &&
          !s.street.isHighway &&
          (s.street.name.isNotEmpty || s.street.roadClass >= 3) &&
          s.length > 1)
        s,
  ];
  if (ways.length < 2) return;
  final ends = <(StreetSegment, bool), (StreetJunction, JunctionArm)>{
    for (final j in graph.junctions)
      for (final a in j.arms) (a.segment, a.atStart): (j, a),
  };
  // Level asphalt through a junction and its crosswalk, a kerb between them.
  bool mouth(StreetSegment s, double along) {
    for (final atStart in const [true, false]) {
      final end = ends[(s, atStart)];
      if (end == null) continue;
      final (j, arm) = end;
      if (!j.isHighway && j.arms.length < 3 && !arm.hasZebra) continue;
      final d = atStart ? along : s.length - along;
      if (d < arm.setback + (arm.hasZebra || j.hasSignal ? 4.4 : 1)) {
        return true;
      }
    }
    return false;
  }

  // Signals paint a stop line and a crosswalk too. On the highway they reach
  // over both halves, and everything up to the far side is the crossing.
  final stops = [
    for (final s in graph.signals)
      for (final stop in s.stopLines) (stop, s.isHighway ? 30.0 : 4.5),
  ];
  bool crossing(V3 p, V3 along) {
    for (final (s, reach) in stops) {
      if (s.approachDir.dot(along).abs() < .9) continue;
      final d = p - s.stopPos, past = d.dot(s.approachDir);
      if (past > -1 &&
          past < reach &&
          d.dot(xzRight(s.approachDir)).abs() < 14) {
        return true;
      }
    }
    return false;
  }

  final asphalt = walk.asphalt;
  int flat(V3 p, double y, double seed) => asphalt.addVert(
    V3(p.x - origin.x, y - origin.y, p.z - origin.z),
    _up,
    p.x,
    p.z,
    6.0,
    -1.0,
    0,
    0,
    0.35,
    seed,
  );
  for (final a in ways) {
    // Each pair once, from the half that heads east.
    if (a.forward.x < 0 || a.forward.x == 0 && a.forward.z < 0) continue;
    final others = [
      for (final b in ways)
        if (b.forward.dot(a.forward) < -.94 &&
            b.street.name == a.street.name &&
            !(a.street.tram && b.street.tram) &&
            xzDist(a.pointAt(a.length / 2), b.pointAt(b.length / 2)) <
                (a.length + b.length) / 2 + 40)
          b,
    ];
    if (others.isEmpty) continue;
    final seed =
        ((a.start.x * 11 + a.start.z * 19).round().abs() % 997) / 997.0;
    final steps = math.max(1, (a.length / step).ceil());
    // Also right before and after every place the other half changes width.
    final stations = <double>[
      for (var k = 0; k <= steps; k++) a.length * k / steps,
      for (final b in others)
        for (final p in [b.start, b.end])
          for (final d in const [-.02, .02])
            if ((p - a.start).dot(a.forward) + d case final u
                when u > 0 && u < a.length)
              u,
    ]..sort();
    // Each station: both edges of the gap, their asphalt heights, and whether
    // a kerb may stand there.
    final line = <({V3 l, V3 r, double yl, double yr, bool raised, double u})?>[
      for (final u in stations)
        () {
          final e = a.pointAt(u, -a.street.halfWidth);
          StreetSegment? best;
          var gap = widest, at = 0.0;
          for (final b in others) {
            final d = e - b.start, along = d.dot(b.forward);
            if (along < -.05 || along > b.length + .05) continue;
            final g = -d.dot(b.right) - b.street.halfWidth;
            if (g < .02 || g >= gap) continue;
            best = b;
            gap = g;
            at = along;
          }
          if (best == null) return null;
          final f = best.pointAt(at, -best.street.halfWidth);
          final ya = elev.ribbonY(e, a.street.walkLeft > 0 ? 0 : -.03);
          final yb = elev.ribbonY(f, best.street.walkLeft > 0 ? 0 : -.03);
          // Halves on two levels of a hillside keep the bank between them.
          if ((ya - yb).abs() > .35 * gap + .1) return null;
          final m = (e + f) * .5;
          return (
            r: e,
            l: f,
            yr: ya,
            yl: yb,
            u: u,
            raised:
                gap > .8 &&
                !mouth(a, u) &&
                !mouth(best, at) &&
                !crossing(m, a.forward) &&
                !elev.onHighwayPavement(
                  m.x,
                  m.z,
                  margin: DriveSurface.walkWide + 1,
                ),
          );
        }(),
    ];
    // Asphalt from edge to edge first, tucked just under both ribbons.
    (int, int)? last;
    for (final s in line) {
      if (s == null) {
        last = null;
        continue;
      }
      final over = (s.r - s.l).unit * .12;
      final next = (
        flat(s.r + over, s.yr - .012, seed),
        flat(s.l - over, s.yl - .012, seed),
      );
      if (last case final was?) asphalt.quad(was.$1, next.$1, next.$2, was.$2);
      last = next;
    }
    // Then the concrete, narrowing to a nose where it starts and ends.
    for (var k = 0; k + 1 < line.length; k++) {
      final s = line[k], t = line[k + 1];
      if (s == null || t == null || !s.raised || !t.raised) continue;
      final first = k == 0 ? a.startSetback > 0 : line[k - 1]?.raised != true;
      final end = k + 2 == line.length
          ? a.endSetback > 0
          : line[k + 2]?.raised != true;
      ({V3 l, V3 r}) top(
        ({V3 l, V3 r, double yl, double yr, bool raised, double u}) p,
        bool nose,
      ) {
        final in_ = nose ? .3 : .05 / math.max(.1, xzDist(p.l, p.r));
        final l = p.l + (p.r - p.l) * in_, r = p.r + (p.l - p.r) * in_;
        return (
          l: V3(l.x - origin.x, p.yl + kerb - origin.y, l.z - origin.z),
          r: V3(r.x - origin.x, p.yr + kerb - origin.y, r.z - origin.z),
        );
      }

      final p = top(s, first), q = top(t, end), down = _up * (kerb + .12);
      if (!walk._clear(p.r, p.l, q.l, q.r)) continue;
      final out = a.right;
      walk
        .._quad(
          q.r - down,
          q.r,
          p.r,
          p.r - down,
          lowerNormal: out,
          upperNormal: out,
          u0: 0,
          u1: kerb,
          v0: t.u,
          v1: s.u,
        )
        .._quad(
          q.r,
          q.l,
          p.l,
          p.r,
          lowerNormal: _up,
          upperNormal: _up,
          u0: 0,
          u1: xzDist(p.l, p.r),
          v0: t.u,
          v1: s.u,
        )
        .._quad(
          q.l,
          q.l - down,
          p.l - down,
          p.l,
          lowerNormal: out * -1,
          upperNormal: out * -1,
          u0: 0,
          u1: kerb,
          v0: t.u,
          v1: s.u,
        );
      if (first) {
        final n = a.forward * -1;
        walk._quad(
          p.r - down,
          p.r,
          p.l,
          p.l - down,
          lowerNormal: n,
          upperNormal: n,
          u0: 0,
          u1: kerb,
        );
      }
      if (end) {
        walk._quad(
          q.l - down,
          q.l,
          q.r,
          q.r - down,
          lowerNormal: a.forward,
          upperNormal: a.forward,
          u0: 0,
          u1: kerb,
        );
      }
    }
  }
}

/// Paves a clean concrete median / Muni boarding strip between opposing
/// one-way tram corridors (such as eastbound & westbound Judah Street) so
/// bare coastal dirt and weeds never split the middle of the avenue.
void _buildTramIslands(
  StreetPaving walk,
  StreetGraph graph,
  StreetElevations elev,
  V3 origin,
) {
  final tramSegs = [
    for (final seg in graph.segments)
      if (!seg.street.isHighway &&
          seg.street.tram &&
          seg.street.oneWay &&
          seg.usableLength > 8)
        seg,
  ];
  if (tramSegs.length < 2) return;
  final paired = <int>{};
  for (var i = 0; i < tramSegs.length; i++) {
    if (paired.contains(i)) continue;
    final a = tramSegs[i];
    for (var j = i + 1; j < tramSegs.length; j++) {
      if (paired.contains(j)) continue;
      final b = tramSegs[j];
      if (a.street.name != b.street.name) continue;
      if (a.forward.dot(b.forward) > -0.85) continue;
      final midA = a.pointAt(a.length * 0.5);
      final proj = b.project(midA.x, midA.z);
      final gap = proj.offset.abs();
      if (gap < 4.0 || gap > 16.0) continue;
      paired.add(i);
      paired.add(j);
      // Fill the center strip between the two parallel tram tracks with a
      // flush concrete Muni boarding island (height = sidewalk top).
      // Measure direction directly from A toward B in A's right frame!
      final onB = b.pointAt(proj.along);
      final sideSign = (onB - midA).dot(a.right) >= 0 ? 1.0 : -1.0;
      final innerStart = a.street.halfWidth + 0.1;
      final innerEnd = gap - b.street.halfWidth - 0.1;
      if (innerEnd <= innerStart + 0.3) continue;
      final s0 = a.startSetback + 1.0, s1 = a.length - a.endSetback - 1.0;
      if (s1 <= s0 + 2.0) continue;
      final steps = math.max(1, ((s1 - s0) / 6.0).ceil());
      for (var k = 0; k < steps; k++) {
        final u0 = s0 + (s1 - s0) * (k / steps);
        final u1 = s0 + (s1 - s0) * ((k + 1) / steps);
        final p0A = a.pointAt(u0, sideSign * innerStart);
        final p1A = a.pointAt(u1, sideSign * innerStart);
        final p0B = a.pointAt(u0, sideSign * innerEnd);
        final p1B = a.pointAt(u1, sideSign * innerEnd);
        final mid = (p0A + p1B) * 0.5;
        if (elev.onHighwayPavement(mid.x, mid.z, margin: 0.8)) continue;
        final y0 =
            math.max(elev.asphaltY(p0A.x, p0A.z), elev.asphaltY(p0B.x, p0B.z)) +
            0.165;
        final y1 =
            math.max(elev.asphaltY(p1A.x, p1A.z), elev.asphaltY(p1B.x, p1B.z)) +
            0.165;
        V3 loc(V3 p, double y) =>
            V3(p.x - origin.x, y - origin.y, p.z - origin.z);
        final va = loc(p0A, y0),
            vb = loc(p0B, y0),
            vc = loc(p1B, y1),
            vd = loc(p1A, y1);
        if (!walk._clear(va, vb, vc, vd)) continue;
        final crossY =
            (vb.z - va.z) * (vc.x - va.x) - (vb.x - va.x) * (vc.z - va.z);
        if (crossY >= 0) {
          walk._quad(
            va,
            vb,
            vc,
            vd,
            lowerNormal: _up,
            upperNormal: _up,
            u0: 0,
            u1: innerEnd - innerStart,
            v0: u0,
            v1: u1,
          );
        } else {
          walk._quad(
            va,
            vd,
            vc,
            vb,
            lowerNormal: _up,
            upperNormal: _up,
            u0: 0,
            u1: innerEnd - innerStart,
            v0: u0,
            v1: u1,
          );
        }
      }
      break;
    }
  }
}

Iterable<void> _buildTownMediansAsync(
  StreetPaving walk,
  StreetGraph graph,
  StreetElevations elev,
  V3 origin,
  List<MedianPlantSpot>? medianPlantings,
) sync* {
  // Build curbed medians along divided town stretches of Highway 1, broken
  // cleanly at every cross-street intersection:
  // - Planted medians (SF 19th Ave or `.st` `med == planted`): dark textured
  //   redwood bark mulch bed populated with 3D coastal shrubs & median trees.
  // - Concrete medians (Half Moon Bay Cabrillo Hwy / `med == painted/kerb`):
  //   textured poured concrete islands matching sidewalk concrete (never flat
  //   bright green strips!).
  if (elev.highways.length < 2) return;
  final range = elev.southSRange;
  if (range == null) return;
  final south = elev.highways.first;
  final (sMin, sMax) = range;
  final norths = elev.highways.sublist(1);
  // Pre-seed & persist hints across steps so nr.project is O(1), never a full scan.
  final nHints = StreetGraph.highwayHintsForTile(graph.tile, norths);
  final planted =
      graph.highwayMedian == MedianKind.planted ||
      (graph.tile.isFeatured && (graph.tile.town?.isCity ?? false));
  V3? prevL, prevR, prevC;
  double prevS = 0, prevLift = 0;
  var stepCount = 0;
  var runLen = 0.0;

  for (var s = sMin; s <= sMax; s += 4.0) {
    if (++stepCount % 16 == 0) yield null;
    final p = south.at(s);
    if (!p.isStreet || !p.divided) {
      prevL = prevR = prevC = null;
      continue;
    }
    // Interrupt raised curbed median across intersections, while still sealing
    // any bare-gravel carriageway seam flush with asphalt!
    final nearCross =
        graph.highwayGaps.any(
          (gap) => gap.road == south && s >= gap.s0 && s <= gap.s1,
        ) ||
        graph.junctions.any(
          (j) => j.isHighway && xzDist(j.center, p.position) < 20.0,
        );

    // Measure actual gap between southbound & northbound inner carriageway edges.
    final mSide = p.medianSide; // -1 on southbound (left = east)
    final pEdge = Pavement.of(p);
    final innerOff = mSide < 0 ? pEdge.left : pEdge.right;
    final edgePt = p.position + p.right * innerOff;

    double? gap;
    for (var ni = 0; ni < norths.length; ni++) {
      final nr = norths[ni];
      if (nHints[ni] == null) continue;
      if (!nr.passesNear(edgePt.x, edgePt.z)) continue;
      final ns = nHints[ni] = nr.project(edgePt.x, edgePt.z, hint: nHints[ni]);
      final np = nr.at(ns);
      final d = np.position - edgePt;
      final across = d.dot(p.right) * mSide;
      final nPave = Pavement.of(np);
      // Northbound's own inner median edge sits on `np.medianSide` (not outer shoulder!).
      final nHalf = np.medianSide < 0 ? nPave.left.abs() : nPave.right.abs();
      final clear = across - nHalf;
      if (clear > -0.6 && clear < 14.0) {
        gap = clear;
        break;
      }
    }
    if (gap == null) {
      prevL = prevR = prevC = null;
      continue;
    }

    // Seal every seam between divided town carriageways so bare terrain gravel
    // can NEVER poke through between the double yellow lines (including narrow
    // 0.1-0.7 m gaps like 19th Ave at s=9300 and intersection crossings!).
    final baseY = DriveSurface.heightAcross(p, innerOff);
    final medCenter = edgePt + p.right * (mSide * gap * 0.5);
    final wideCurbed = !nearCross && gap >= 0.72;
    final medHalf = wideCurbed
        ? math.min(gap * 0.5 - .04, 2.4)
        : math.max(0.45, gap * 0.5 + 0.30);
    final topLift = wideCurbed ? 0.16 : (nearCross ? 0.014 : 0.09);
    final crownLift = wideCurbed ? 0.24 : topLift + 0.02;

    final curL = V3(
      medCenter.x - p.right.x * medHalf - origin.x,
      baseY + topLift - origin.y,
      medCenter.z - p.right.z * medHalf - origin.z,
    );
    final curR = V3(
      medCenter.x + p.right.x * medHalf - origin.x,
      baseY + topLift - origin.y,
      medCenter.z + p.right.z * medHalf - origin.z,
    );
    final curC = V3(
      medCenter.x - origin.x,
      baseY + crownLift - origin.y,
      medCenter.z - origin.z,
    );

    if (prevL != null && prevR != null && prevC != null) {
      // Where a crossing or taper leaves no room for a raised median,
      // join the two ribbons at asphalt level at both ends of the span.
      final raised = !nearCross && walk._clear(prevL, prevR, curR, curL);
      walk._part = raised ? StreetPart.median : StreetPart.crossing;
      if (raised && wideCurbed) {
        // Concrete curb sides of the raised median island.
        walk._quad(
          prevL - _up * 0.22,
          prevL,
          curL,
          curL - _up * 0.22,
          u0: 0,
          u1: 0.16,
          v0: prevS,
          v1: s,
        );
        walk._quad(
          curR - _up * 0.22,
          curR,
          prevR,
          prevR - _up * 0.22,
          u0: 0,
          u1: 0.16,
          v0: s,
          v1: prevS,
        );
        if (planted) {
          // Dark California redwood bark mulch & soil bed (populated with 3D
          // coastal shrubs and street trees via `medianPlantings`).
          final soilCol = stepCount.isEven ? 0x3b2d21 : 0x33261c;
          walk._quad(
            prevL,
            prevC,
            curC,
            curL,
            color: soilCol,
            lowerNormal: _up,
            upperNormal: _up,
          );
          walk._quad(
            prevC,
            prevR,
            curR,
            curC,
            color: soilCol,
            lowerNormal: _up,
            upperNormal: _up,
          );
          runLen += s - prevS;
          if (medianPlantings != null && medHalf >= 0.65 && runLen >= 4.0) {
            final wantsTree = medHalf >= 1.0 && (stepCount % 5 == 2);
            medianPlantings.add((
              position: V3(medCenter.x, baseY + 0.18, medCenter.z),
              right: p.right,
              wantsTree: wantsTree,
            ));
          }
        } else {
          // Textured poured concrete median island with expansion joints!
          walk._quad(
            prevL,
            prevR,
            curR,
            curL,
            lowerNormal: _up,
            upperNormal: _up,
            u0: 0,
            u1: medHalf * 2.0,
            v0: prevS,
            v1: s,
          );
        }
      } else if (raised) {
        // Narrow raised concrete median island sealing tight divided stretches
        // (like 19th Ave s=9300) — never shows bare gravel between double yellow!
        walk._quad(
          prevL - _up * 0.14,
          prevL,
          curL,
          curL - _up * 0.14,
          u0: 0,
          u1: 0.10,
          v0: prevS,
          v1: s,
        );
        walk._quad(
          curR - _up * 0.14,
          curR,
          prevR,
          prevR - _up * 0.14,
          u0: 0,
          u1: 0.10,
          v0: s,
          v1: prevS,
        );
        walk._quad(
          prevL,
          prevR,
          curR,
          curL,
          lowerNormal: _up,
          upperNormal: _up,
          u0: 0,
          u1: medHalf * 2.0,
          v0: prevS,
          v1: s,
        );
      } else {
        // Flush asphalt bridge inside intersections so gravel never peeks through.
        walk._quad(
          prevL - _up * (prevLift - .014),
          prevR - _up * (prevLift - .014),
          curR - _up * (topLift - .014),
          curL - _up * (topLift - .014),
          color: 0x3a3936,
          lowerNormal: _up,
          upperNormal: _up,
        );
      }
    } else {
      runLen = 0.0;
    }
    prevL = curL;
    prevR = curR;
    prevC = curC;
    prevS = s;
    prevLift = topLift;
  }
}
