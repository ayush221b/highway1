import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/world/clearance.dart';
import 'package:highway1/world/landmark_blocks.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/ribbon_data.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/world/street/street_graph.dart';
import 'package:highway1/world/street/town_data.dart';

import 'route_ground.dart';

typedef TileKey = (int, int);

/// Independent vertical ray against the renderer's vertices. A slab and
/// asphalt can overlap. Keep the upper face, including the terrain beneath.
class Face {
  Face(this.a, this.b, this.c, this.part);
  final V3 a, b, c;
  final StreetPart? part;
  double get area => (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x);

  double? height(double x, double z) {
    final u = ((x - a.x) * (c.z - a.z) - (z - a.z) * (c.x - a.x)) / area;
    if (u < -1e-9 || u > 1 + 1e-9) return null;
    final v = ((z - a.z) * (b.x - a.x) - (x - a.x) * (b.z - a.z)) / area;
    if (v < -1e-9 || u + v > 1 + 1e-9) return null;
    return a.y + (b.y - a.y) * u + (c.y - a.y) * v;
  }
}

class Kerb {
  Kerb(this.a, this.b);
  final V3 a, b;
  bool near(double x, double z, double radius) {
    final dx = b.x - a.x, dz = b.z - a.z;
    final t = (((x - a.x) * dx + (z - a.z) * dz) / (dx * dx + dz * dz)).clamp(
      0.0,
      1.0,
    );
    final rx = x - a.x - t * dx, rz = z - a.z - t * dz;
    return rx * rx + rz * rz <= radius * radius;
  }
}

/// Captures the same single-precision positions, indices and quad diagonals
/// that go to MeshGeometry, independently of the game's collision index.
class Drawn {
  final faces = <Face>[];
  final kerbs = <Kerb>[];
  final _faces = <int, List<Face>>{};
  final _edges = <int, List<Kerb>>{};
  static int _cell(double v) => (v / 5).floor();
  static int _key(double x, double z) => _cell(x) * 1000000 + _cell(z);

  void add(Face f) {
    if (f.area.abs() < 1e-9) return;
    faces.add(f);
    final a = f.a, b = f.b, c = f.c;
    final x0 = _cell(math.min(a.x, math.min(b.x, c.x))),
        x1 = _cell(math.max(a.x, math.max(b.x, c.x)));
    final z0 = _cell(math.min(a.z, math.min(b.z, c.z))),
        z1 = _cell(math.max(a.z, math.max(b.z, c.z)));
    for (var i = x0; i <= x1; i++) {
      for (var j = z0; j <= z1; j++) {
        (_faces[i * 1000000 + j] ??= []).add(f);
      }
    }
  }

  void edge(V3 a, V3 b) {
    if (xzDist(a, b) < 1e-6) return;
    final k = Kerb(a, b);
    kerbs.add(k);
    for (
      var i = _cell(math.min(a.x, b.x) - .5);
      i <= _cell(math.max(a.x, b.x) + .5);
      i++
    ) {
      for (
        var j = _cell(math.min(a.z, b.z) - .5);
        j <= _cell(math.max(a.z, b.z) + .5);
        j++
      ) {
        (_edges[i * 1000000 + j] ??= []).add(k);
      }
    }
  }

  bool atKerb(double x, double z, [double radius = .06]) {
    final edges = _edges[_key(x, z)];
    if (edges != null) {
      for (final k in edges) {
        if (k.near(x, z, radius)) return true;
      }
    }
    return false;
  }

  (double, StreetPart?)? top(double x, double z) {
    final faces = _faces[_key(x, z)];
    if (faces == null) return null;
    var highest = double.negativeInfinity;
    StreetPart? part;
    for (final f in faces) {
      final y = f.height(x, z);
      if (y != null && y > highest) {
        highest = y;
        part = f.part;
      }
    }
    return highest.isFinite ? (highest, part) : null;
  }

