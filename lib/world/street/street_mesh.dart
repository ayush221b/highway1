/// Incremental (`sync*`) geometry builders for town streets: asphalt ribbons,
/// rounded intersection polygons, curbs with ADA ramps, sidewalks with garage
/// driveway cuts, crosswalks, stop bars, arrows, tram rails + overhead wire,
/// planted town medians, and street fences.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';

import '../../core/contracts.dart';
import '../roadside/geometry.dart';
import '../../core/solids.dart';
import '../clearance.dart';
import 'street_layout.dart';
import 'street_graph.dart';
import 'town_data.dart';

const _up = V3(0, 1, 0);

/// Shared materials used by all streamed street tiles.
class StreetMaterials {
  StreetMaterials({
    required this.asphalt,
    required this.sidewalk,
    required this.paint,
    required this.steel,
    required this.wire,
    required this.fence,
    required this.medianGreen,
    required this.signalLight,
  });

  final FmatMaterial asphalt;
  final FmatMaterial sidewalk;
  final Material paint;
  final Material steel;
  final Material wire;
  final Material fence;
  final Material medianGreen;
  final FmatMaterial signalLight;

  static Future<StreetMaterials> load({
    required FmatMaterial sidewalkMaterial,
    required Texture2D asphaltCol,
    required Texture2D asphaltNor,
  }) async {
    final (asphalt, signalLight) = await (
      loadFmatMaterial('assets/materials/street.fmat'),
      loadFmatMaterial('assets/materials/signal.fmat'),
    ).wait;
    asphalt.parameters
      ..setTextureSource('asphalt_col', asphaltCol)
      ..setTextureSource('asphalt_nor', asphaltNor);
    signalLight.doubleSided = true;

    final paint = PhysicallyBasedMaterial()
      ..metallicFactor = 0.05
      ..roughnessFactor = 0.78
      ..doubleSided = true;
    final steel = PhysicallyBasedMaterial()
      ..metallicFactor = 0.72
      ..roughnessFactor = 0.36;
    final wire = PhysicallyBasedMaterial()
      ..metallicFactor = 0.15
      ..roughnessFactor = 0.72
      ..doubleSided = true
      ..baseColorFactor = linearColor(0x282828);
    final fence = PhysicallyBasedMaterial()
      ..metallicFactor = 0.0
      ..roughnessFactor = 0.88
      ..doubleSided = true;
    final medianGreen = PhysicallyBasedMaterial()
      ..metallicFactor = 0.0
      ..roughnessFactor = 0.92;

    return StreetMaterials(
      asphalt: asphalt,
      sidewalk: sidewalkMaterial,
      paint: paint,
      steel: steel,
      wire: wire,
      fence: fence,
      medianGreen: medianGreen,
      signalLight: signalLight,
    );
  }

  void setWetness(double v) => asphalt.parameters.setFloat('wetness', v);
  void setNight(double v) => signalLight.parameters.setFloat('night', v);
}

MeshGeometry _asphaltMesh(StreetAsphalt mesh) => MeshGeometry.fromArrays(
  positions: Float32List.fromList(mesh.p),
  normals: Float32List.fromList(mesh.n),
  texCoords: Float32List.fromList(mesh.uv0),
  texCoords1: Float32List.fromList(mesh.uv1),
  colors: Float32List.fromList(mesh.col),
  indices: mesh.idx,
  retainCpuData: false,
);

