import 'dart:math' as math;

import '../../core/contracts.dart';
import '../../core/lamps.dart';
import '../../core/road_line.dart';
import '../../core/solids.dart';
import '../clearance.dart';
import '../tree_data.dart';
import '../tree_planting.dart';
import 'street_graph.dart';
import 'town_data.dart';

enum Prop {
  mastSignal,
  steelLamp,
  heritageLamp,
  timberPole,
  treeWell,
  hydrantSf,
  hydrantYellow,
  bench,
  bin,
  busShelter,
  barricade,
  endFence,
}

typedef Stamp = void Function(
  Prop prop,
  V3 position,
  V3 right, {
  double width,
  double height,
  double depth,
});

/// One live 3-aspect signal head whose red/yellow/green lenses update every
/// frame from [SignalController].
class SignalHeadInstance {
  const SignalHeadInstance({
    required this.intersection,
    required this.axis,
    required this.worldPos,
    required this.faceRight,
    required this.faceNormal,
  });

  final SignalIntersection intersection;

  /// 0 = main/highway phase, 1 = cross-street phase.
  final int axis;

  /// Center of the middle (yellow) lens in world coordinates.
  final V3 worldPos;
  final V3 faceRight;
  final V3 faceNormal;
}

/// Exact mast-arm anchor recorded when a traffic signal pole is placed so
/// `StreetSignAtlas` bolts the overhead street name blade right onto the arm.
class MastArmSignAnchor {
  const MastArmSignAnchor({
    required this.worldPos,
    required this.armRight,
    required this.faceNormal,
    required this.label,
  });

  final V3 worldPos;
  final V3 armRight;
  final V3 faceNormal;
  final String label;
}

/// One street-lamp luminaire that glows warmly at dusk and night.
class LampGlowInstance {
  const LampGlowInstance(this.worldPos, this.right, [this.kind]);
  final V3 worldPos;
  final V3 right;

  /// The lamp that shines from here, if it is not the second glass of one.
  final LampKind? kind;
}

bool onWalk(StreetGraph graph, V3 p) {
  final hit = graph.surfaceAt(p.x, p.z);
  return hit != null &&
      (hit.part == StreetPart.walk || hit.part == StreetPart.corner);
}