  void indexed(
    V3 origin,
    Float32List positions,
    List<int> indices, {
    int? junctionStart,
    bool highwayWalk = false,
  }) {
    V3 vertex(int i) =>
        origin +
        V3(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]);
    for (var i = 0; i < indices.length; i += 3) {
      final part = junctionStart == null
          ? null
          : i < junctionStart
          ? StreetPart.asphalt
          : StreetPart.junction;
      final f = Face(
        vertex(indices[i]),
        vertex(indices[i + 1]),
        vertex(indices[i + 2]),
        part,
      );
      add(f);
      if (highwayWalk && f.area.abs() < 1e-9 && i % 6 == 0) {
        edge(f.a, xzDist(f.a, f.b) > 0 ? f.b : f.c);
      }
    }
  }

  void streets(StreetGraph graph, StreetElevations elev, Clearance clearance) {
    final origin = V3(graph.tile.x0, 0, graph.tile.z0);
    final f = Float32List(3);
    V3 vertex(V3 v) {
      f[0] = v.x;
      f[1] = v.y;
      f[2] = v.z;
      return origin + V3(f[0], f[1], f[2]);
    }

    // Count the boundary of each raised run, including exposed ends at a
    // driveway or intersection. Shared slab seams are not kerb lines.
    final boundary = <(double, double, double, double), Kerb>{};
    void side(V3 a, V3 b) {
      final key = a.x < b.x || (a.x == b.x && a.z < b.z)
          ? (a.x, a.z, b.x, b.z)
          : (b.x, b.z, a.x, a.z);
      if (boundary.remove(key) == null) boundary[key] = Kerb(a, b);
    }

    final paving = StreetPaving(
      canPave: clearance.canPave,
      drawSlab:
          (
            a,
            b,
            c,
            d, {
            required part,
            required color,
            required lowerNormal,
            required upperNormal,
            required u0,
            required u1,
            required v0,
            required v1,
          }) {
            final p = vertex(a), q = vertex(b), r = vertex(c), s = vertex(d);
            // A corner can taper to zero width at one end. Only a fully
            // vertical quad loses both triangles in an overhead view.
            final first = Face(p, q, r, part), second = Face(p, r, s, part);
            if (first.area.abs() < 1e-9 && second.area.abs() < 1e-9) return;
            add(first);
            add(second);
            if (part != StreetPart.crossing) {
              side(p, q);
              side(q, r);
              side(r, s);
              side(s, p);
            }
          },
    );
    for (final _ in buildStreetPaving(graph, elev, origin, paving)) {}
    for (final e in boundary.values) {
      edge(e.a, e.b);
    }
    final m = paving.asphalt;
    indexed(
      origin,
      Float32List.fromList(m.p),
      m.idx,
      junctionStart: m.junctionStart,
    );
  }
}

class StreetScene {
  StreetScene(this.dir) {
    final (south, norths) = loadRoads(dir);
    roads = [south, ...norths];
    ground = RealGround(dir, roads);
    towns = TownInfo.parseList(File('$dir/towns.json').readAsStringSync());
    surface = DriveSurface(roads, ground)
      ..highwayWalkGap = gap
      ..streetSurface = (x, z) => StreetGraph.surfaceOn(graphs, x, z);
  }
  final String dir;
  late final List<RoadLine> roads;
  late final RealGround ground;
  late final clearance = routeClearance(RoadFeatures());

  Clearance routeClearance(RoadFeatures features) {
    const assets = 'assets/world/landmarks';
    final result = Clearance(roads, features);
    reserveLandmarks(
      ByteData.sublistView(File('$assets/streets.idx').readAsBytesSync()),
      jsonDecode(File('$assets/sites.json').readAsStringSync()),
      roads.first,
      features,
      result,
    );
    return result;
  }

  late final List<TownInfo> towns;
  late final DriveSurface surface;
  final graphs = <TileKey, StreetGraph>{};
  final Map<TileKey, Drawn> tiles = {};
  late Drawn highway;
  bool gap(double s, int side, [RoadLine? road]) =>
      graphs.values.any((g) => g.inHighwayGap(s, side, road));

  StreetTile read(TileKey key) {
    final (ix, iz) = key;
    final base = '$dir/n/${ix}_$iz';
    final bl = File('$base.bl');
    final road = roads.first;
    double? station;
    for (var i = 0; i < road.count; i += 16) {
      final x = road.x[i] - ix * 1024, z = road.z[i] - iz * 1024;
      if (x >= -80 && x <= 1104 && z >= -80 && z <= 1104) {
        station = i * road.step;
        break;
      }
    }
    return StreetTile.parse(
      ix,
      iz,
      File('$base.st').readAsStringSync(),
      blBytes: bl.existsSync() ? bl.readAsBytesSync() : null,
      towns: towns,
      highwayStation: station,
    );
  }