/// Builds all static street meshes (asphalt, sidewalks, markings, tram rails
/// & overhead wire, fences, and planted/concrete medians) into LOD child nodes.
Iterable<void> buildStreetMeshes(
  StreetGraph graph,
  StreetElevations elev,
  V3 origin,
  StreetMaterials mats, {
  required Clearance clearance,
  required List<Post> solidPosts,
  required List<Block> solidBlocks,
  required Node baseNode,
  required Node midNode,
  required Node detailNode,
  List<MedianPlantSpot>? medianPlantings,
}) sync* {
  final walk = Blocks(textured: true, capacity: 4096);
  // Batch ALL vertex-colored surface/marking/median/rail/wire/fence geometry
  // into ONE single mesh per tile (cuts 10 draws/tile down to 1 scene draw, 0 shadows!).
  final markings = Blocks(painted: true, capacity: 4096);
  final rails = markings;
  final wires = markings;
  final fences = markings;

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
          if (color != null) markings.color = linearColor(color);
          (color == null ? walk : markings).quad(
            a,
            b,
            c,
            d,
            lowerNormal: lowerNormal,
            upperNormal: upperNormal,
            u0: u0,
            u1: u1,
            v0: v0,
            v1: v1,
          );
        },
  );
  yield* buildStreetPaving(
    graph,
    elev,
    origin,
    paving,
    medianPlantings: medianPlantings,
  );
  final asphalt = paving.asphalt;

  for (var si = 0; si < graph.segments.length; si++) {
    final seg = graph.segments[si];
    if (seg.street.isHighway || !seg.street.drivable) continue;
    if (seg.usableLength < 0.4) continue;

    final st = seg.street;
    // 3. Tram rails across Highway 1 & overhead catenary wires along all tram streets.
    if (st.tram && st.roadClass >= 2) {
      _buildTramOverlay(rails, wires, seg, elev, origin, clearance, solidPosts);
    }

    // 4. Turn / through lane arrows approaching signalized or collector junctions,
    //    plus 45-degree diagonal parking stall stripes on featured Main Street!
    if (st.roadClass >= 3 && seg.usableLength > 24.0) {
      _buildLaneArrows(markings, seg, elev, origin);
    }
    if (graph.tile.isFeatured && st.isMainStreet && st.width >= 9.0) {
      _buildDiagonalStalls(markings, seg, elev, origin);
    }

    if (si % 4 == 3) yield null;
  }

  // 5. Non-overlapping intersection asphalt polygons, rounded curb returns,
  //    ADA tactile ramps, crosswalk zebra/brick stripes, and stop bars.
  for (var ji = 0; ji < graph.junctions.length; ji++) {
    final junc = graph.junctions[ji];

    for (final fillet in junc.fillets) {
      _buildTactilePad(markings, fillet, elev, origin, clearance);
    }
    for (final arm in junc.arms) {
      if (arm.hasZebra) {
        _buildCrosswalk(
          markings,
          junc.center,
          arm,
          elev,
          origin,
          texturedBrick:
              graph.tile.isFeatured && arm.segment.street.isMainStreet,
        );
      }
      if (arm.hasZebra || arm.hasStop || junc.hasSignal) {
        _buildStopBar(markings, junc.center, arm, elev, origin);
      }
    }
    if (ji % 4 == 3) yield null;
  }

  // 6. Highway 1 crosswalks & stop bars at every signalized Highway 1 crossing.
  for (final sig in graph.signals) {
    if (!sig.isHighway) continue;
    for (final app in sig.stopLines) {
      if (!app.isHighway) continue;
      _buildHighwayCrosswalkAndStop(markings, app, elev, origin);
    }
  }
  yield null;

  // 7. Bus stop curb paint (California red curb) & pavement box.
  for (final stop in graph.busStops) {
    _buildBusStopMarkings(markings, stop, elev, origin);
  }

  // 9. Fences, hedges & garden walls from `.st`.
  for (var fi = 0; fi < graph.tile.fences.length; fi++) {
    _buildFence(
      fences,
      graph.tile.fences[fi],
      elev.ground,
      origin,
      clearance,
      solidBlocks,
    );
    if (fi % 12 == 11) yield null;
  }

  // Attach batched meshes one per yield so GPU uploads never hitch a frame.
  // Flat ground-hugging street geometry NEVER needs to cast shadows!
  // Far tiles show ONLY `baseNode` (`StreetAsphalt` = 1 mesh, 0 shadows).
  if (!asphalt.isEmpty) {
    baseNode.add(
      Node(
        name: 'StreetAsphalt',
        mesh: Mesh(_asphaltMesh(asphalt), mats.asphalt),
      )..shadowCastingMode = ShadowCastingMode.off,
    );
    yield null;
  }
  if (!walk.empty) {
    midNode.add(
      Node(name: 'StreetSidewalks', mesh: Mesh(walk.mesh(), mats.sidewalk))
        ..shadowCastingMode = ShadowCastingMode.off,
    );
    yield null;
  }
  if (!markings.empty) {
    midNode.add(
      Node(name: 'StreetMarkings', mesh: Mesh(markings.mesh(), mats.paint))
        ..shadowCastingMode = ShadowCastingMode.off,
    );
    yield null;
  }
}

