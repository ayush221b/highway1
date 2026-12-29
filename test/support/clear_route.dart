import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/solids.dart';
import 'package:highway1/world/clearance.dart';
import 'package:highway1/world/landmark_blocks.dart';
import 'package:highway1/world/roadside/fixtures.dart';
import 'package:highway1/world/roadside/house_plan.dart';
import 'package:highway1/world/roadside/placement.dart';
import 'package:highway1/world/street/street_graph.dart';
import 'package:highway1/world/street/street_layout.dart';
import 'package:highway1/world/street/street_sign_layout.dart';
import 'package:highway1/world/town_cover.dart';
import 'package:highway1/world/regions.dart';
import 'package:highway1/world/tree_data.dart';
import 'package:highway1/world/tree_planting.dart';

import 'street_scene.dart';

/// Run with dart test/support/clear_route.dart. No renderer or GPU required.
void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  final scene = StreetScene(dir);
  final keys = scene.keys(part: 0, parts: 1);
  if (keys.length != 1248) {
    throw StateError('Expected the full route, found ${keys.length} tiles');
  }
  final audit = RouteAudit(scene, keys.toSet());
  for (final key in keys) {
    try {
      audit.tile(key);
    } catch (e) {
      stderr.writeln('Tile $key: $e');
      rethrow;
    }
  }
  audit.highway();
  audit.landmarks();
  audit.finish();
}

class AuditStand extends TreePlanting {
  AuditStand(super.bounds, super.clearance);
  final stems = <V3>[];
  int shrubs = 0;
  @override
  void drawTree(
    TreeModel model,
    double x,
    double y,
    double z,
    double height,
    double yaw,
    double width,
    double shade,
    double hue,
    double warm, {
    double? depth,
    bool river = false,
  }) {
    if (model == TreeModel.shrub) {
      shrubs++;
    } else {
      stems.add(V3(x, y, z));
    }
  }
}

TreeBounds scannedBounds() {
  final bounds = TreeBounds();
  final data = ByteData.sublistView(
    File('assets/world/trees.bin').readAsBytesSync(),
  );
  for (final mesh in TreeMesh.decode(data)) {
    bounds.include(mesh);
  }
  return bounds;
}

class RouteAudit {
  RouteAudit(this.scene, this.keys) {
    clearance.onChange = (kind, moved) {
      final counts = moved ? moves : drops;
      counts[kind] = (counts[kind] ?? 0) + 1;
    };
    clearance.audit = (type, item, solid) {
      totals[type] = (totals[type] ?? 0) + 1;
      inspect('drawn $type', item);
    };
  }
  final bounds = scannedBounds();
  var treePosts = 0;
  final StreetScene scene;
  final Set<TileKey> keys;
  late final roads = scene.roads;
  late final features = RoadFeatures.parse(
    File('${scene.dir}/features.json').readAsStringSync(),
    road: roads.first,
  )..neighbours = roads.skip(1).toList();
  late final towns = houseTowns(
    File('${scene.dir}/towns.json').readAsBytesSync(),
  );
  late final clearance = scene.routeClearance(features);
  final totals = <String, int>{};
  final moves = <String, int>{}, drops = <String, int>{};
  final errors = <String>[];
  var rejectedPanels = 0;
  var checked = 0, tiles = 0, plantsDropped = 0, solids = 0;
  final graphs = <TileKey, StreetGraph>{};

  void inspect(String what, Footprint item) {
    checked++;
    if (!clearance.canStand(item)) errors.add('$what in lane at ${item.base}');
  }