  List<TileKey> keys({int? part, int parts = 1}) {
    final files =
        Directory('$dir/n')
            .listSync()
            .where((f) => f.path.endsWith('.st'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    final keys = <TileKey>[];
    for (final (i, f) in files.indexed) {
      if (part != null && i * parts ~/ files.length != part) continue;
      final pair = f.uri.pathSegments.last.split('.').first.split('_');
      final key = (int.parse(pair.first), int.parse(pair.last));
      if (part == null) {
        final town = read(key).town?.name;
        if (town != 'San Francisco' && town != 'Half Moon Bay') continue;
      }
      keys.add(key);
    }
    return keys;
  }

  /// Load neighbours too. Ribbons and islands on one tile can extend into
  /// another tile, and the crossing that cuts a sidewalk may be next door.
  void load(TileKey key) {
    final (ix, iz) = key;
    bool stale(TileKey k) => (k.$1 - ix).abs() > 1 || (k.$2 - iz).abs() > 1;
    graphs.removeWhere((k, graph) {
      if (!stale(k)) return false;
      clearance.dropStreets(graph);
      ground.tiles.remove(k.$1 * 65536 + k.$2);
      ground.keep.remove(k.$1 * 65536 + k.$2);
      return true;
    });
    tiles.removeWhere((k, _) => stale(k));
    final fresh = <TileKey>[];
    TileGrid grid(TileKey k) =>
        ground.tile(k.$1 * 1024 + 1.0, k.$2 * 1024 + 1.0)!;
    for (var x = ix - 1; x <= ix + 1; x++) {
      for (var z = iz - 1; z <= iz + 1; z++) {
        if (graphs.containsKey((x, z)) ||
            !File('$dir/n/${x}_$z.st').existsSync()) {
          continue;
        }
        final tile = read((x, z));
        final graph = StreetGraph.build(
          tile,
          highways: roads,
          landmarks: clearance.landmarks,
        );
        graphs[(x, z)] = graph;
        final grid = ground.tile(tile.x0 + 1, tile.z0 + 1)!;
        clearance.addStreets(graph, ground: grid.height);
        tiles[(x, z)] = Drawn()
          ..streets(
            graph,
            StreetElevations(grid.height, roads, tile.x0, tile.z0),
            clearance,
          );
        fresh.add((x, z));
        ground.keep.add(x * 65536 + z);
      }
    }
    // As the game does: each tile's streets press on its own ground and on
    // its neighbours', once those have streets of their own.
    for (final k in fresh) {
      for (final other in graphs.entries) {
        if ((other.key.$1 - k.$1).abs() > 1 ||
            (other.key.$2 - k.$2).abs() > 1) {
          continue;
        }
        final (a, b) = (grid(k), grid(other.key));
        graphs[k]!.bed!.press(b);
        other.value.bed!.press(a);
      }
    }
    highway = Drawn();
    surface.sections.clear();
    for (final r in roads) {
      const section = RoadSection.length;
      for (var s = 0.0; s < r.length; s += section) {
        final p = r.at(s + section / 2).position;
        if ((p.x - ix * 1024 - 512).abs() > 730 ||
            (p.z - iz * 1024 - 512).abs() > 730) {
          continue;
        }
        final origin = V3(p.x.roundToDouble(), 0, p.z.roundToDouble());
        final end = math.min(s + section, r.length);
        final road = roadVertices(r, s, end, origin);
        highway.indexed(origin, road.positions, road.indices);
        final walk = walkVertices(
          r,
          s,
          end,
          origin,
          walkGap: (s, side) => gap(s, side, r),
        );
        surface.sections[(r, (s / section).floor())] = RoadSection(
          road.surface(origin, SurfaceKind.asphalt),
        )..walk = walk?.surface(origin, SurfaceKind.concrete);
        if (walk != null) {
          highway.indexed(
            origin,
            walk.positions,
            walk.indices,
            highwayWalk: true,
          );
        }
      }
    }
    surface.lost();
  }

  bool atKerb(double x, double z, [double radius = .06]) =>
      highway.atKerb(x, z, radius) ||
      tiles.values.any((t) => t.atKerb(x, z, radius));

  (double, StreetPart?)? street(double x, double z) {
    final ix = (x / 1024).floor(), iz = (z / 1024).floor();
    var top = tiles[(ix, iz)]?.top(x, z);
    if ((x - ix * 1024 - 512).abs() > 448 ||
        (z - iz * 1024 - 512).abs() > 448) {
      for (final entry in tiles.entries) {
        if (entry.key == (ix, iz)) continue;
        final h = entry.value.top(x, z);
        if (h != null && (top == null || h.$1 > top.$1)) top = h;
      }
    }
    return top;
  }
}