/// Street hardware is batched separately from the tile's living plants.
Iterable<void> buildTileProps({
  required TreePlanting? trees,
  required StreetGraph graph,
  required Clearance clearance,
  required double Function(double x, double z) ground,
  required V3 origin,
  required Stamp tallProps,
  required Stamp smallProps,
  required List<SignalHeadInstance> signalHeads,
  required List<LampGlowInstance> lampGlows,
  required List<MastArmSignAnchor> armSigns,
  required List<Post> solidPosts,
  required List<Block> solidBlocks,
  required List<RoadLine> highways,
  List<MedianPlantSpot> medianPlantings = const [],
}) {
  final isCity = graph.tile.hasBuriedWires;
  final featured = graph.tile.isFeatured;
  final hwHints = StreetGraph.highwayHintsForTile(graph.tile, highways);
  V3? fit(
    Prop type,
    V3 point,
    double radius,
    double height, {
    V3? axis,
    double? width,
    double? depth,
    bool sidewalk = false,
  }) {
    final y = ground(point.x, point.z);
    // Include the part of the post sunk into the pavement as well as
    // the body above it, especially where two streets cross at grade.
    const below = .15;
    final spot = V3(point.x, y - below, point.z);
    final shape = axis == null
        ? Footprint(spot, radius, height + below)
        : Footprint.polygon(
            boxAt(spot, axis, width!, depth!, y - below, y + height),
          );
    final placed = clearance
        .place(
          type.name,
          shape,
          ground: (x, z) => ground(x, z) - below,
          suitable: sidewalk ? (p) => onWalk(graph, p) : null,
        )
        ?.base;
    return placed == null ? null : placed + const V3(0, below, 0);
  }

  final lampPositions = <V3>[];
  Iterable<void> signals() sync* {
    // 1. California mast-arm signals at every clustered SignalIntersection.
    for (var si = 0; si < graph.signals.length; si++) {
      final sig = graph.signals[si];
      final mainFwd = V3(
        math.sin(sig.mainHeading),
        0,
        -math.cos(sig.mainHeading),
      );
      final mainR = xzRight(mainFwd);
      final crossFwd = V3(
        math.sin(sig.crossHeading),
        0,
        -math.cos(sig.crossHeading),
      );
      final crossR = xzRight(crossFwd);

      // Place 2 opposing far-right mast arms on the main axis (+2 on cross axis
      // for major intersections) so every approach sees clear overhead signals!
      final corners = <(V3 pos, V3 armRight, int axis, String signLabel)>[
        // Southbound main approach sees far-right corner ahead-right.
        (
          sig.center +
              mainFwd * (sig.crossHalfWidth + 2.0) +
              mainR * (sig.mainHalfWidth + 1.5),
          mainR * -1, // arm reaches left over main lanes
          0,
          sig.crossName,
        ),
        // Northbound main approach sees opposite far-right corner.
        (
          sig.center -
              mainFwd * (sig.crossHalfWidth + 2.0) -
              mainR * (sig.mainHalfWidth + 1.5),
          mainR,
          0,
          sig.crossName,
        ),
      ];
      if (sig.crossName.isNotEmpty) {
        corners.add((
          sig.center +
              crossFwd * (sig.mainHalfWidth + 2.0) +
              crossR * (sig.crossHalfWidth + 1.5),
          crossR * -1,
          1,
          sig.mainName,
        ));
        corners.add((
          sig.center -
              crossFwd * (sig.mainHalfWidth + 2.0) -
              crossR * (sig.crossHalfWidth + 1.5),
          crossR,
          1,
          sig.mainName,
        ));
      }

      for (final (point, armR, axis, signLabel) in corners) {
        final pos = fit(Prop.mastSignal, point, .30, 8.5);
        if (pos == null) continue;
        final y = ground(pos.x, pos.z);
        final localPos = V3(
          pos.x - origin.x,
          y - 0.08 - origin.y,
          pos.z - origin.z,
        );
        tallProps(Prop.mastSignal, localPos, armR);
        solidPosts.add(Post(pos.x, pos.z, 0.22, y - .08, y + 7, Solid.pole));

        // Register live LED lens heads at the front mouth of the visors so
        // approaching drivers see bright red/amber/green lamps from 150+ m!
        final localZ = V3(-armR.z, 0, armR.x);
        final faceNormal = localZ * -1; // faces approaching drivers!
        for (final (hx, hy, hz) in const [
          (3.4, 5.78, -0.32),
          (6.8, 5.88, -0.32),
          (0.30, 3.88, -0.50),
        ]) {
          final worldHead =
              V3(pos.x, y - 0.08 + hy, pos.z) + armR * hx + localZ * hz;
          signalHeads.add(
            SignalHeadInstance(
              intersection: sig,
              axis: axis,
              worldPos: worldHead,
              faceRight: armR,
              faceNormal: faceNormal,
            ),
          );
        }
        // Mount the overhead street name blade cleanly ABOVE the mast arm bar
        // (y + 6.52) on steel clips so the mast arm beam never crosses the text!
        if (signLabel.isNotEmpty) {
          final bladeWorld = V3(pos.x, y - 0.08 + 6.52, pos.z) + armR * 5.1;
          armSigns.add(
            MastArmSignAnchor(
              worldPos: bladeWorld,
              armRight: armR,
              faceNormal: faceNormal,
              label: signLabel,
            ),
          );
        }
        // Also add luminaire glow at top of signal pole.
        lampGlows.add(
          LampGlowInstance(
            V3(pos.x, y + 8.05, pos.z) + armR * 2.3,
            armR,
            LampKind.post,
          ),
        );
      }
      if (si % 4 == 3) yield null;
    }
    yield null;
  }

  Iterable<void> lamps() sync* {
    // 2. Street lamps: sleek steel cobrahead lamps in cities & arterials, and
    //    old-style fluted cast-iron heritage lantern lamps on featured Main St!
    void placeLamp(V3 point, V3 armRight, {bool heritage = false}) {
      final minSpace = heritage ? 18.0 : 24.0;
      if (lampPositions.any((p) => xzDist(p, point) < minSpace)) return;
      final pos = fit(
        heritage ? Prop.heritageLamp : Prop.steelLamp,
        point,
        .20,
        heritage ? 5 : 9,
      );
      if (pos == null) return;
      lampPositions.add(pos);
      final y = ground(pos.x, pos.z);
      if (heritage) {
        tallProps(
          Prop.heritageLamp,
          V3(pos.x - origin.x, y - 0.04 - origin.y, pos.z - origin.z),
          armRight,
        );
        solidPosts.add(Post(pos.x, pos.z, 0.14, y - .04, y + 5.0, Solid.pole));
        lampGlows.add(LampGlowInstance(V3(pos.x, y + 4.72, pos.z), armRight));
        lampGlows.add(
          LampGlowInstance(
            V3(pos.x, y + 4.86, pos.z) + armRight * 0.52,
            armRight,
            LampKind.lantern,
          ),
        );
      } else {
        tallProps(
          Prop.steelLamp,
          V3(pos.x - origin.x, y - 0.05 - origin.y, pos.z - origin.z),
          armRight,
        );
        solidPosts.add(Post(pos.x, pos.z, 0.16, y - .05, y + 8.5, Solid.pole));
        lampGlows.add(
          LampGlowInstance(
            V3(pos.x, y + 8.75, pos.z) + armRight * 2.25,
            armRight,
            LampKind.post,
          ),
        );
      }
    }

    for (final t in graph.tile.things) {
      if (t.kind == 'lamp') {
        final r = V3(math.cos(t.heading), 0, math.sin(t.heading));
        placeLamp(t.position, r);
      }
    }

    // Place street lamps (heritage lamps on featured Main St, steel lamps elsewhere).
    for (var si = 0; si < graph.segments.length; si++) {
      final seg = graph.segments[si];
      if (seg.street.isHighway || seg.street.roadClass < 2) continue;
      final isMain = featured && seg.street.isMainStreet;
      if (seg.usableLength < (isMain ? 16.0 : 34.0)) continue;
      if (seg.street.walkRight <= 0 && seg.street.walkLeft <= 0) continue;
      final sides = isMain
          ? const [-1, 1]
          : [seg.street.walkRight > 0 ? 1 : -1];
      final step = isMain ? 22.0 : (seg.street.roadClass >= 3 ? 38.0 : 52.0);
      for (final side in sides) {
        final walk = side > 0 ? seg.street.walkRight : seg.street.walkLeft;
        if (walk <= 0) continue;
        for (
          var along = seg.startSetback + (isMain ? 8.0 : 16.0);
          along < seg.length - seg.endSetback - (isMain ? 8.0 : 16.0);
          along += step
        ) {
          final pos = seg.pointAt(along, side * (seg.street.halfWidth + 0.58));
          placeLamp(pos, seg.right * -side.toDouble(), heritage: isMain);
        }
      }
      if (si % 16 == 15) yield null;
    }
  }

  Iterable<void> plantings() sync* {
    if (featured && trees != null) {
      final treePositions = <V3>[];
      void well(Post post, V3 point, V3 right, double scale) {
        solidPosts.add(post);
        treePositions.add(point);
        tallProps(
          Prop.treeWell,
          point - origin,
          right,
          width: scale,
          height: scale,
          depth: scale,
        );
      }

      for (var mi = 0; mi < medianPlantings.length; mi++) {
        final spot = medianPlantings[mi];
        final p = spot.position - const V3(0, .04, 0);
        if (spot.wantsTree && !treePositions.any((t) => xzDist(t, p) < 16)) {
          final scale = .88 + ((mi * 37) % 25) * .01;
          final trunk = trees.plant(
            TreeModel.ornamental,
            p.x,
            p.y,
            p.z,
            6.2 * scale,
            mi * 1.17,
            4.4 * scale,
            1,
            (mi % 17) / 17,
            0,
            well: scale,
            kind: 'streetTree',
          );
          if (trunk != null) well(trunk, p, spot.right, scale);
        } else {
          final scale = .85 + ((mi * 29) % 35) * .01;
          trees.plant(
            TreeModel.shrub,
            p.x,
            p.y,
            p.z,
            .78 + ((mi * 17) % 30) * .01,
            mi * 1.17,
            1.8 * scale,
            1,
            (mi % 13) / 13,
            0,
            kind: 'medianShrub',
          );
        }
        if (mi % 24 == 23) yield null;
      }

      // Sidewalk street trees lining Main Street (both sides) and featured avenues
      // (skip narrow tramway boarding islands so trees never collide with catenary).
      for (var si = 0; si < graph.segments.length; si++) {
        final seg = graph.segments[si];
        if (seg.street.isHighway ||
            seg.street.tram ||
            seg.street.roadClass < 3) {
          continue;
        }
        final isMain = seg.street.isMainStreet;
        if (!isMain && seg.usableLength < 36.0) continue;
        final step = isMain ? 16.0 : 28.0;
        for (final side in const [-1, 1]) {
          final walk = side > 0 ? seg.street.walkRight : seg.street.walkLeft;
          if (walk < 1.5) continue;
          for (
            var along = seg.startSetback + 11.0;
            along < seg.length - seg.endSetback - 11.0;
            along += step
          ) {
            if (seg.driveways.any(
              (d) => d.side == side && (d.along - along).abs() < 4.5,
            )) {
              continue;
            }
            final pos = seg.pointAt(
              along,
              side * (seg.street.halfWidth + 0.85),
            );

            if (treePositions.any((t) => xzDist(t, pos) < 12.0)) continue;
            if (lampPositions.any((l) => xzDist(l, pos) < 4.5)) continue;
            if (graph.busStops.any((b) => xzDist(b.position, pos) < 7.0)) {
              continue;
            }
            final seed = (pos.x * 13 + pos.z * 29).round().abs();
            final sc = (isMain ? .86 : .94) + (seed % 22) * .01;
            final rot = (seed % 360) * math.pi / 180;
            final model = seed % 4 == 0
                ? TreeModel.plane
                : TreeModel.ornamental;
            double soil(double x, double z) => ground(x, z) + .14;
            final trunk = trees.plant(
              model,
              pos.x,
              soil(pos.x, pos.z),
              pos.z,
              6.2 * sc,
              rot,
              4.5 * sc,
              1,
              (seed % 23) / 23,
              0,
              well: sc,
              kind: 'streetTree',
              ground: soil,
              suitable: (v) => onWalk(graph, v),
            );
            if (trunk == null) continue;
            well(
              trunk,
              V3(trunk.x, soil(trunk.x, trunk.z), trunk.z),
              V3(math.cos(rot), 0, math.sin(rot)),
              sc,
            );
          }
        }
        if (si % 16 == 15) yield null;
      }
    }
  }

  Iterable<void> timberPoles() sync* {
    // 3. Coastal timber poles (only where `.st` explicitly has `pole` things,
    //    NOT in buried-wire cities, NOT near Highway 1 signs, NOT on Main St!).
    if (!isCity) {
      final mainSegs = [
        for (final seg in graph.segments)
          if (seg.street.isMainStreet) seg,
      ];
      for (var ti = 0; ti < graph.tile.things.length; ti++) {
        final t = graph.tile.things[ti];
        if (ti % 24 == 23) yield null;
        if (t.kind != 'pole') continue;
        // Keep side-street timber poles well clear of Highway 1 signs & Main St.
        var nearHw = false;
        for (var i = 0; i < highways.length; i++) {
          if (hwHints[i] == null) continue;
          final r = highways[i];
          if (!r.passesNear(t.x, t.z)) continue;
          final s = hwHints[i] = r.project(t.x, t.z, hint: hwHints[i]);
          if (xzDist(r.at(s).position, t.position) < 28.0) {
            nearHw = true;
            break;
          }
        }
        if (nearHw) continue;
        if (featured &&
            mainSegs.any((ms) => ms.project(t.x, t.z).distSq < 18.0 * 18.0)) {
          continue;
        }
        final pole = fit(Prop.timberPole, t.position, .18, 9.6);
        if (pole == null) continue;
        final y = ground(pole.x, pole.z);
        final r = V3(math.cos(t.heading), 0, math.sin(t.heading));
        tallProps(
          Prop.timberPole,
          V3(pole.x - origin.x, y - 0.1 - origin.y, pole.z - origin.z),
          r,
        );
        solidPosts.add(Post(pole.x, pole.z, 0.18, y - .1, y + 9.5, Solid.pole));
      }
    }
    yield null;
  }

  Iterable<void> furniture() sync* {
    // 4. Bus shelters (plus companion sidewalk trash bin!) along Highway 1 & arterials.
    for (final stop in graph.busStops) {
      final fwd = V3(math.sin(stop.heading), 0, -math.cos(stop.heading));
      final localR = fwd * stop.side.toDouble();
      final shelter = fit(
        Prop.busShelter,
        stop.position,
        0,
        2.55,
        axis: localR,
        width: 1.89,
        depth: .78,
        sidewalk: true,
      );
      if (shelter == null) continue;
      final y = shelter.y;
      tallProps(
        Prop.busShelter,
        V3(shelter.x - origin.x, y - 0.02 - origin.y, shelter.z - origin.z),
        localR,
      );
      solidBlocks.add(
        streetBox(shelter, stop.heading, 0.78, 1.89, y - .02, y + 2.5),
      );
      // Companion sidewalk trash bin right beside every bus shelter.
      final binPos = fit(
        Prop.bin,
        stop.position + fwd * 2.45,
        .34,
        1.15,
        sidewalk: true,
      );
      if (binPos == null) continue;
      final binY = ground(binPos.x, binPos.z);
      smallProps(
        Prop.bin,
        V3(binPos.x - origin.x, binY + 0.14 - origin.y, binPos.z - origin.z),
        localR,
      );
      solidPosts.add(
        Post(binPos.x, binPos.z, 0.28, binY, binY + 1.0, Solid.sign),
      );
    }

    // 4b. Featured Main Street & busy corner sidewalk benches & trash bins.
    if (featured) {
      final benchPlaced = <V3>[];
      for (final seg in graph.segments) {
        if (seg.street.isHighway || seg.street.roadClass < 3) continue;
        final isMain = seg.street.isMainStreet;
        if (!isMain && seg.usableLength < 30.0) continue;
        for (final side in const [-1, 1]) {
          final walk = side > 0 ? seg.street.walkRight : seg.street.walkLeft;
          if (walk < 1.8) continue;
          final along = seg.startSetback + seg.usableLength * 0.52;
          var pos = seg.pointAt(
            along,
            side * (seg.street.halfWidth + walk - 0.55),
          );
          if (benchPlaced.any((p) => xzDist(p, pos) < (isMain ? 24.0 : 52.0))) {
            continue;
          }
          final bench = fit(
            Prop.bench,
            pos,
            0,
            1,
            axis: seg.forward,
            width: .875,
            depth: .27,
            sidewalk: true,
          );
          if (bench == null) continue;
          pos = bench;
          benchPlaced.add(pos);
          final y = ground(pos.x, pos.z);
          final r = seg.forward * side.toDouble();
          smallProps(
            Prop.bench,
            V3(pos.x - origin.x, y + 0.14 - origin.y, pos.z - origin.z),
            r,
          );
          solidBlocks.add(boxAt(pos, r, .875, .27, y - .1, y + 1));
          final binPos = fit(
            Prop.bin,
            bench + seg.forward * 1.35,
            .34,
            1.15,
            sidewalk: true,
          );
          if (binPos == null) continue;
          final by = ground(binPos.x, binPos.z);
          smallProps(
            Prop.bin,
            V3(binPos.x - origin.x, by + 0.14 - origin.y, binPos.z - origin.z),
            r,
          );
          solidPosts.add(
            Post(binPos.x, binPos.z, 0.28, by, by + 1.0, Solid.sign),
          );
        }
      }
    }
  }

  Iterable<void> fixtures() sync* {
    // 5. Hydrants, benches, and trash bins from `.st` `things`.
    final hydMesh = isCity ? Prop.hydrantSf : Prop.hydrantYellow;
    for (var ti = 0; ti < graph.tile.things.length; ti++) {
      final t = graph.tile.things[ti];
      final r = V3(math.cos(t.heading), 0, math.sin(t.heading));
      final type = switch (t.kind) {
        'hydrant' => hydMesh,
        'bench' => Prop.bench,
        'bin' => Prop.bin,
        _ => null,
      };
      if (type == null) continue;
      final bench = type == Prop.bench;
      final pos = fit(
        type,
        t.position,
        type == Prop.bin ? .34 : .2,
        1.05,
        axis: bench ? r : null,
        width: .875,
        depth: .27,
        sidewalk: true,
      );
      if (pos == null) continue;
      smallProps(type, pos - origin - const V3(0, .02, 0), r);
      if (bench) {
        solidBlocks.add(boxAt(pos, r, .875, .27, pos.y - .1, pos.y + .9));
      } else {
        solidPosts.add(
          Post(
            pos.x,
            pos.z,
            type == Prop.bin ? .28 : .18,
            pos.y - .1,
            pos.y + 1,
            type == Prop.bin ? Solid.sign : Solid.pole,
          ),
        );
      }
      if (ti % 40 == 39) yield null;
    }

    // 6. Natural side-street ends (~300 m off Highway 1): striped barricades or
    //    wood/wire closure fences — real physical solids, NEVER invisible walls!
    for (final cap in graph.endCaps) {
      final fwd = V3(math.sin(cap.heading), 0, -math.cos(cap.heading));
      final r = xzRight(fwd);
      final scale = (cap.width / 5.6).clamp(.8, 1.8);
      final fence = cap.kind == EndCapKind.barricadeFence;
      if (!fence && cap.kind != EndCapKind.parkedVan) continue;
      final type = fence ? Prop.endFence : Prop.barricade;
      final half = fence ? 2.8 * scale : 3.4;
      final pos = fit(
        type,
        cap.position,
        0,
        1.6,
        axis: r,
        width: half,
        depth: .6,
      );
      if (pos == null) continue;
      final local = pos - origin;
      if (fence) {
        smallProps(type, local, r, width: scale);
        solidBlocks.add(boxAt(pos, r, half, .6, pos.y - .15, pos.y + 1.6));
      } else {
        for (final shift in [-1.4, 1.4]) {
          smallProps(type, local + r * shift, r);
          solidBlocks.add(
            boxAt(pos + r * shift, r, 1.32, .6, pos.y - .15, pos.y + 1.6),
          );
        }
      }
    }
    yield null;
  }

  return signals()
      .followedBy(lamps())
      .followedBy(plantings())
      .followedBy(timberPoles())
      .followedBy(furniture())
      .followedBy(fixtures());
}