void _buildTactilePad(
  Blocks markings,
  CornerFillet fillet,
  StreetElevations elev,
  V3 origin,
  Clearance clearance,
) {
  final curb = fillet.curbArc, outer = fillet.outerArc;
  if (outer.length != curb.length) return;
  // California yellow truncated-dome ADA tactile warning pad on the curb ramp.
  if (fillet.hasRamp && curb.length >= 3) {
    final midIdx = curb.length ~/ 2;
    final c = curb[midIdx], o = outer[midIdx];
    final dirOut = (o - c).unit;
    final tang = xzRight(dirOut);
    final padC = c + dirOut * 0.45;
    if (!elev.onHighwayPavement(padC.x, padC.z, margin: 0.2)) {
      final y = elev.asphaltY(padC.x, padC.z) + 0.065;
      final p = V3(padC.x, y, padC.z);
      if (!clearance.canStand(Footprint(p, .61, .02))) return;
      markings.color = linearColor(0xdca91a);
      _flatQuad(markings, padC, tang, dirOut, 0.52, 0.30, y, origin);
    }
  }
}

void _buildDiagonalStalls(
  Blocks markings,
  StreetSegment seg,
  StreetElevations elev,
  V3 origin,
) {
  final from = seg.startSetback + 5.5;
  final to = seg.length - seg.endSetback - 5.5;
  if (to - from < 6.0) return;
  final hw = seg.street.halfWidth;
  markings.color = linearColor(0xe5e0d2);
  for (final side in const [-1, 1]) {
    final angle = side > 0 ? math.pi * 0.25 : -math.pi * 0.75;
    final ca = math.cos(angle), sa = math.sin(angle);
    final stallFwd = V3(
      seg.forward.x * ca - seg.forward.z * sa,
      0,
      seg.forward.x * sa + seg.forward.z * ca,
    ).unit;
    final stallRight = xzRight(stallFwd);
    for (var along = from; along <= to; along += 3.35) {
      final mid = seg.pointAt(along, side * (hw - 2.05));
      if (elev.onHighwayPavement(mid.x, mid.z, margin: 0.2)) continue;
      final y = elev.markingY(mid.x, mid.z);
      _flatQuad(markings, mid, stallRight, stallFwd, 0.055, 2.15, y, origin);
    }
  }
}

void _buildCrosswalk(
  Blocks markings,
  V3 juncCenter,
  JunctionArm arm,
  StreetElevations elev,
  V3 origin, {
  bool texturedBrick = false,
}) {
  if (arm.segment.street.isHighway) return;
  final pos = juncCenter + arm.outDir * (arm.setback + 1.45);
  if (elev.onHighwayPavement(pos.x, pos.z, margin: -0.5)) return;
  final span = arm.halfWidth - 0.55;
  if (span < 1.2) return;

  if (texturedBrick) {
    // Half Moon Bay Main St / Carmel Ocean Ave decorative brick-paver crossing:
    // pale concrete soldier borders framing alternating terracotta brick bands.
    final centerY = elev.markingY(pos.x, pos.z);
    markings.color = linearColor(0xdad4c6);
    for (final dOff in const [-1.42, 1.42]) {
      final b = pos + arm.outDir * dOff;
      _flatQuad(
        markings,
        b,
        arm.outRight,
        arm.outDir,
        span,
        0.18,
        elev.markingY(b.x, b.z),
        origin,
      );
    }
    const brickColors = [0x9c4e36, 0x8b442f, 0xa85b3f, 0x7e3d2b];
    var bi = 0;
    for (var x = -span + 0.32; x <= span - 0.32; x += 0.64) {
      for (final row in const [-0.82, 0.0, 0.82]) {
        final c = pos + arm.outRight * x + arm.outDir * row;
        markings.color = linearColor(brickColors[(bi++) % brickColors.length]);
        _flatQuad(
          markings,
          c,
          arm.outRight,
          arm.outDir,
          0.29,
          0.37,
          centerY,
          origin,
        );
      }
    }
    return;
  }

  markings.color = linearColor(0xeae6d8);
  const barHalfW = 0.24, barHalfL = 1.25, pitch = 1.05;
  for (var x = -span + 0.4; x <= span - 0.4; x += pitch) {
    final c = pos + arm.outRight * x;
    final y = elev.markingY(c.x, c.z);
    _flatQuad(
      markings,
      c,
      arm.outRight,
      arm.outDir,
      barHalfW,
      barHalfL,
      y,
      origin,
    );
  }
}

