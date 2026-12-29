import 'dart:math' as math;
import 'dart:typed_data';

import 'contracts.dart';
import 'drive_surface.dart';
import 'road_line.dart';
import 'paved_surface.dart';

/// Highway triangles in section-local coordinates, before GPU upload.
class RibbonData {
  const RibbonData({
    required this.positions,
    required this.normals,
    required this.texCoords,
    required this.indices,
    this.texCoords1,
    this.tangents,
    this.colors,
  });
  final Float32List positions, normals, texCoords;
  final Float32List? texCoords1, tangents, colors;
  final List<int> indices;

  PavedSurface<SurfaceKind> surface(V3 origin, SurfaceKind kind) {
    final mesh = PavedSurface<SurfaceKind>(origin);
    V3 point(int i) =>
        V3(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]);
    for (var i = 0; i < indices.length; i += 3) {
      mesh.add(
        point(indices[i]),
        point(indices[i + 1]),
        point(indices[i + 2]),
        // The pavement shader receives the same deck flag in tangent W.
        (tangents?[indices[i] * 4 + 3] ?? 0) < 0 ? SurfaceKind.concrete : kind,
      );
    }
    return mesh;
  }
}

/// Pavement for one stretch. Texture x is metres right of the line, y metres
/// along it. UV1 gives the lane edges. Colour stores south and north lane
/// counts, lane width and shoulder, divided by 8. The pavement shader uses
/// the transverse tangent for paint relief and its spare W for edge finish.
RibbonData roadVertices(RoadLine road, double s0, double s1, V3 origin) {
  const across = 9, step = 2.0;
  // Keep sub-centimetre precision down the whole coast. Patterns in the
  // pavement shader tile over 4096 m, not at each streamed section.
  final offset = s0 % 4096;
  final rings = ((s1 - s0) / step).round() + 1, n = rings * across;
  final pos = Float32List(n * 3), nor = Float32List(n * 3);
  final uv = Float32List(n * 2),
      uv1 = Float32List(n * 2),
      tangent = Float32List(n * 4),
      col = Float32List(n * 4),
      idx = <int>[];
  for (var r = 0; r < rings; r++) {
    final s = math.min(s0 + r * step, road.length), p = road.at(s);
    final pave = Pavement.of(p), right = p.right;
    final deck = p.kind == RoadKind.bridge || p.kind == RoadKind.tunnel;
    final kerb = DriveSurface.hasWalk(p, -p.medianSide);
    final treatment = deck ? -1.0 : (kerb ? 1.0 : 0.0);
    final forward = p.forward;
    final spill = deck ? 0.0 : DriveSurface.spill;
    final l = pave.left - spill, w = pave.right + spill - l;
    for (var k = 0; k < across; k++) {
      // One column stays on the crown so it is a clean ridge.
      var off = l + w * k / (across - 1);
      if (!p.divided && k == (across - 1) ~/ 2) off = off.abs() < 3 ? 0 : off;
      final o = r * across + k;
      final y = DriveSurface.heightAcross(p, off);
      final slope = math.tan(p.bank) + p.crownSlope * off.sign;
      pos.setAll(o * 3, [
        p.position.x + right.x * off - origin.x,
        y - origin.y,
        p.position.z + right.z * off - origin.z,
      ]);
      // The receiver normal must include grade as well as bank and crown.
      final up = V3(
        right.x * slope - forward.x * p.grade,
        1,
        right.z * slope - forward.z * p.grade,
      ).unit;
      nor.setAll(o * 3, [up.x, up.y, up.z]);
      tangent.setAll(o * 4, [right.x, -slope, right.z, treatment]);
      uv.setAll(o * 2, [off, offset + s - s0]);
      uv1.setAll(o * 2, [p.leftLanes, p.rightLanes]);
      col.setAll(o * 4, [
        // A northbound carriageway has only northbound lanes.
        // The part after the point is the pavement added on the median side.
        ((p.northbound ? 0 : p.lanesSouth) + math.min(p.infill, 2) * .2) / 8,
        (p.northbound
                ? p.lanesSouth
                : p.divided
                ? 0
                : p.lanesNorth) /
            8,
        p.laneWidth / 8, p.shoulder / 8,
      ]);
      if (r < rings - 1 && k < across - 1) {
        idx.addAll([o, o + 1, o + across, o + 1, o + across + 1, o + across]);
      }
    }
  }
  return RibbonData(
    positions: pos,
    normals: nor,
    texCoords: uv,
    texCoords1: uv1,
    tangents: tangent,
    colors: col,
    indices: idx,
  );
}

/// Kerb and sidewalk along town streets, or null out of town.
/// [walkGap] suppresses kerb runs across cross-street mouths so Highway 1
/// opens cleanly into side streets.
RibbonData? walkVertices(
  RoadLine road,
  double s0,
  double s1,
  V3 origin, {
  bool Function(double s, int side)? walkGap,
}) {
  const step = 4.0, wide = DriveSurface.walkWide, high = DriveSurface.kerb;
  final pos = <double>[], nor = <double>[], uv = <double>[], idx = <int>[];
  for (final side in const [1.0, -1.0]) {
    var run = 0;
    for (var s = s0; s <= s1 + .01; s += step) {
      final p = road.at(math.min(s, road.length));
      // A divided road has its median, not a sidewalk, on one side. Also leave
      // open mouths where cross streets join Highway 1.
      if (!DriveSurface.hasWalk(p, side.toInt()) ||
          (walkGap?.call(p.s, side.toInt()) ?? false)) {
        run = 0;
        continue;
      }
      final pave = Pavement.of(p);
      final edge = side > 0 ? pave.right : pave.left;
      final base = DriveSurface.heightAcross(p, edge);
      final k = pos.length ~/ 3;
      void put(double off, double y, V3 n) {
        final at = p.position + p.right * off - origin;
        pos.addAll([at.x, y - origin.y, at.z]);
        nor.addAll([n.x, n.y, n.z]);
        // Measured from the kerb, shared by its vertical face and the slabs.
        uv.addAll([(off - edge) * side, s0 % 3072 + s - s0]);
      }

      final face = p.right * -side, up = const V3(0, 1, 0);
      put(edge, base - .1, face);
      put(edge, base + high, face);
      put(edge, base + high, up);
      put(edge + side * wide, base + high + DriveSurface.walkRise, up);
      put(edge + side * wide, base + high + DriveSurface.walkRise, face * -1);
      put(edge + side * wide, base - .9, face * -1);
      if (run++ > 0) {
        for (final a in const [0, 2, 4]) {
          final q = [k - 6 + a, k - 5 + a, k + a, k + 1 + a];
          idx.addAll(
            side > 0
                ? [q[0], q[1], q[2], q[1], q[3], q[2]]
                : [q[0], q[2], q[1], q[1], q[2], q[3]],
          );
        }
      }
    }
  }
  if (idx.isEmpty) return null;
  return RibbonData(
    positions: Float32List.fromList(pos),
    normals: Float32List.fromList(nor),
    texCoords: Float32List.fromList(uv),
    indices: idx,
  );
}