Block streetBox(
  V3 center,
  double heading,
  double halfW,
  double halfL,
  double low,
  double high,
) {
  final f = V3(math.sin(heading), 0, -math.cos(heading));
  final r = xzRight(f);
  return Block(
    [
      center - r * halfW - f * halfL,
      center + r * halfW - f * halfL,
      center + r * halfW + f * halfL,
      center - r * halfW + f * halfL,
    ],
    low,
    high,
  );
}

Block? parkedBlock(ParkedSlot slot, double y, Clearance clearance) {
  final shape = streetBox(
    slot.position,
    slot.heading,
    slot.halfWidth,
    slot.length * .5,
    y - .3,
    y + 1.85,
  );
  // Driveway spaces can reach beyond the end of a trimmed street.
  if (clearance.overlapsLandmark(shape)) {
    clearance.recordChange('parked', moved: false);
    return null;
  }
  return clearance.place('parked', Footprint.polygon(shape))?.block;
}

/// The same spans supply the visible fence rails and the collision faces.
Iterable<(V3, V3, Block)> fenceSpans(
  StreetFence fence,
  GroundHeight ground,
  Clearance clearance,
) sync* {
  if (fence.kind == 'hedge') return; // Planted as individual shrubs by Growth.
  final h = fence.height.clamp(.7, 2.4);
  final thick = switch (fence.kind) {
    'wall' => .22,
    _ => .10,
  };
  for (var i = 1; i < fence.points.length; i++) {
    final p = fence.points[i - 1], q = fence.points[i];
    final d = q - p;
    if (d.length < .3) continue;
    final a = V3(p.x, ground(p.x, p.z), p.z),
        b = V3(q.x, ground(q.x, q.z), q.z);
    final block = boxAt(
      (a + b) * .5,
      d.unit,
      d.length * .5,
      thick * .5,
      math.min(a.y, b.y) - .15,
      math.max(a.y, b.y) + h,
    );
    if (clearance.place('fence', Footprint.polygon(block)) != null) {
      yield (a, b, block);
    }
  }
}

Iterable<(Post, Post)> tramSupports(
  StreetSegment seg,
  StreetElevations elev,
  Clearance clearance,
) sync* {
  final half = seg.street.halfWidth + math.max(seg.street.walkLeft, 1.8);
  for (var s = 12.0; s < seg.length - 8; s += 26) {
    final c = seg.pointAt(s);
    final y = elev.asphaltY(c.x, c.z) + 5.59;
    Post post(V3 p) =>
        Post(p.x, p.z, .11, elev.ground(p.x, p.z) - .1, y + .35, Solid.pole);
    final a = post(c - seg.right * half), b = post(c + seg.right * half);
    bool safe(Post p) => clearance.canStand(
      Footprint(V3(p.x, p.low, p.z), p.radius, p.high - p.low),
    );
    if (safe(a) && safe(b)) {
      yield (a, b);
    } else {
      clearance.dropped += 2;
    }
  }
}