void _buildStopBar(
  Blocks markings,
  V3 juncCenter,
  JunctionArm arm,
  StreetElevations elev,
  V3 origin,
) {
  if (arm.segment.street.isHighway) return;
  final st = arm.segment.street;
  if (st.roadClass < 2) return;
  final dist = arm.setback + (arm.hasZebra ? 3.55 : 1.15);
  if (dist > arm.segment.length - 2.0) return;

  // Approach lanes sit on the LEFT side of `arm.outDir` (since right-hand
  // driving into the junction approaches along `-arm.outDir`, whose right is
  // `-arm.outRight`). On a one-way arm heading away from junction, skip.
  if (st.oneWay && arm.atStart) return;
  final barCenterOff = st.oneWay ? 0.0 : -arm.halfWidth * 0.5;
  final barHalfW = st.oneWay
      ? (arm.halfWidth - 0.45)
      : (arm.halfWidth * 0.5 - 0.3);
  if (barHalfW < 0.7) return;

  final c = juncCenter + arm.outDir * dist + arm.outRight * barCenterOff;
  if (elev.onHighwayPavement(c.x, c.z, margin: 0.2)) return;
  final y = elev.markingY(c.x, c.z);
  markings.color = linearColor(0xeae6d8);
  _flatQuad(markings, c, arm.outRight, arm.outDir, barHalfW, 0.23, y, origin);
}

void _buildHighwayCrosswalkAndStop(
  Blocks markings,
  StopApproach app,
  StreetElevations elev,
  V3 origin,
) {
  final r = xzRight(app.approachDir);
  final span = math.min(app.halfWidth, 6.2);
  markings.color = linearColor(0xeae6d8);

  // White limit / stop bar across approach lanes.
  final stopY = elev.markingY(app.stopPos.x, app.stopPos.z);
  _flatQuad(
    markings,
    app.stopPos,
    r,
    app.approachDir,
    span * 0.88,
    0.25,
    stopY,
    origin,
  );

  // Continental white crosswalk bars 1.8 m ahead of stop bar.
  final cwCenter = app.stopPos + app.approachDir * 2.0;
  for (var x = -span + 0.6; x <= span - 0.6; x += 1.15) {
    final c = cwCenter + r * x;
    final y = elev.markingY(c.x, c.z);
    _flatQuad(markings, c, r, app.approachDir, 0.26, 1.35, y, origin);
  }

  // Straight & left-turn pavement arrows 11 m back from stop bar.
  final arrowBase = app.stopPos - app.approachDir * 11.0;
  for (final laneX in [-span * 0.55, 0.0, span * 0.55]) {
    final c = arrowBase + r * laneX;
    final y = elev.markingY(c.x, c.z);
    _drawArrow(
      markings,
      c,
      r,
      app.approachDir,
      y,
      origin,
      leftTurn: laneX < -1.0,
    );
  }
}