  void load(TileKey key, {int radius = 1}) {
    graphs.removeWhere((k, g) {
      if ((k.$1 - key.$1).abs() <= radius && (k.$2 - key.$2).abs() <= radius) {
        return false;
      }
      clearance.dropStreets(g);
      return true;
    });
    for (var i = -radius; i <= radius; i++) {
      for (var j = -radius; j <= radius; j++) {
        final k = (key.$1 + i, key.$2 + j);
        if (!keys.contains(k) || graphs.containsKey(k)) continue;
        final graph = StreetGraph.build(
          scene.read(k),
          highways: roads,
          landmarks: clearance.landmarks,
        );
        final tile = scene.ground.tile(k.$1 * 1024 + 1, k.$2 * 1024 + 1)!;
        clearance.addStreets(graph, ground: tile.height);
        graphs[k] = graph;
      }
    }
  }

  void tile(TileKey key) {
    load(key);
    tiles++;
    final graph = graphs[key]!, tile = graph.tile;
    final origin = V3(tile.x0, 0, tile.z0);
    final grid = scene.ground.tile(tile.x0 + 1, tile.z0 + 1)!;
    final elev = StreetElevations(grid.height, roads, tile.x0, tile.z0);
    final plants = <MedianPlantSpot>[];
    final paving = StreetPaving(
      canPave: (a, b, c, d) {
        if (clearance.canPave(a, b, c, d)) return true;
        rejectedPanels++;
        return false;
      },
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
            if (part == StreetPart.crossing) return;
            final p = a + origin,
                q = b + origin,
                r = c + origin,
                s = d + origin;
            // Vertical kerb faces share an edge with the top. Check the
            // footprint of each raised panel emitted to the mesh.
            if ((b - a).cross(c - a).y.abs() + (c - a).cross(d - a).y.abs() <
                1e-8) {
              return;
            }
            checked++;
            if (!clearance.canPave(p, q, r, s)) {
              errors.add('raised $part in lane at $p');
            }
          },
    );
    for (final _ in buildStreetPaving(
      graph,
      elev,
      origin,
      paving,
      medianPlantings: plants,
    )) {}
    final posts = <Post>[], blocks = <Block>[];
    final drawn = <V3>[], wells = <V3>[];
    final stand = AuditStand(bounds, clearance);
    void stamp(
      Prop type,
      V3 local,
      V3 right, {
      double width = 1,
      double height = 1,
      double depth = 1,
    }) {
      (type == Prop.treeWell ? wells : drawn).add(origin + local);
    }

