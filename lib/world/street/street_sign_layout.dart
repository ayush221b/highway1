import 'dart:math' as math;

import '../../core/contracts.dart';
import '../../core/features.dart';
import '../../core/road_line.dart';
import '../../core/solids.dart';
import '../clearance.dart';
import 'street_graph.dart';
import 'town_data.dart';

/// Move the whole assembly before emitting either the panel or its posts.
Iterable<void> planStreetSigns(
  Clearance clearance,
  StreetGraph graph,
  GroundHeight ground,
  List<TownInfo> towns,
  RoadLine? highway,
  RoadFeatures? features, {
  required void Function(Post, double) drawPost,
  required List<Post> solidPosts,
  required void Function(V3, V3) stop,
  required void Function(V3, StreetJunction) blade,
  required void Function(V3, BusStop) bus,
  required void Function(TownInfo, RoadPoint, V3) city,
  required void Function(RoadPoint, V3, String?, String, String, String) guide,
}) sync* {
  void post(V3 p, double tall, double width) {
    final y = ground(p.x, p.z);
    final column = Post(p.x, p.z, .07, y - .15, y + tall, Solid.sign);
    drawPost(column, width);
    solidPosts.add(column);
  }

  void posts(
    RoadPoint p,
    V3 point,
    double spacing,
    double height,
    double width,
  ) {
    final normal = p.right.cross(const V3(0, 1, 0)).unit;
    for (final d in [-spacing, spacing]) {
      post(point + p.right * d - normal * .10, height, width);
    }
  }

  V3? fit(V3 pos, double radius, {V3? axis, double width = 0}) {
    final y = ground(pos.x, pos.z) - .15;
    final item = axis == null
        ? Footprint(V3(pos.x, y, pos.z), radius, 3.6)
        : Footprint.polygon(boxAt(pos, axis, width * .5, .18, y, y + 3.6));
    return clearance
        .place('sign', item, ground: (x, z) => ground(x, z) - .15)
        ?.base;
  }

  // 1. STOP signs on side streets (deduplicated within 8 m).
  final stopPositions = <V3>[];
  void placeStop(V3 pos, V3 faceToward) {
    if (stopPositions.any((p) => (p - pos).length < 8.0)) return;
    stopPositions.add(pos);
    final base = fit(pos, .46);
    if (base != null) {
      post(base - faceToward * .08, 2.45, .65);
      stop(base, faceToward);
    }
  }

  for (final j in graph.junctions) {
    if (!j.hasStop || j.hasSignal) continue;
    for (final arm in j.arms) {
      if (!arm.hasStop) continue;
      // Stand on the right sidewalk of the approaching traffic (-arm.outDir).
      // Right of approaching traffic is -arm.outRight.
      final pos =
          j.center +
          arm.outDir * (arm.setback + 1.8) -
          arm.outRight * (arm.halfWidth + 0.75);
      placeStop(pos, arm.outDir);
    }
  }
  yield null;

  // 2. Corner street name blades in the city's own style with real names.
  final namedAt = <V3>[];
  for (var ji = 0; ji < graph.junctions.length; ji++) {
    final j = graph.junctions[ji];
    if (ji % 12 == 11) yield null;
    if (j.streetNames.length < 2) continue;
    if (namedAt.any((p) => (p - j.center).length < 28.0)) continue;
    namedAt.add(j.center);

    // Stand on the first available sidewalk corner fillet.
    final corner = j.fillets.isNotEmpty && j.fillets.first.curbArc.isNotEmpty
        ? j.fillets.first.curbArc[j.fillets.first.curbArc.length ~/ 2] -
              j.fillets.first.rampDir * 0.75
        : j.center +
              j.arms.first.outDir * (j.arms.first.setback + 1.2) +
              j.arms.first.outRight * (j.arms.first.halfWidth + 0.8);
    final base = fit(corner, .14);
    if (base != null) {
      post(base, 3.15, .65);
      blade(base, j);
    }
  }
  yield null;

  for (final s in graph.busStops) {
    final base = fit(s.position - s.right * (s.side * .4), .2);
    if (base != null) {
      post(base, 2.55, .6);
      bus(base, s);
    }
  }
  if (highway == null || features == null) return;
  final x0 = graph.tile.x0, z0 = graph.tile.z0;
  bool inTile(V3 p) =>
      p.x >= x0 && p.x < x0 + 1024 && p.z >= z0 && p.z < z0 + 1024;

  // Compute route s-offset between towns.json and current features.json by
  // matching Half Moon Bay (works both before and after Marin shift!).
  double routeOffset = 0;
  final hmbTown = towns.where((t) => t.name == 'Half Moon Bay').firstOrNull;
  final hmbPlace = features.places
      .where((p) => p.name == 'Half Moon Bay')
      .firstOrNull;
  if (hmbTown != null && hmbPlace != null) {
    routeOffset = hmbTown.s0 - (hmbPlace.s - 3100);
  }

  // A) Green City Limit signs (with town name, population, elevation).
  final town = graph.tile.town;
  if (town != null) {
    // Anchor at the town's place entry along Highway 1 inside this tile, or
    // near the tile's northern highway entry so every town sample displays it!
    double? limitS;
    final matchedPlace = features.places
        .where((p) => p.name == town.name)
        .firstOrNull;
    if (matchedPlace != null) {
      final cand = (matchedPlace.s - 730).clamp(40.0, highway.length - 40);
      if (inTile(highway.at(cand).position)) limitS = cand;
    }
    if (limitS == null) {
      // Fallback: check shifted town.s0 or cached tile highway entry hint.
      final shifted = (town.s0 - routeOffset).clamp(40.0, highway.length - 40);
      if (inTile(highway.at(shifted).position)) {
        limitS = shifted;
      } else if (graph.highwayHint != null) {
        limitS = (graph.highwayHint! + 68.0).clamp(40.0, highway.length - 40);
      }
    }
    if (limitS != null && limitS < highway.length - 10) {
      // Nudge station cleanly halfway between 35 m roadside utility poles.
      final phase = ((limitS - 8.0) % 35.0 + 35.0) % 35.0;
      if (phase < 10.0) {
        limitS = (limitS + (14.0 - phase)).clamp(40.0, highway.length - 20);
      } else if (phase > 25.0) {
        limitS = (limitS - (phase - 21.0)).clamp(40.0, highway.length - 20);
      }
      final p = highway.at(limitS);
      final pave = Pavement.of(p);
      final base = p.position + p.right * (pave.right + 1.85);
      if (inTile(base)) {
        final width = math.max(2.35, town.name.length * .165 + .65);
        final pt = fit(base, 0, axis: p.right, width: width);
        if (pt != null) {
          posts(
            p,
            pt,
            width * .31,
            2.15 + (town.population > 0 ? 1.28 : .96) * .85,
            .9,
          );
          city(town, p, pt);
        }
      }
    }
  }

  // B) Junction signs with California route shields approaching major cross
  //    streets on Highway 1 (Lincoln Way, Judah St, San Mateo Rd / SR-92).
  final placedJunc = <V3>[];
  double? hwHint = graph.highwayHint;
  for (final sig in graph.signals) {
    if (!sig.isHighway) continue;
    final cross = sig.crossName;
    if (cross.isEmpty) continue;
    if (placedJunc.any((p) => (p - sig.center).length < 150)) continue;
    if (hwHint == null || !highway.passesNear(sig.center.x, sig.center.z)) {
      continue;
    }
    final sCross = hwHint = highway.project(
      sig.center.x,
      sig.center.z,
      hint: hwHint,
    );
    var sSign = (sCross - 58.0).clamp(16.0, highway.length - 20);
    // Keep junction sign cleanly between 35 m roadside utility poles.
    final phase = ((sSign - 8.0) % 35.0 + 35.0) % 35.0;
    if (phase < 10.0) {
      sSign = (sSign + (14.0 - phase)).clamp(16.0, highway.length - 20);
    } else if (phase > 25.0) {
      sSign = (sSign - (phase - 21.0)).clamp(16.0, highway.length - 20);
    }
    final p = highway.at(sSign);
    final pave = Pavement.of(p);
    final base = p.position + p.right * (pave.right + 1.95);
    if (!inTile(base)) continue;

    final upper = cross.toUpperCase();
    String? shield;
    String line1, line2, arrowKey;
    if (upper.contains('SAN MATEO')) {
      shield = 'ca_92';
      line1 = 'EAST  San Mateo';
      line2 = 'Half Moon Bay  Main St';
      arrowKey = 'arrow_left';
    } else if (upper.contains('LINCOLN')) {
      shield = 'ca_1';
      line1 = 'Golden Gate Park';
      line2 = 'Lincoln Way';
      arrowKey = 'arrow_right';
    } else if (upper.contains('JUDAH')) {
      shield = 'ca_1';
      line1 = 'Judah St  N-Judah';
      line2 = 'Ocean Beach  2 mi';
      arrowKey = 'arrow_right';
    } else if (upper.contains('IRVING')) {
      shield = null;
      line1 = 'Irving Street';
      line2 = 'Inner Sunset';
      arrowKey = 'arrow_left';
    } else {
      continue;
    }
    placedJunc.add(sig.center);
    final width = math.max(
      2.95,
      math.max(line1.length, line2.length) * .145 +
          (shield != null ? 1.25 : .8),
    );
    final pt = fit(base, 0, axis: p.right, width: width);
    if (pt != null) {
      posts(p, pt, width * .32, 2.25 + 1.24 * .85, .95);
      guide(p, pt, shield, line1, line2, arrowKey);
    }
  }
}