void _buildLaneArrows(
  Blocks markings,
  StreetSegment seg,
  StreetElevations elev,
  V3 origin,
) {
  if (seg.length < 30.0) return;
  markings.color = linearColor(0xe2dfd1);
  // Paint an approach arrow 12 m before the end junction.
  final along = seg.length - seg.endSetback - 12.0;
  if (along <= seg.startSetback + 5.0) return;
  final laneOff = seg.street.oneWay ? 0.0 : seg.street.halfWidth * 0.45;
  final c = seg.pointAt(along, laneOff);
  if (elev.onHighwayPavement(c.x, c.z, margin: 0.4)) return;
  final y = elev.markingY(c.x, c.z);
  _drawArrow(markings, c, seg.right, seg.forward, y, origin);
}

void _drawArrow(
  Blocks m,
  V3 center,
  V3 right,
  V3 fwd,
  double y,
  V3 origin, {
  bool leftTurn = false,
}) {
  // Shaft (0.24 m wide x 2.2 m long) + arrowhead triangle.
  _flatQuad(m, center - fwd * 0.5, right, fwd, 0.12, 1.05, y, origin);
  final tip = center + fwd * 1.45;
  final baseL = center + fwd * 0.45 - right * 0.42;
  final baseR = center + fwd * 0.45 + right * 0.42;
  V3 loc(V3 p) => V3(p.x - origin.x, y - origin.y, p.z - origin.z);
  m.triangle(loc(baseL), loc(tip), loc(baseR));

  if (leftTurn) {
    final arm = center + fwd * 0.3 - right * 0.45;
    _flatQuad(m, arm, fwd, right * -1, 0.11, 0.45, y, origin);
    final ltTip = center + fwd * 0.3 - right * 1.15;
    final ltA = center + fwd * 0.62 - right * 0.72;
    final ltB = center - fwd * 0.02 - right * 0.72;
    m.triangle(loc(ltA), loc(ltTip), loc(ltB));
  }
}

void _buildTramOverlay(
  Blocks rails,
  Blocks wires,
  StreetSegment seg,
  StreetElevations elev,
  V3 origin,
  Clearance clearance,
  List<Post> solidPosts,
) {
  const gaugeHalf = 0.7175;
  const wireH = 5.45;
  final steps = math.max(1, (seg.length / 5.0).ceil());
  final r = seg.right;

  // 1. Extruded grooved steel tram rails across Highway 1 (and through
  //    intersections where junction asphalt has no shader rails).
  for (var k = 0; k < steps; k++) {
    final s0 = seg.length * (k / steps);
    final s1 = seg.length * ((k + 1) / steps);
    final mid = seg.pointAt((s0 + s1) * 0.5);
    final need3DRails =
        elev.onHighwayPavement(mid.x, mid.z, margin: 2.5) ||
        s0 < seg.startSetback + 1.5 ||
        s1 > seg.length - seg.endSetback - 1.5;

    if (need3DRails) {
      for (final side in const [-1.0, 1.0]) {
        final a = seg.pointAt(s0, side * gaugeHalf);
        final b = seg.pointAt(s1, side * gaugeHalf);
        final ya = elev.markingY(a.x, a.z) + 0.005;
        final yb = elev.markingY(b.x, b.z) + 0.005;
        rails.color = linearColor(0x9aa2ab);
        final halfW = r * 0.042;
        V3 loc(V3 p, double y) =>
            V3(p.x - origin.x, y - origin.y, p.z - origin.z);
        rails.quad(
          loc(a - halfW, ya),
          loc(b - halfW, yb),
          loc(b + halfW, yb),
          loc(a + halfW, ya),
          lowerNormal: _up,
          upperNormal: _up,
        );
      }
    }

    // 2. Overhead catenary contact wire (dark steel cable at 5.45 m height).
    wires.color = linearColor(0x282828);
    final wa = seg.pointAt(s0);
    final wb = seg.pointAt(s1);
    final ya = elev.asphaltY(wa.x, wa.z) + wireH;
    final yb = elev.asphaltY(wb.x, wb.z) + wireH;
    final pA = V3(wa.x - origin.x, ya - origin.y, wa.z - origin.z);
    final pB = V3(wb.x - origin.x, yb - origin.y, wb.z - origin.z);
    wires.quad(pA, pB, pB + _up * 0.032, pA + _up * 0.032);
    wires.quad(pA, pB, pB + r * 0.032, pA + r * 0.032);
  }

  // Cross-street span wires every 26 m anchored cleanly to sidewalk trolley
  // poles (never floating in mid-air!).
  for (final (left, right) in tramSupports(seg, elev, clearance)) {
    solidPosts
      ..add(left)
      ..add(right);
    final y = left.high - .35;
    final pL = V3(left.x, y, left.z) - origin;
    final pR = V3(right.x, y, right.z) - origin;
    wires.quad(pL, pR, pR + _up * 0.025, pL + _up * 0.025);
    // Slender dark steel trolley poles anchoring both ends of the span wire.
    for (final end in [pL, pR]) {
      final baseY =
          elev.ground(end.x + origin.x, end.z + origin.z) - origin.y - 0.1;
      wires.post(
        V3(end.x, baseY, end.z),
        r,
        seg.forward,
        0.13,
        (y - origin.y) - baseY + 0.35,
        0.13,
        flare: 1.35,
      );
    }
  }
}