    for (final _ in buildTileProps(
      trees: stand,
      graph: graph,
      clearance: clearance,
      ground: grid.height,
      origin: origin,
      tallProps: stamp,
      smallProps: stamp,
      signalHeads: [],
      lampGlows: [],
      armSigns: [],
      solidPosts: posts,
      solidBlocks: blocks,
      highways: roads,
      medianPlantings: plants,
    )) {}
    for (final foot in stand.stems) {
      final i = wells.indexWhere((v) => (foot - v).length < .01);
      if (i == -1) {
        errors.add('street tree without well at $foot');
      } else {
        wells.removeAt(i);
      }
      drawn.add(foot);
    }
    for (final v in wells) {
      errors.add('empty tree well at $v');
    }
    stand.stems.clear();
    void column(Post p) => drawn.add(V3(p.x, p.low, p.z));
    for (final _ in planStreetSigns(
      clearance,
      graph,
      grid.height,
      scene.towns,
      roads.first,
      features,
      drawPost: (p, _) => column(p),
      solidPosts: posts,
      stop: (_, _) {},
      blade: (_, _) {},
      bus: (_, _) {},
      city: (_, _, _) {},
      guide: (_, _, _, _, _, _) {},
    )) {}
    for (final fence in tile.fences) {
      for (final (a, b, block) in fenceSpans(fence, grid.height, clearance)) {
        drawn.add((a + b) * .5);
        blocks.add(block);
      }
    }
    for (final seg in graph.segments) {
      if (seg.street.isHighway ||
          seg.usableLength < .4 ||
          !seg.street.tram ||
          seg.street.roadClass < 2) {
        continue;
      }
      for (final (a, b) in tramSupports(seg, elev, clearance)) {
        posts
          ..add(a)
          ..add(b);
        column(a);
        column(b);
      }
    }
    for (final slot in graph.parkedCars) {
      final p = slot.position;
      final y = graph.surfaceAt(p.x, p.z)?.height ?? elev.asphaltY(p.x, p.z);
      final block = parkedBlock(slot, y, clearance);
      if (block == null) continue;
      if (clearance.overlapsLandmark(block)) {
        errors.add('Parked car in landmark at $p');
      }
      drawn.add(V3(p.x, y, p.z));
      blocks.add(block);
    }
    pairs(drawn, posts, blocks);
    final base = '${scene.dir}/n/${key.$1}_${key.$2}';
    final bytes = File('$base.bl').readAsBytesSync();
    if (HousePlan.mapped(bytes)) {
      for (final raw in HousePlan.decode(bytes, origin, towns)) {
        final lot = raw.forDisplay();
        if (lot.use == Occupancy.landmark || !clearance.building(lot)) continue;
        inspect(
          'building walls',
          Footprint.polygon(
            Block(lot.ring, lot.base - 1, lot.base + lot.wall + lot.rise),
          ),
        );
      }
    }
    // Test every surveyed candidate before distance, slope and density
    // thinning, with the same dimensions as the scanned models in game.
    final before = clearance.dropped;
    final data = ByteData.sublistView(File('$base.p').readAsBytesSync());
    final cover = TownCover.parse(File('$base.st').readAsBytesSync());
    final trunks = <Post>[];
    for (var i = 0; i < data.lengthInBytes; i += 12) {
      final lx = data.getUint16(i, Endian.little) / 64;
      final lz = data.getUint16(i + 2, Endian.little) / 64;
      final x = tile.x0 + lx, z = tile.z0 + lz, y = grid.height(x, z);
      final height = data.getUint16(i + 4, Endian.little) / 100;
      final kind = math.min(6, data.getUint8(i + 6)),
          turn = data.getUint8(i + 7);
      final breadth = .84 + (turn * 11 % 31) * .014;
      if (kind < 2) {
        clearance.plant(V3(x, y, z), height * .65, height);
        continue;
      }
      final region = RegionSample.at(x, z, y);
      final sp = kind >= 3 && (cover?.inGoldenGatePark(lx, lz) ?? false)
          ? TreeSpecies.parkTree(kind, turn)
          : TreeSpecies.fromSurvey(region, kind, turn, x, y, z);
      final tall = sp.surveyHeight(height, turn, region);
      final model = TreeModel.of(sp);
      final post = stand.plant(
        model,
        x,
        y,
        z,
        tall,
        turn / 255 * math.pi * 2,
        tall * breadth * model.width,
        1,
        0,
        0,
        river: region.redwoodCanyon > .30,
      );
      if (post != null) trunks.add(post);
    }
    if (cover != null) {
      for (final (i, t) in cover.trees.indexed) {
        final x = tile.x0 + t.x, z = tile.z0 + t.z;
        final post = stand.inventory(cover, i, key.$1, x, grid.height(x, z), z);
        if (post != null) trunks.add(post);
      }
      final rng = math.Random(
        (key.$1 * 73856093) ^ (key.$2 * 19349663) & 0x3fffffff,
      );
      for (final f in cover.fences) {
        if (f.kind != 'hedge') continue;
        for (var i = 1; i < f.points.length; i++) {
          final a = f.points[i - 1], b = f.points[i];
          stand.hedge(
            grid,
            tile.x0 + a.$1,
            tile.z0 + a.$2,
            tile.x0 + b.$1,
            tile.z0 + b.$2,
            f.height,
            rng,
          );
        }
      }
    }
    pairs(stand.stems, trunks, []);
    plantsDropped += clearance.dropped - before;
  }

  /// Compare mesh stamps to actual contact geometry in both directions.
  void pairs(List<V3> drawn, List<Post> posts, List<Block> blocks) {
    solids += posts.length + blocks.length;
    final points = <(int, int), List<V3>>{};
    (int, int) key(V3 v) => ((v.x * 100).round(), (v.z * 100).round());
    for (final p in drawn) {
      (points[key(p)] ??= []).add(p);
    }
    for (final p in posts) {
      if (p.kind == Solid.tree) treePosts++;
      final v = V3(p.x, p.low, p.z);
      inspect('solid ${p.kind}', Footprint(v, p.radius, p.high - p.low));
      final list = points[key(v)];
      if (list == null || list.isEmpty) {
        errors.add('undrawn ${p.kind} at $v');
      } else {
        list.removeLast();
      }
    }
    final remaining = points.values.expand((p) => p).toList();
    for (final b in blocks) {
      final item = Footprint.polygon(b);
      inspect('solid block', item);
      final i = remaining.indexWhere((v) => xzDist(item.base, v) < .01);
      if (i != -1) {
        remaining.removeAt(i);
      } else {
        errors.add('undrawn block at ${item.base}');
      }
    }
    for (final p in remaining) {
      errors.add('missing solid at $p');
    }
  }

  TileKey at(V3 p) => ((p.x / 1024).floor(), (p.z / 1024).floor());
  void highway() {
    for (final r in roads) {
      final f = identical(r, roads.first) ? features : RoadFeatures()
        ..neighbours = roads;
      TileKey? last;
      for (var s = 0.0; s < r.length; s += 128) {
        final key = at(r.at(s + 64).position);
        if (key != last) load(key);
        last = key;
        final layout = Fixtures(
          r,
          f,
          s,
          math.min(s + 128, r.length),
          clearance: clearance,
          ground: (x, z) =>
              scene.ground.height(x, z) ??
              r.at(r.project(x, z, hint: s)).position.y,
        );
        pairs(
          [
            for (final (v, _) in layout.markers) v,
            for (final entry in layout.poles.entries)
              if (entry.key < s + 128) entry.value,
            for (final sign in layout.signs)
              for (final dx in signPosts(sign))
                sign.base + sign.road.right * dx + sign.road.forward * .063,
          ],
          layout.posts,
          [],
        );
      }
    }
  }

  void landmarks() {
    const assets = 'assets/world/landmarks';
    final table =
        jsonDecode(File('$assets/sites.json').readAsStringSync()) as Map;
    for (final e in table.entries) {
      final site = LandmarkSite(e.key, e.value)..align(roads.first);
      load(at(site.anchor), radius: site.gate == null ? 1 : 2);
      if (site.ground == 'land') {
        final v = site.anchor;
        site.anchor = V3(v.x, scene.ground.height(v.x, v.z) ?? v.y, v.z);
      }
      final stream = LandmarkBlocks(
        ByteData.sublistView(
          File('$assets/${site.name}0.bin').readAsBytesSync(),
        ),
      );
      final blocks = stream
          .read(
            site.worldPoint,
            gate: site.gate,
            features: features,
            clearance: clearance,
          )
          .toList();
      final count = blocks.length;
      if (!site.fit(clearance, blocks)) {
        errors.add('No clear footprint for ${site.name} at ${site.anchor}');
        continue;
      }
      stdout.writeln(
        'Landmark ${site.name} ${blocks.length}/$count at ${site.anchor}',
      );
      for (final b in blocks) {
        inspect('landmark ${site.name}', Footprint.polygon(b));
      }
    }
  }

  void finish() {
    for (final problem in errors) {
      stdout.writeln(problem);
    }
    stdout.writeln('Omitted or lowered $rejectedPanels raised panels');
    stdout.writeln('Dropped $drops');
    stdout.writeln('Moved $moves');
    stdout.writeln('Accepted $totals');
    stdout.writeln(
      '$tiles tiles, $checked checks, $solids paired solids ($treePosts trunks), ${clearance.moved} moved, ${clearance.dropped} dropped ($plantsDropped surveyed plants), ${errors.length} errors',
    );
    if (errors.isNotEmpty || solids == 0) {
      throw StateError('Route clearance failed');
    }
  }
}