void _buildBusStopMarkings(
  Blocks markings,
  BusStop stop,
  StreetElevations elev,
  V3 origin,
) {
  final fwd = V3(math.sin(stop.heading), 0, -math.cos(stop.heading));
  // Red painted curb zone (12 m long) beside the bus stop.
  final curbPos = stop.position - stop.right * (stop.side * 1.65);
  final y = elev.markingY(curbPos.x, curbPos.z);
  markings.color = linearColor(0xb82722);
  _flatQuad(markings, curbPos, stop.right, fwd, 0.22, 6.0, y + 0.02, origin);
}

void _buildFence(
  Blocks fences,
  StreetFence fence,
  double Function(double, double) ground,
  V3 origin,
  Clearance clearance,
  List<Block> solidBlocks,
) {
  final pts = fence.points;
  // Growth follows the mapped hedge polyline with instanced shrubs.
  if (pts.length < 2 || fence.kind == 'hedge') return;
  final h = fence.height.clamp(0.7, 2.4);
  final col = switch (fence.kind) {
    'wall' => linearColor(0xb8b0a0),
    'wire' => linearColor(0x5a5750),
    _ => linearColor(0x7c5c40), // weathered California redwood wood fence
  };
  fences.color = col;
  final thick = fence.kind == 'wall' ? 0.22 : 0.08;

  for (final (a, b, block) in fenceSpans(fence, ground, clearance)) {
    solidBlocks.add(block);
    final d = V3(b.x - a.x, 0, b.z - a.z);
    final r = xzRight(d.unit);
    final pa = a - origin, pb = b - origin;
    if (fence.kind == 'wire') {
      // Split-rail / wire fence: top & mid rail + posts.
      fences.beam(pa, pb, r, r, 0.03, h - 0.1, h);
      fences.beam(pa, pb, r, r, 0.025, h * 0.5, h * 0.5 + 0.07);
      fences.post(pa, r, d.unit, 0.1, h + 0.05, 0.1);
    } else {
      fences.beam(pa, pb, r, r, thick * 0.5, -0.15, h);
    }
  }
}

void _flatQuad(
  Blocks m,
  V3 center,
  V3 right,
  V3 fwd,
  double halfW,
  double halfL,
  double y,
  V3 origin,
) {
  final rx = right * halfW, fz = fwd * halfL;
  V3 loc(V3 p) => V3(p.x - origin.x, y - origin.y, p.z - origin.z);
  final a = loc(center - rx - fz);
  final b = loc(center + rx - fz);
  final c = loc(center + rx + fz);
  final d = loc(center - rx + fz);
  // Upward-facing winding (+y).
  final crossY = (b.z - a.z) * (c.x - a.x) - (b.x - a.x) * (c.z - a.z);
  if (crossY >= 0) {
    m.quad(a, b, c, d, lowerNormal: _up, upperNormal: _up);
  } else {
    m.quad(a, d, c, b, lowerNormal: _up, upperNormal: _up);
  }
}
