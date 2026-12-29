/// Pure-Dart street topology: intersection clustering, rounded corner joins,
/// setbacks, driveway cuts, Highway 1 sidewalk gaps, parked-car slots, natural
/// road-end closures, and fast spatial surface queries.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/contracts.dart';
import '../../core/drive_surface.dart';
import '../../core/road_bed.dart';
import '../../core/road_line.dart';
import '../../core/solids.dart';
import '../../core/paved_surface.dart';
import 'town_data.dart';

part 'street_paving.dart';

/// Right-hand unit vector in XZ for a unit forward vector (+x east, +z south).
V3 xzRight(V3 fwd) => V3(-fwd.z, 0, fwd.x);

/// Heading in radians matching `RoadPoint.heading` (0 = north -z, pi/2 = east +x).
double xzHeading(V3 fwd) => math.atan2(fwd.x, -fwd.z);

/// Horizontal (XZ) distance in metres, ignoring elevation [V3.y].
double xzDist(V3 a, V3 b) {
  final dx = a.x - b.x, dz = a.z - b.z;
  return math.sqrt(dx * dx + dz * dz);
}

/// A driveway curb cut along one side of a street segment.
class DrivewayCut {
  const DrivewayCut({
    required this.along,
    required this.side,
    this.halfWidth = 1.75,
  });

  /// Distance in metres from segment start along the centreline.
  final double along;

  /// -1 left of segment direction, +1 right of segment direction.
  final int side;
  final double halfWidth;
}

/// One drivable or pedestrian straight/polyline street segment clipped at
/// intersection setbacks so adjacent ribbons never overlap.
class StreetSegment {
  StreetSegment({
    required this.id,
    required this.street,
    required this.start,
    required this.end,
    required this.startNodeId,
    required this.endNodeId,
    this.featured = false,
    required this.startSetback,
    required this.endSetback,
  }) : length = (end - start).length,
       forward = (end - start).unit,
       right = xzRight((end - start).unit);

  final int id;
  final TownStreet street;
  final V3 start, end;
  final int startNodeId, endNodeId;
  final bool featured;

  bool get diagonalParking =>
      featured && street.isMainStreet && street.width >= 9;
  bool get townCurb =>
      featured &&
      !street.oneWay &&
      street.width >= 5.5 &&
      (street.walkLeft > 0 || street.walkRight > 0);
  bool get parksLeft => street.parkLeft || diagonalParking || townCurb;
  bool get parksRight => street.parkRight || diagonalParking || townCurb;

  /// Signed offsets of the through lanes. Traffic and scenery must agree on
  /// how much of a wide street is usable for curb parking.
  late final (double, double) laneEdges = _laneEdges();
  (double, double) _laneEdges() {
    final sides = (parksLeft ? 1 : 0) + (parksRight ? 1 : 0);
    final half = street.halfWidth;
    if (sides == 0) return (-half, half);
    final lanes = math.max(
      street.oneWay ? 1 : 2,
      street.lanesBack + street.lanesFwd,
    );
    final spare = math.max(0.0, street.width - lanes * 2.8);
    final bay = math.min(diagonalParking ? 4.5 : 2.18, spare / sides);
    return (-half + (parksLeft ? bay : 0), half - (parksRight ? bay : 0));
  }

  final double length;
  final V3 forward, right;

  /// Trim distance from [start] and [end] where junction polygons take over.
  double startSetback;
  double endSetback;

  /// Graph distance in metres from Highway 1 (infinity if unreachable).
  double distanceFromHighway = double.infinity;

  /// Driveway cuts projected from nearby `garage` buildings.
  final driveways = <DrivewayCut>[];

  double get usableLength => math.max(0.0, length - startSetback - endSetback);
  double get heading => xzHeading(forward);

  /// Point along the segment at [along] metres from [start] and [offset] right.
  V3 pointAt(double along, [double offset = 0]) =>
      start + forward * along + right * offset;

  /// Closest station along [0, length] and signed lateral offset (+ right).
  ({double along, double offset, double distSq}) project(double x, double z) {
    final dx = x - start.x, dz = z - start.z;
    final along = (dx * forward.x + dz * forward.z).clamp(0.0, length);
    final px = start.x + forward.x * along, pz = start.z + forward.z * along;
    final rx = x - px, rz = z - pz;
    final offset = rx * right.x + rz * right.z;
    return (along: along, offset: offset, distSq: rx * rx + rz * rz);
  }
}

/// One arm meeting at a junction node, directed OUTWARD from the node.
class JunctionArm {
  const JunctionArm({
    required this.segment,
    required this.atStart,
    required this.outDir,
    required this.outRight,
    required this.angle,
    required this.halfWidth,
    required this.walkLeft,
    required this.walkRight,
    required this.setback,
    required this.hasZebra,
    required this.hasStop,
  });

  final StreetSegment segment;

  /// True if the junction is at [segment.start]; false if at [segment.end].
  final bool atStart;

  /// Unit vector pointing AWAY from the junction centre along the arm.
  final V3 outDir;

  /// Right-hand vector looking AWAY from the junction centre.
  final V3 outRight;

  /// `atan2(outDir.z, outDir.x)` in [-pi, pi].
  final double angle;
  final double halfWidth;
  final double walkLeft, walkRight;
  final double setback;
  final bool hasZebra;
  final bool hasStop;

  V3 get leftCurbAtSetback =>
      (atStart ? segment.start : segment.end) +
      outDir * setback -
      outRight * halfWidth;

  V3 get rightCurbAtSetback =>
      (atStart ? segment.start : segment.end) +
      outDir * setback +
      outRight * halfWidth;
}

/// A rounded curb fillet connecting the right edge of [armA] to the left edge
/// of the next clockwise arm [armB] around a junction.
class CornerFillet {
  const CornerFillet({
    required this.curbArc,
    required this.outerArc,
    required this.hasRamp,
    required this.rampDir,
    required this.radius,
  });

  /// Points along the curb face from [armA] to [armB].
  final List<V3> curbArc;

  /// Points along the back of the sidewalk around the corner.
  final List<V3> outerArc;

  /// True when at least one adjacent arm has a crosswalk/sidewalk.
  final bool hasRamp;

  /// Outward direction into the street at the corner apex.
  final V3 rampDir;
  final double radius;
}

/// A single node where 2 or more drivable streets meet, with its rounded
/// corners and non-overlapping junction polygon.
class StreetJunction {
  const StreetJunction({
    required this.id,
    required this.center,
    required this.arms,
    required this.fillets,
    required this.polygon,
    required this.hasSignal,
    required this.hasStop,
    required this.isHighway,
    required this.clusterId,
    required this.streetNames,
  });

  final int id;
  final V3 center;
  final List<JunctionArm> arms;
  final List<CornerFillet> fillets;

  /// Closed perimeter in XZ (without repeating first vertex) filling the
  /// intersection interior cleanly between all arm setbacks and fillet arcs.
  final List<V3> polygon;
  final bool hasSignal;
  final bool hasStop;
  final bool isHighway;
  final int clusterId;
  final List<String> streetNames;

  double get radius {
    var r = 4.0;
    for (final v in polygon) {
      r = math.max(r, (v - center).length);
    }
    return r;
  }
}

/// A logical signalized or named intersection (clustering dual-carriageway
/// sub-nodes within ~24 m so signals coordinate and never double up).
class SignalIntersection {
  const SignalIntersection({
    required this.id,
    required this.center,
    required this.mainHeading,
    required this.crossHeading,
    required this.mainName,
    required this.crossName,
    required this.isHighway,
    required this.hasTram,
    required this.mainHalfWidth,
    required this.crossHalfWidth,
    required this.stopLines,
  });

  final int id;
  final V3 center;

  /// Axis 0 (Highway 1 / primary arterial) heading in radians.
  final double mainHeading;

  /// Axis 1 (cross street) heading in radians.
  final double crossHeading;
  final String mainName, crossName;
  final bool isHighway;
  final bool hasTram;
  final double mainHalfWidth, crossHalfWidth;

  /// Stop line positions & approach directions for every controlled approach.
  final List<StopApproach> stopLines;
}

/// One controlled approach into a signalized intersection.
class StopApproach {
  const StopApproach({
    required this.stopPos,
    required this.approachDir,
    required this.heading,
    required this.axis,
    required this.isHighway,
    required this.halfWidth,
  });

  /// Centre of the white stop bar in world XZ.
  final V3 stopPos;

  /// Unit vector pointing INTO the intersection (direction of travel).
  final V3 approachDir;
  final double heading;

  /// 0 = main/highway phase, 1 = cross-street phase.
  final int axis;
  final bool isHighway;
  final double halfWidth;
}

/// An opening cut into Highway 1's sidewalk where a cross street meets it.
class HighwayWalkGap {
  const HighwayWalkGap({
    required this.road,
    required this.s0,
    required this.s1,
    required this.side,
    required this.streetName,
    required this.hasSignal,
    required this.hasZebra,
    required this.center,
  });

  final RoadLine road;
  final double s0, s1;

  /// -1 left of Highway 1 southbound, +1 right.
  final int side;
  final String streetName;
  final bool hasSignal;
  final bool hasZebra;
  final V3 center;
}

/// One parked car placed along a curb (parallel or diagonal) or in a driveway.
class ParkedSlot {
  const ParkedSlot({
    required this.position,
    required this.heading,
    required this.model,
    required this.color,
    required this.length,
    required this.halfWidth,
    this.isDiagonal = false,
    this.inDriveway = false,
  });

  final V3 position;
  final double heading;
  final int model;
  final int color;
  final double length;
  final double halfWidth;
  final bool isDiagonal;
  final bool inDriveway;
}

/// Natural end of a drivable side street (~280-340 m from Highway 1),
/// never an invisible wall.
enum EndCapKind { parkedVan, barricadeFence, turnaround }

class StreetEndCap {
  const StreetEndCap({
    required this.position,
    required this.heading,
    required this.width,
    required this.kind,
  });

  final V3 position;
  final double heading;
  final double width;
  final EndCapKind kind;
}

/// One street-side bus stop on Highway 1 or a major town arterial.
class BusStop {
  const BusStop({
    required this.position,
    required this.heading,
    required this.right,
    required this.side,
  });

  final V3 position;
  final double heading;
  final V3 right;
  final int side;
}

/// Result of querying a side street's drivable surface at (x, z).
class StreetSurfaceHit extends SurfaceHit {
  StreetSurfaceHit(PavedHit<StreetPart> hit, this.lift)
    : part = hit.material,
      super(hit.height, hit.normal, hit.material.kind);

  final StreetPart part;

  /// Offset relative to the tile, used to join shop forecourts.
  final double lift;
  bool get isSidewalk => kind == SurfaceKind.concrete;
  bool get inDriveway => part == StreetPart.apron;
}

/// Complete built topology for one [StreetTile].
class StreetGraph {
  StreetGraph._({
    required this.tile,
    required this.segments,
    required this.junctions,
    required this.signals,
    required this.highwayGaps,
    required this.parkedCars,
    required this.endCaps,
    required this.busStops,
    required this.highwayMedian,
    required this.tramRoutes,
    required this.highwayHint,
    required this._segGrid,
  });

  final StreetTile tile;
  final List<StreetSegment> segments;
  final List<StreetJunction> junctions;
  final List<SignalIntersection> signals;
  final List<HighwayWalkGap> highwayGaps;
  final List<ParkedSlot> parkedCars;
  final List<StreetEndCap> endCaps;
  final List<BusStop> busStops;

  /// Dominant Highway 1 median kind in this tile from `.st` `med`.
  final MedianKind highwayMedian;

  /// Ordered polylines of `tram == 1` non-highway tracks for Muni tram animation.
  final List<List<V3>> tramRoutes;

  /// Cached station hint along `highways.first` inside this tile (avoids full
  /// 84,441-sample scans in mesh/prop/sign builders).
  final double? highwayHint;

  static const _cell = 32.0;
  final Map<(int, int), List<StreetSegment>> _segGrid;

  PavedSurface<StreetPart>? _paving;

  /// How high the ground may stand under this paving.
  StreetBed? bed;
  late double Function(double, double) _ground;

  StreetSurfaceHit? surfaceAt(double x, double z) {
    // Standalone topology tests have no terrain or scene. Build the very
    // same triangles on a level tile on the first query.
    if (_paving == null) {
      final origin = V3(tile.x0, 0, tile.z0);
      final elev = StreetElevations((_, _) => 0, const [], origin.x, origin.z);
      for (final _ in buildStreetPaving(this, elev, origin, StreetPaving())) {}
    }
    final hit = _paving!.at(x, z);
    return hit == null
        ? null
        : StreetSurfaceHit(hit, hit.height - _ground(x, z));
  }

  /// A tile owns its meshes, including any part extending over a seam.
  static StreetSurfaceHit? surfaceOn(
    Map<(int, int), StreetGraph> graphs,
    double x,
    double z,
  ) {
    final ix = (x / 1024).floor(), iz = (z / 1024).floor();
    var best = graphs[(ix, iz)]?.surfaceAt(x, z);
    // Tile polylines are clipped to the square. Also allow for the road
    // search margin (48 m) and the width of a median outside the square.
    final dx = x - ix * 1024, dz = z - iz * 1024;
    if (dx >= 64 && dx < 960 && dz >= 64 && dz < 960) return best;
    for (var i = dx < 64 ? -1 : 0; i <= (dx >= 960 ? 1 : 0); i++) {
      for (var j = dz < 64 ? -1 : 0; j <= (dz >= 960 ? 1 : 0); j++) {
        if (i == 0 && j == 0) continue;
        final h = graphs[(ix + i, iz + j)]?.surfaceAt(x, z);
        if (h != null && (best == null || h.height > best.height)) best = h;
      }
    }
    return best;
  }

  /// True if (x, z) lies on a paved street, sidewalk, or between parallel
  /// tram corridors (used by Growth to keep grass/scrub off urban pavement).
  bool clearsPlantsAt(double x, double z) {
    if (surfaceAt(x, z) != null) return true;
    final key = ((x / _cell).floor(), (z / _cell).floor());
    final segs = _segGrid[key];
    if (segs == null) return false;
    for (final seg in segs) {
      if (!seg.street.tram || seg.street.isHighway) continue;
      final proj = seg.project(x, z);
      if (proj.along >= -2 &&
          proj.along <= seg.length + 2 &&
          proj.offset.abs() <= seg.street.halfWidth + 7.0) {
        return true;
      }
    }
    return false;
  }

  /// True if (x, z) falls inside a side-street mouth crossing Highway 1.
  bool inHighwayGap(double s, int side, [RoadLine? road]) {
    for (final g in highwayGaps) {
      if ((road == null ? !g.road.northbound : g.road == road) &&
          g.side == side &&
          s >= g.s0 &&
          s <= g.s1) {
        return true;
      }
    }
    return false;
  }

  /// Split before creating nodes. Pavement, trams, through traffic and parking
  /// then all see the same disconnected ends, including on adjacent tiles.
  static Iterable<List<V3>> _openRuns(
    TownStreet street,
    BlockMap? landmarks,
  ) sync* {
    final points = street.points;
    if (street.isHighway || landmarks == null) {
      yield points;
      return;
    }
    // Allow for node snapping (0.6 m) and a vehicle overhanging the last node.
    final half = street.halfWidth + .7;
    const bumper = 3.6;
    List<V3>? previous;
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i], mid = (a + b) * .5;
      final length = (b - a).length;
      final nearby = landmarks.near(mid.x, mid.z, length * .5 + half + bumper);
      if (nearby.isEmpty || length < .8) {
        previous?.add(b);
        continue;
      }
      final forward = (b - a).unit, right = xzRight(forward);
      final cuts = <(double, double)>[];
      for (final block in nearby) {
        // Clip the outline to the road's width before projecting onto its
        // centreline, so an oblique pier only removes the part it crosses.
        var lo = double.infinity, hi = double.negativeInfinity;
        void include(double d) {
          lo = math.min(lo, d);
          hi = math.max(hi, d);
        }

        var prev = block.ring.last - a;
        var x = prev.dot(right);
        for (final p in block.ring) {
          final next = p - a;
          final y = next.dot(right);
          if (y.abs() <= half) include(next.dot(forward));
          for (final edge in [-half, half]) {
            if ((x < edge) == (y < edge)) continue;
            include(
              (prev + (next - prev) * ((edge - x) / (y - x))).dot(forward),
            );
          }
          x = y;
          prev = next;
        }
        if (lo - bumper < length && hi + bumper > 0) {
          cuts.add((lo - bumper, hi + bumper));
        }
      }
      if (cuts.isEmpty) {
        previous?.add(b);
        continue;
      }
      var run = previous ?? points.take(i).toList();
      cuts.sort((u, v) => u.$1.compareTo(v.$1));
      var end = 0.0;
      for (final (from, to) in cuts) {
        if (to <= end) continue;
        if (from > end) run.add(a + forward * from);
        if (run.length >= 2) yield run;
        end = to;
        run = [if (end < length) a + forward * end];
      }
      run.add(b);
      previous = run;
    }
    final tail = previous ?? points;
    if (tail.length >= 2) yield tail;
  }

  /// Builds the full [StreetGraph] synchronously (used by headless unit tests).
  static StreetGraph build(
    StreetTile tile, {
    List<RoadLine> highways = const [],
    BlockMap? landmarks,
  }) {
    StreetGraph? out;
    for (final step in buildAsync(
      tile,
      highways: highways,
      landmarks: landmarks,
    )) {
      if (step != null) out = step;
    }
    return out!;
  }

  /// Incrementally builds the full [StreetGraph] for a [StreetTile], yielding
  /// `null` between stages so WorkQueue keeps every frame under 4 ms.
  static Iterable<StreetGraph?> buildAsync(
    StreetTile tile, {
    List<RoadLine> highways = const [],
    BlockMap? landmarks,
  }) sync* {
    // 1. Determine dominant highway median kind from `.st` `hw == 1` streets.
    var median = MedianKind.painted;
    for (final s in tile.streets) {
      if (s.isHighway && s.median.code > median.code) {
        median = s.median;
      }
    }

    // 2. Snap & deduplicate vertices into graph nodes (0.5 m tolerance).
    final nodePositions = <V3>[];
    final nodeMeta = <int, StreetNode>{};
    final nodeCell = <(int, int), List<int>>{};

    int internNode(V3 p) {
      final cx = (p.x / 2.0).floor(), cz = (p.z / 2.0).floor();
      for (var dz = -1; dz <= 1; dz++) {
        for (var dx = -1; dx <= 1; dx++) {
          final bucket = nodeCell[(cx + dx, cz + dz)];
          if (bucket == null) continue;
          for (final id in bucket) {
            final q = nodePositions[id];
            final ex = q.x - p.x, ez = q.z - p.z;
            if (ex * ex + ez * ez <= 0.36) return id; // 0.6 m snap
          }
        }
      }
      final id = nodePositions.length;
      nodePositions.add(V3(p.x, 0, p.z));
      (nodeCell[(cx, cz)] ??= []).add(id);
      return id;
    }

    for (final n in tile.nodes) {
      final id = internNode(n.position);
      final prev = nodeMeta[id];
      if (prev == null) {
        nodeMeta[id] = n;
      } else {
        nodeMeta[id] = StreetNode(
          kind: prev.kind,
          x: prev.x,
          z: prev.z,
          streetIndices: {...prev.streetIndices, ...n.streetIndices}.toList(),
          hasSignal: prev.hasSignal || n.hasSignal,
          zebraMask: prev.zebraMask | n.zebraMask,
          hasStop: prev.hasStop || n.hasStop,
        );
      }
    }

    // 3. Convert every drivable street polyline into straight segments.
    //    Also collect tram polylines for animated Muni trams.
    final segments = <StreetSegment>[];
    final nodeSegments = <int, List<(StreetSegment, bool)>>{};
    final tramRoutes = <List<V3>>[];

    for (var sti = 0; sti < tile.streets.length; sti++) {
      final street = tile.streets[sti];
      if (!street.drivable) continue;
      for (final pts in _openRuns(street, landmarks)) {
        if (street.tram && !street.isHighway && street.roadClass >= 2) {
          tramRoutes.add(pts);
        }
        for (var i = 0; i < pts.length - 1; i++) {
          final a = pts[i], b = pts[i + 1];
          if ((b - a).length < 0.8) continue;
          final nA = internNode(a), nB = internNode(b);
          if (nA == nB) continue;
          final seg = StreetSegment(
            id: segments.length,
            street: street,
            start: nodePositions[nA],
            end: nodePositions[nB],
            startNodeId: nA,
            featured: tile.isFeatured,
            endNodeId: nB,
            startSetback: 0,
            endSetback: 0,
          );
          segments.add(seg);
          (nodeSegments[nA] ??= []).add((seg, true));
          (nodeSegments[nB] ??= []).add((seg, false));
        }
      }
      if (sti % 32 == 31) yield null;
    }

    // 4. Compute intersection setbacks, rounded corner fillets, and polygons.
    final junctions = <StreetJunction>[];
    final highwayNodeIds = <int>{};
    var nodeIdx = 0;

    for (final entry in nodeSegments.entries) {
      if (++nodeIdx % 20 == 0) yield null;
      final nid = entry.key;
      final attached = entry.value;
      final center = nodePositions[nid];
      final meta = nodeMeta[nid];
      final anyHighway = attached.any((e) => e.$1.street.isHighway);
      if (anyHighway) highwayNodeIds.add(nid);

      if (attached.length < 2) continue;

      // Skip plain bend vertices where exactly 2 segments of the SAME street
      // continue nearly straight (collinear within 14 degrees) without a signal.
      if (attached.length == 2 &&
          attached[0].$1.street.index == attached[1].$1.street.index &&
          meta?.hasSignal != true &&
          meta?.hasStop != true &&
          (meta?.zebraMask ?? 0) == 0) {
        final d0 = attached[0].$2
            ? attached[0].$1.forward
            : attached[0].$1.forward * -1;
        final d1 = attached[1].$2
            ? attached[1].$1.forward
            : attached[1].$1.forward * -1;
        if (d0.dot(d1) < -0.97) continue;
      }

      // Build outgoing arms sorted by angle around the node.
      final rawArms =
          <
            ({
              StreetSegment seg,
              bool atStart,
              V3 dir,
              V3 right,
              double angle,
              double hw,
              double wl,
              double wr,
            })
          >[];
      for (final (seg, atStart) in attached) {
        final dir = atStart ? seg.forward : seg.forward * -1;
        final r = xzRight(dir);
        rawArms.add((
          seg: seg,
          atStart: atStart,
          dir: dir,
          right: r,
          angle: math.atan2(dir.z, dir.x),
          hw: seg.street.halfWidth,
          wl: atStart ? seg.street.walkLeft : seg.street.walkRight,
          wr: atStart ? seg.street.walkRight : seg.street.walkLeft,
        ));
      }
      rawArms.sort((a, b) => a.angle.compareTo(b.angle));

      final n = rawArms.length;
      final setbacks = List<double>.filled(n, 0.0);

      // For each adjacent corner pair (i -> next), find exact setback so curbs
      // meet with a rounded fillet and zero ribbon overlap.
      for (var i = 0; i < n; i++) {
        final a = rawArms[i], b = rawArms[(i + 1) % n];
        var dAngle = b.angle - a.angle;
        if (dAngle <= 0) dAngle += 2 * math.pi;
        if (dAngle >= math.pi - 0.18 || dAngle <= 0.18) {
          // Nearly straight or acute hairpin: minimal clearance.
          setbacks[i] = math.max(
            setbacks[i],
            math.min(a.hw * 0.35, a.seg.length * 0.25),
          );
          setbacks[(i + 1) % n] = math.max(
            setbacks[(i + 1) % n],
            math.min(b.hw * 0.35, b.seg.length * 0.25),
          );
          continue;
        }
        final sinA = math.sin(dAngle);
        final cosA = math.cos(dAngle);
        // Fillet radius: larger on arterials/highway, tighter on residential.
        final baseFillet =
            (a.seg.street.roadClass >= 3 || b.seg.street.roadClass >= 3)
            ? 4.2
            : 2.8;
        final fillet = math.min(
          baseFillet,
          math.min(a.seg.length, b.seg.length) * 0.22,
        );
        // Exact intersection distance of a's right edge (offset +a.hw) with
        // b's left edge (offset -b.hw) in the (a, b) angle plane.
        final tanHalf = math.tan(dAngle * 0.5);
        final extraFillet = tanHalf > 0.15 ? fillet / tanHalf : 0.0;
        final sA = math.max(0.5, (b.hw + a.hw * cosA) / sinA) + extraFillet;
        final sB = math.max(0.5, (a.hw + b.hw * cosA) / sinA) + extraFillet;
        setbacks[i] = math.max(setbacks[i], sA);
        setbacks[(i + 1) % n] = math.max(setbacks[(i + 1) % n], sB);
      }

      // Clamp setbacks so no segment ever turns inside out.
      for (var i = 0; i < n; i++) {
        final maxS = rawArms[i].seg.length * 0.44;
        setbacks[i] = setbacks[i].clamp(0.0, maxS);
        if (rawArms[i].atStart) {
          rawArms[i].seg.startSetback = math.max(
            rawArms[i].seg.startSetback,
            setbacks[i],
          );
        } else {
          rawArms[i].seg.endSetback = math.max(
            rawArms[i].seg.endSetback,
            setbacks[i],
          );
        }
      }

      final zebraMask = meta?.zebraMask ?? 0;
      final hasSig = meta?.hasSignal ?? false;
      final hasStop = meta?.hasStop ?? false;
      final arms = <JunctionArm>[];
      for (var i = 0; i < n; i++) {
        final a = rawArms[i];
        final armZebra =
            ((zebraMask & (1 << (i % 4))) != 0) ||
            (hasSig && a.seg.street.roadClass >= 2);
        arms.add(
          JunctionArm(
            segment: a.seg,
            atStart: a.atStart,
            outDir: a.dir,
            outRight: a.right,
            angle: a.angle,
            halfWidth: a.hw,
            walkLeft: a.wl,
            walkRight: a.wr,
            setback: setbacks[i],
            hasZebra: armZebra,
            hasStop: hasStop && !hasSig && a.seg.street.roadClass <= 2,
          ),
        );
      }

      // Build rounded corner fillets & perimeter polygon.
      final fillets = <CornerFillet>[];
      final polygon = <V3>[];
      for (var i = 0; i < n; i++) {
        final a = arms[i], b = arms[(i + 1) % n];
        final pA = center + a.outDir * a.setback + a.outRight * a.halfWidth;
        final pB = center + b.outDir * b.setback - b.outRight * b.halfWidth;
        polygon.add(center + a.outDir * a.setback - a.outRight * a.halfWidth);
        polygon.add(pA);

        var dAngle = b.angle - a.angle;
        if (dAngle <= 0) dAngle += 2 * math.pi;

        // Quadratic Bezier corner fillet using the tangent intersection as control.
        final ctrl = _intersectRays(pA, a.outDir * -1, pB, b.outDir * -1);
        final curbArc = <V3>[];
        final outerArc = <V3>[];
        final walk = math.max(a.walkRight, b.walkLeft);
        const steps = 5;
        if (ctrl != null &&
            (ctrl - center).length < math.max(a.setback, b.setback) + 12 &&
            dAngle > 0.2 &&
            dAngle < math.pi - 0.15) {
          for (var k = 0; k <= steps; k++) {
            final t = k / steps;
            final u = 1 - t;
            final pt = pA * (u * u) + ctrl * (2 * u * t) + pB * (t * t);
            curbArc.add(pt);
            if (k > 0 && k < steps) polygon.add(pt);
            if (walk > 0) {
              // Outward normal from corner arc towards the building lot.
              final tang = ((ctrl - pA) * (2 * u) + (pB - ctrl) * (2 * t)).unit;
              final outN = xzRight(tang) * -1;
              outerArc.add(pt + outN * walk);
            }
          }
          final mid = curbArc[steps ~/ 2];
          final rampDir = (center - mid).unit;
          fillets.add(
            CornerFillet(
              curbArc: curbArc,
              outerArc: outerArc,
              hasRamp: walk > 0 && (a.hasZebra || b.hasZebra || hasSig),
              rampDir: rampDir,
              radius: (pA - ctrl).length,
            ),
          );
        }
      }

      final names = <String>{
        for (final a in arms)
          if (a.segment.street.name.isNotEmpty) a.segment.street.name,
      }.toList();

      junctions.add(
        StreetJunction(
          id: junctions.length,
          center: center,
          arms: arms,
          fillets: fillets,
          polygon: polygon,
          hasSignal: hasSig,
          hasStop: hasStop,
          isHighway: anyHighway,
          clusterId: -1,
          streetNames: names,
        ),
      );
    }

    // 5. Cluster signalized intersections (within 24 m) so dual carriageways
    //    like 19th Ave & Judah share one coordinated California signal controller.
    yield null;
    final signals = _buildSignalIntersections(tile, junctions, segments);
    yield null;

    // 6. Compute Highway 1 sidewalk gaps where side streets cross Highway 1.
    final hwHint = highwayHintForTile(tile, highways);
    final highwayGaps = _buildHighwayGaps(
      tile,
      segments,
      junctions,
      highways,
      hwHint,
    );
    yield null;

    // 7. Project `garage` buildings onto nearest sidewalk edges for driveway cuts.
    for (final _ in _projectDrivewaysAsync(tile, segments)) {
      yield null;
    }

    // 8. BFS distance from Highway 1 along drivable streets + natural end caps.
    for (final _ in _computeHighwayDistancesAsync(
      segments,
      highwayNodeIds,
      highways,
      hwHint,
    )) {
      yield null;
    }
    final endCaps = _buildEndCaps(tile, segments, nodeSegments);
    yield null;

    // 9. Bus stops along major arterials & Highway 1 in towns.
    final busStops = _buildBusStops(
      tile,
      segments,
      junctions,
      highways,
      hwHint,
    );
    yield null;

    // 10. Parked cars along `park` sides (and eligible town streets), keeping
    //     driveways, hydrants, corners, and bus stops clear.
    final parkedCars = <ParkedSlot>[];
    for (final _ in _buildParkedCarsAsync(
      tile,
      segments,
      busStops,
      parkedCars,
    )) {
      yield null;
    }

    // 11. Keep plants clear of tram corridors beyond the paved footprint.
    final segGrid = <(int, int), List<StreetSegment>>{};
    for (var si = 0; si < segments.length; si++) {
      final seg = segments[si];
      if (seg.street.isHighway || !seg.street.tram) continue;
      final pad =
          seg.street.halfWidth +
          math.max(seg.street.walkLeft, seg.street.walkRight) +
          1.0;
      final x0 = math.min(seg.start.x, seg.end.x) - pad;
      final x1 = math.max(seg.start.x, seg.end.x) + pad;
      final z0 = math.min(seg.start.z, seg.end.z) - pad;
      final z1 = math.max(seg.start.z, seg.end.z) + pad;
      for (var j = (z0 / _cell).floor(); j <= (z1 / _cell).floor(); j++) {
        for (var i = (x0 / _cell).floor(); i <= (x1 / _cell).floor(); i++) {
          (segGrid[(i, j)] ??= []).add(seg);
        }
      }
      if (si % 40 == 39) yield null;
    }
    yield StreetGraph._(
      tile: tile,
      segments: segments,
      junctions: junctions,
      signals: signals,
      highwayGaps: highwayGaps,
      parkedCars: parkedCars,
      endCaps: endCaps,
      busStops: busStops,
      highwayMedian: median,
      tramRoutes: tramRoutes,
      highwayHint: hwHint,
      segGrid: segGrid,
    );
  }

  static V3? _intersectRays(V3 p, V3 dp, V3 q, V3 dq) {
    final det = dp.x * dq.z - dp.z * dq.x;
    if (det.abs() < 1e-4) return null;
    final rx = q.x - p.x, rz = q.z - p.z;
    final t = (rx * dq.z - rz * dq.x) / det;
    if (t < 0 || t > 25) return null;
    return V3(p.x + dp.x * t, 0, p.z + dp.z * t);
  }

  static List<SignalIntersection> _buildSignalIntersections(
    StreetTile tile,
    List<StreetJunction> junctions,
    List<StreetSegment> segments,
  ) {
    // Collect candidate signal points from signalized junctions AND `.st`
    // signal nodes that may have only 1 street listed (e.g. Half Moon Bay).
    final candidates =
        <({V3 pos, bool isHighway, bool hasTram, List<TownStreet> streets})>[];

    for (final j in junctions) {
      if (!j.hasSignal) continue;
      candidates.add((
        pos: j.center,
        isHighway: j.isHighway,
        hasTram: j.arms.any((a) => a.segment.street.tram),
        streets: [for (final a in j.arms) a.segment.street],
      ));
    }
    for (final n in tile.nodes) {
      if (!n.hasSignal) continue;
      final nearExisting = candidates.any(
        (c) => (c.pos - n.position).length < 6.0,
      );
      if (nearExisting) continue;
      final sts = [
        for (final idx in n.streetIndices)
          if (idx >= 0 && idx < tile.streets.length) tile.streets[idx],
      ];
      if (sts.isEmpty) continue;
      candidates.add((
        pos: n.position,
        isHighway: sts.any((s) => s.isHighway),
        hasTram: sts.any((s) => s.tram),
        streets: sts,
      ));
    }

    // Greedy cluster within 26 m so dual-carriageway crossings unify.
    final clusters = <List<int>>[];
    final used = List<bool>.filled(candidates.length, false);
    for (var i = 0; i < candidates.length; i++) {
      if (used[i]) continue;
      used[i] = true;
      final group = [i];
      var changed = true;
      while (changed) {
        changed = false;
        for (var j = 0; j < candidates.length; j++) {
          if (used[j]) continue;
          if (group.any(
            (k) => (candidates[k].pos - candidates[j].pos).length < 26.0,
          )) {
            used[j] = true;
            group.add(j);
            changed = true;
          }
        }
      }
      clusters.add(group);
    }

    final out = <SignalIntersection>[];
    for (var cid = 0; cid < clusters.length; cid++) {
      final group = clusters[cid];
      var cx = 0.0, cz = 0.0;
      var isHw = false, hasTram = false;
      final streetMap = <int, TownStreet>{};
      for (final idx in group) {
        final c = candidates[idx];
        cx += c.pos.x;
        cz += c.pos.z;
        isHw |= c.isHighway;
        hasTram |= c.hasTram;
        for (final s in c.streets) {
          streetMap[s.index] = s;
        }
      }
      final center = V3(cx / group.length, 0, cz / group.length);

      // Find all nearby drivable segments passing within 24 m of cluster center.
      final nearby = <StreetSegment>[
        for (final seg in segments)
          if ((seg.start - center).length < 26 ||
              (seg.end - center).length < 26)
            seg,
      ];
      if (nearby.isEmpty) continue;

      // Primary axis = highest roadClass / highway segment.
      nearby.sort((a, b) {
        final hwCmp =
            (b.street.isHighway ? 1 : 0) - (a.street.isHighway ? 1 : 0);
        if (hwCmp != 0) return hwCmp;
        return b.street.roadClass - a.street.roadClass;
      });
      final mainSeg = nearby.first;
      final mainDir = mainSeg.forward;
      final mainHeading = xzHeading(mainDir);

      // Cross axis = highest-class segment roughly perpendicular to mainDir.
      StreetSegment? crossSeg;
      for (final seg in nearby) {
        if (seg.forward.dot(mainDir).abs() < 0.65) {
          crossSeg = seg;
          break;
        }
      }
      final crossDir = crossSeg?.forward ?? xzRight(mainDir);
      final crossHeading = xzHeading(crossDir);

      // Measure extent of the crossing along both axes.
      var mainHW = mainSeg.street.halfWidth;
      var crossHW = crossSeg?.street.halfWidth ?? 5.5;
      if (group.length >= 2) {
        // Divided highway / divided street spans wider.
        var spanMain = mainHW, spanCross = crossHW;
        for (final idx in group) {
          final d = candidates[idx].pos - center;
          spanCross = math.max(spanCross, d.dot(mainDir).abs() + 4.5);
          spanMain = math.max(spanMain, d.dot(crossDir).abs() + 5.5);
        }
        mainHW = spanMain.clamp(4.0, 15.0);
        crossHW = spanCross.clamp(4.0, 14.0);
      }

      // Build stop approaches for each direction (both ways on 2-way streets).
      final stopLines = <StopApproach>[];
      for (final dirSign in const [1.0, -1.0]) {
        final dMain = mainDir * dirSign;
        stopLines.add(
          StopApproach(
            stopPos: center - dMain * (crossHW + 3.8),
            approachDir: dMain,
            heading: xzHeading(dMain),
            axis: 0,
            isHighway: isHw,
            halfWidth: mainHW,
          ),
        );
        if (crossSeg != null) {
          final dCross = crossDir * dirSign;
          stopLines.add(
            StopApproach(
              stopPos: center - dCross * (mainHW + 3.8),
              approachDir: dCross,
              heading: xzHeading(dCross),
              axis: 1,
              isHighway: false,
              halfWidth: crossHW,
            ),
          );
        }
      }

      final mainName = mainSeg.street.name.isNotEmpty
          ? mainSeg.street.name
          : (isHw ? 'Highway 1' : '');
      final crossName = crossSeg?.street.name ?? '';

      out.add(
        SignalIntersection(
          id: cid,
          center: center,
          mainHeading: mainHeading,
          crossHeading: crossHeading,
          mainName: mainName,
          crossName: crossName,
          isHighway: isHw,
          hasTram: hasTram,
          mainHalfWidth: mainHW,
          crossHalfWidth: crossHW,
          stopLines: stopLines,
        ),
      );
    }
    return out;
  }

  /// Fast coarse-stride station hint along `highways.first` inside [tile].
  static double? highwayHintForTile(StreetTile tile, List<RoadLine> highways) {
    if (highways.isEmpty) return null;
    return _hintForRoad(tile, highways.first);
  }

  /// Fast coarse-stride station hints for every [RoadLine] passing through [tile].
  static List<double?> highwayHintsForTile(
    StreetTile tile,
    List<RoadLine> highways,
  ) => [for (final r in highways) _hintForRoad(tile, r)];

  static double? _hintForRoad(StreetTile tile, RoadLine r) {
    final x0 = tile.x0 - 80, x1 = tile.x0 + 1104;
    final z0 = tile.z0 - 80, z1 = tile.z0 + 1104;
    for (var i = 0; i < r.count; i += 16) {
      final x = r.x[i], z = r.z[i];
      if (x >= x0 && x <= x1 && z >= z0 && z <= z1) return i * r.step;
    }
    return null;
  }

  static List<HighwayWalkGap> _buildHighwayGaps(
    StreetTile tile,
    List<StreetSegment> segments,
    List<StreetJunction> junctions,
    List<RoadLine> highways,
    double? hwHint,
  ) {
    if (highways.isEmpty || hwHint == null) return const [];
    final south = highways.first;
    final gaps = <HighwayWalkGap>[];
    double? hint = hwHint;

    for (final j in junctions) {
      if (!j.isHighway) continue;
      // Find non-highway arms leaving this highway junction.
      final sideArms = [
        for (final a in j.arms)
          if (!a.segment.street.isHighway && a.segment.street.drivable) a,
      ];
      if (sideArms.isEmpty) continue;
      if (!south.passesNear(j.center.x, j.center.z)) continue;
      final s = hint = south.project(j.center.x, j.center.z, hint: hint);
      final p = south.at(s);
      if (xzDist(p.position, j.center) > 35) continue;

      for (final arm in sideArms) {
        final side = arm.outDir.dot(p.right) >= 0 ? 1 : -1;
        final span = arm.halfWidth + 5.2;
        gaps.add(
          HighwayWalkGap(
            road: south,
            s0: s - span,
            s1: s + span,
            side: side,
            streetName: arm.segment.street.name,
            hasSignal: j.hasSignal,
            hasZebra: arm.hasZebra || j.hasSignal,
            center: j.center,
          ),
        );
      }
    }
    // Simplified polylines can pass straight through a crossing without
    // a vertex there (e.g. Geary). The .st node still names both streets.
    final byStreet = <int, List<StreetSegment>>{};
    for (final seg in segments) {
      (byStreet[seg.street.index] ??= []).add(seg);
    }
    for (final node in tile.nodes) {
      if (!node.streetIndices.any(
        (i) => byStreet[i]?.first.street.isHighway ?? false,
      )) {
        continue;
      }
      for (final road in highways) {
        if (!road.passesNear(node.x, node.z)) continue;
        final s = road.project(
          node.x,
          node.z,
          hint: road == south ? hwHint : null,
        );
        final p = road.at(s);
        if (xzDist(node.position, p.position) > 8) continue;
        for (final i in node.streetIndices) {
          for (final seg in byStreet[i] ?? const <StreetSegment>[]) {
            if (seg.street.isHighway) continue;
            final crossing = seg.project(node.x, node.z);
            if (crossing.distSq > 4) continue;
            final across = seg.forward.dot(p.right);
            if (across.abs() < .25) continue;
            for (final sign in [-1, 1]) {
              final length = sign > 0
                  ? seg.length - crossing.along
                  : crossing.along;
              if (length < 1) continue;
              final side = (across * sign).sign.toInt();
              final span = seg.street.halfWidth / across.abs() + 5.2;
              gaps.add(
                HighwayWalkGap(
                  road: road,
                  s0: s - span,
                  s1: s + span,
                  side: side,
                  streetName: seg.street.name,
                  hasSignal: node.hasSignal,
                  hasZebra: node.zebraMask != 0,
                  center: node.position,
                ),
              );
            }
          }
        }
      }
    }
    return gaps;
  }

  static Iterable<void> _projectDrivewaysAsync(
    StreetTile tile,
    List<StreetSegment> segments,
  ) sync* {
    // Spatial hash of segments with sidewalks for fast garage lookup.
    final grid = <(int, int), List<StreetSegment>>{};
    for (final seg in segments) {
      if (seg.street.isHighway) continue;
      if (seg.street.walkLeft <= 0 && seg.street.walkRight <= 0) continue;
      final x0 = math.min(seg.start.x, seg.end.x) - 24;
      final x1 = math.max(seg.start.x, seg.end.x) + 24;
      final z0 = math.min(seg.start.z, seg.end.z) - 24;
      final z1 = math.max(seg.start.z, seg.end.z) + 24;
      for (var j = (z0 / 32).floor(); j <= (z1 / 32).floor(); j++) {
        for (var i = (x0 / 32).floor(); i <= (x1 / 32).floor(); i++) {
          (grid[(i, j)] ??= []).add(seg);
        }
      }
    }
    yield null;

    for (var bi = 0; bi < tile.buildings.length; bi++) {
      final b = tile.buildings[bi];
      if (bi % 80 == 79) yield null;
      if (!b.hasGarage) continue;
      final front = b.frontEdge;
      if (front == null) continue;
      final mid = front.$1;
      final bucket = grid[((mid.x / 32).floor(), (mid.z / 32).floor())];
      if (bucket == null) continue;

      StreetSegment? bestSeg;
      var bestDist = 26.0 * 26.0;
      var bestAlong = 0.0;
      var bestSide = 1;

      for (final seg in bucket) {
        final proj = seg.project(mid.x, mid.z);
        if (proj.along < seg.startSetback + 4.5 ||
            proj.along > seg.length - seg.endSetback - 4.5) {
          continue;
        }
        final side = proj.offset >= 0 ? 1 : -1;
        final walk = side > 0 ? seg.street.walkRight : seg.street.walkLeft;
        if (walk <= 0) continue;
        final curbDist = proj.offset.abs() - seg.street.halfWidth;
        if (curbDist < 0.5 || curbDist > 22.0) continue;
        if (proj.distSq < bestDist) {
          bestDist = proj.distSq;
          bestSeg = seg;
          bestAlong = proj.along;
          bestSide = side;
        }
      }

      if (bestSeg != null) {
        // Avoid overlapping two driveway cuts within 4.2 m on the same side.
        final tooClose = bestSeg.driveways.any(
          (d) => d.side == bestSide && (d.along - bestAlong).abs() < 4.2,
        );
        if (!tooClose) {
          bestSeg.driveways.add(
            DrivewayCut(along: bestAlong, side: bestSide, halfWidth: 1.75),
          );
        }
      }
    }
    for (final seg in segments) {
      seg.driveways.sort((a, b) => a.along.compareTo(b.along));
    }
    yield null;
  }

  static Iterable<void> _computeHighwayDistancesAsync(
    List<StreetSegment> segments,
    Set<int> highwayNodeIds,
    List<RoadLine> highways,
    double? hwHint,
  ) sync* {
    final adj = <int, List<(int, StreetSegment)>>{};
    final nodeDist = <int, double>{};
    final queue = <int>[];

    for (final seg in segments) {
      (adj[seg.startNodeId] ??= []).add((seg.endNodeId, seg));
      (adj[seg.endNodeId] ??= []).add((seg.startNodeId, seg));
      if (seg.street.isHighway) {
        seg.distanceFromHighway = 0;
        nodeDist[seg.startNodeId] = 0;
        nodeDist[seg.endNodeId] = 0;
      }
    }
    for (final id in highwayNodeIds) {
      nodeDist[id] = 0;
    }
    // Also seed any segment within 25 m of a RoadLine (for tiles adjacent to
    // Highway 1 like 45_-176 and 49_-144 where Highway 1 runs right on the border).
    if (highways.isNotEmpty && hwHint != null) {
      final south = highways.first;
      double? hint = hwHint;
      for (var si = 0; si < segments.length; si++) {
        final seg = segments[si];
        if (si % 36 == 35) yield null;
        if (seg.distanceFromHighway == 0) continue;
        for (final (nid, pt) in [
          (seg.startNodeId, seg.start),
          (seg.endNodeId, seg.end),
        ]) {
          if (nodeDist.containsKey(nid)) continue;
          if (!south.passesNear(pt.x, pt.z)) continue;
          final s = hint = south.project(pt.x, pt.z, hint: hint);
          final p = south.at(s);
          final d = xzDist(p.position, pt);
          if (d < 45) {
            nodeDist[nid] = d;
          }
        }
      }
    }
    yield null;

    queue.addAll(nodeDist.keys);
    // Simple Bellman-Ford / SPFA over small tile graph (< 1000 nodes).
    var head = 0;
    while (head < queue.length) {
      final u = queue[head++];
      final du = nodeDist[u]!;
      if (du > 420) continue;
      for (final (v, seg) in adj[u] ?? const <(int, StreetSegment)>[]) {
        final nd = du + seg.length;
        if (nd < (nodeDist[v] ?? double.infinity)) {
          nodeDist[v] = nd;
          queue.add(v);
        }
      }
    }

    for (final seg in segments) {
      if (seg.street.isHighway) {
        seg.distanceFromHighway = 0;
      } else {
        final d0 = nodeDist[seg.startNodeId] ?? double.infinity;
        final d1 = nodeDist[seg.endNodeId] ?? double.infinity;
        seg.distanceFromHighway = math.min(d0, d1);
      }
    }
    yield null;
  }

  static List<StreetEndCap> _buildEndCaps(
    StreetTile tile,
    List<StreetSegment> segments,
    Map<int, List<(StreetSegment, bool)>> nodeSegments,
  ) {
    const drivableLimit = 300.0;
    final caps = <StreetEndCap>[];
    final placed = <V3>[];

    bool tooClose(V3 p) => placed.any((q) => (q - p).length < 18.0);

    for (final seg in segments) {
      if (seg.street.isHighway || seg.street.roadClass < 2) continue;
      if (seg.usableLength < 12.0) continue;
      final dStart = seg.distanceFromHighway;
      if (dStart > drivableLimit + 40) continue;
      final dEnd = dStart + seg.length;

      // Place a natural closure where a drivable side street reaches ~300 m
      // off Highway 1, OR at a cul-de-sac dead end within 320 m.
      final crossesLimit = dStart < drivableLimit && dEnd >= drivableLimit;
      final endDegree = nodeSegments[seg.endNodeId]?.length ?? 0;
      final nearBorder =
          (seg.end.x - tile.x0) < 12 ||
          (tile.x0 + 1024 - seg.end.x) < 12 ||
          (seg.end.z - tile.z0) < 12 ||
          (tile.z0 + 1024 - seg.end.z) < 12;

      if (crossesLimit) {
        final along = (drivableLimit - dStart).clamp(
          seg.startSetback + 6.0,
          seg.length - seg.endSetback - 6.0,
        );
        final pos = seg.pointAt(along);
        if (!tooClose(pos)) {
          placed.add(pos);
          final seed = (pos.x * 7 + pos.z * 13).round().abs();
          caps.add(
            StreetEndCap(
              position: pos,
              heading: seg.heading,
              width: seg.street.width,
              kind: seed.isEven
                  ? EndCapKind.parkedVan
                  : EndCapKind.barricadeFence,
            ),
          );
        }
      } else if (endDegree == 1 && !nearBorder && dStart < drivableLimit) {
        final pos = seg.pointAt(seg.length - 4.0);
        if (!tooClose(pos)) {
          placed.add(pos);
          caps.add(
            StreetEndCap(
              position: pos,
              heading: seg.heading,
              width: seg.street.width,
              kind: EndCapKind.turnaround,
            ),
          );
        }
      }
    }
    return caps;
  }

  static List<BusStop> _buildBusStops(
    StreetTile tile,
    List<StreetSegment> segments,
    List<StreetJunction> junctions,
    List<RoadLine> highways,
    double? hwHint,
  ) {
    final stops = <BusStop>[];
    // Explicit shelters from `.st` `things`.
    for (final t in tile.things) {
      if (t.kind != 'shelter') continue;
      final h = t.heading;
      final r = V3(math.cos(h), 0, math.sin(h));
      stops.add(BusStop(position: t.position, heading: h, right: r, side: 1));
    }
    // Add realistic Muni/SamTrans bus stops along Highway 1 in towns.
    if (highways.isNotEmpty && hwHint != null) {
      final south = highways.first;
      double? hint = hwHint;
      for (final j in junctions) {
        if (!j.isHighway || !j.hasSignal) continue;
        if (!south.passesNear(j.center.x, j.center.z)) continue;
        final s =
            (hint = south.project(j.center.x, j.center.z, hint: hint)) + 22.0;
        if (s < 0 || s > south.length) continue;
        final p = south.at(s);
        final pave = Pavement.of(p);
        final pos = V3(
          p.position.x + p.right.x * (pave.right + 1.8),
          0,
          p.position.z + p.right.z * (pave.right + 1.8),
        );
        if (stops.any((b) => xzDist(b.position, pos) < 110)) continue;
        stops.add(
          BusStop(position: pos, heading: p.heading, right: p.right, side: 1),
        );
      }
    }
    // In featured towns (Zone A SF/Pacifica/HMB & Zone B Carmel), also add
    // sidewalk bus stops on major arterials (Judah St, Main St, San Mateo Rd).
    if (tile.isFeatured) {
      for (final seg in segments) {
        if (seg.street.isHighway || seg.street.roadClass < 3) continue;
        if (seg.usableLength < 34.0) continue;
        final walk = seg.street.walkRight;
        if (walk < 1.4) continue;
        final along = seg.startSetback + seg.usableLength * 0.35;
        final pos = seg.pointAt(along, seg.street.halfWidth + walk * 0.55);
        if (stops.any((b) => xzDist(b.position, pos) < 135)) continue;
        stops.add(
          BusStop(
            position: pos,
            heading: seg.heading,
            right: seg.right,
            side: 1,
          ),
        );
      }
    }
    return stops;
  }

  static Iterable<void> _buildParkedCarsAsync(
    StreetTile tile,
    List<StreetSegment> segments,
    List<BusStop> busStops,
    List<ParkedSlot> slots,
  ) sync* {
    // Seven natural traffic body lengths matching TrafficView._Body.
    const modelLengths = [4.76, 4.10, 4.86, 5.48, 5.67, 4.58, 4.65];
    const modelHalfWidths = [0.92, 0.89, 0.99, 1.02, 1.02, 0.94, 0.91];

    final hydrants = [
      for (final t in tile.things)
        if (t.kind == 'hydrant') t.position,
    ];
    final featured = tile.isFeatured;
    final isCity = tile.town?.isCity ?? false;

    int pickModel(math.Random rng) {
      final r = rng.nextInt(100);
      return switch (r) {
        < 28 => 0, // saloon
        < 48 => 1, // hatchback
        < 68 => 2, // suv
        < 80 => 3, // pickup
        < 86 => 4, // camper / van
        < 93 => 5, // wagon
        _ => 6, // coupe
      };
    }

    for (var si = 0; si < segments.length; si++) {
      final seg = segments[si];
      if (si % 24 == 23) yield null;
      if (seg.street.isHighway) continue;
      if (seg.street.roadClass < 2) continue;
      if (seg.usableLength < 14.0) continue;

      // Featured downtown Main Street (e.g. Half Moon Bay Main St, Carmel
      // Ocean Ave) uses classic 45-degree nose-in diagonal curb parking!
      final diagonalMain = seg.diagonalParking;
      final allowLeft = seg.parksLeft, allowRight = seg.parksRight;
      if (!allowLeft && !allowRight) continue;

      for (final side in const [-1, 1]) {
        if (side < 0 && !allowLeft) continue;
        if (side > 0 && !allowRight) continue;
        // Skip tram lane sides where width is too tight for parked cars.
        if (seg.street.tram && seg.street.width < 4.8) continue;

        final curbOffset = diagonalMain
            ? seg.street.halfWidth - 1.65
            : seg.street.halfWidth - 1.05;
        if (curbOffset < 1.25) continue;

        // Right way round: parallel faces forward on right / reverse on left;
        // diagonal Main St stalls nose-in at 45 degrees toward the curb.
        final facesForward = side > 0 || seg.street.oneWay;
        final heading = diagonalMain
            ? seg.heading + (side > 0 ? math.pi * 0.25 : -math.pi * 0.75)
            : seg.heading + (facesForward ? 0.0 : math.pi);

        // Deterministic RNG per segment+side so placement is 100% repeatable
        // between rendering and collisions.
        final rng = math.Random(
          ((seg.start.x * 31 + seg.start.z * 17).round().abs() ^
                  (side > 0 ? 0x5A3 : 0xA5C)) &
              0x3FFFFFFF,
        );

        final from = seg.startSetback + (diagonalMain ? 6.0 : 6.5);
        final to = seg.length - seg.endSetback - (diagonalMain ? 6.0 : 6.5);
        var along = from + rng.nextDouble() * (diagonalMain ? 1.8 : 2.6);
        final occupyChance = diagonalMain
            ? 0.68
            : featured
            ? (isCity ? 0.78 : 0.64)
            : 0.56;

        while (along < to) {
          if (rng.nextDouble() < occupyChance) {
            final drivewayBlocked = seg.driveways.any(
              (d) => d.side == side && (d.along - along).abs() < 4.0,
            );
            final pos = seg.pointAt(along, side * curbOffset);
            final hydrantBlocked = hydrants.any((h) => xzDist(h, pos) < 4.5);
            final busBlocked = busStops.any(
              (b) => xzDist(b.position, pos) < 10.0,
            );
            if (!drivewayBlocked && !hydrantBlocked && !busBlocked) {
              final model = pickModel(rng);
              final color = rng.nextInt(14);
              final jitterOff = (rng.nextDouble() - 0.5) * 0.12;
              final jitterYaw = (rng.nextDouble() - 0.5) * 0.05;
              slots.add(
                ParkedSlot(
                  position: seg.pointAt(along, side * (curbOffset + jitterOff)),
                  heading: heading + jitterYaw,
                  model: model,
                  color: color,
                  length: modelLengths[model],
                  halfWidth: modelHalfWidths[model],
                  isDiagonal: diagonalMain,
                ),
              );
            }
          }
          along += diagonalMain
              ? (3.25 + rng.nextDouble() * 0.35)
              : (5.8 + rng.nextDouble() * 1.2);
        }
      }

      // Park people's cars nose-in on residential garage driveways in featured
      // towns (cleanly recessed behind the sidewalk, facing the garage).
      if (featured && seg.driveways.isNotEmpty) {
        final dRng = math.Random(
          ((seg.start.x * 19 + seg.start.z * 43).round().abs() ^ 0x3D5) &
              0x3FFFFFFF,
        );
        for (final d in seg.driveways) {
          if (dRng.nextDouble() > 0.44) continue;
          final walk = d.side > 0 ? seg.street.walkRight : seg.street.walkLeft;
          if (walk <= 0) continue;
          // Recessed onto private driveway apron behind the sidewalk line.
          final apronOff =
              seg.street.halfWidth + walk + 2.35 + dRng.nextDouble() * 0.55;
          final pos = seg.pointAt(d.along, d.side * apronOff);
          final model = pickModel(dRng);
          // Heading perpendicular to street, nose facing the house garage.
          final driveHeading =
              seg.heading +
              d.side * (math.pi * 0.5) +
              (dRng.nextDouble() - 0.5) * 0.06;
          slots.add(
            ParkedSlot(
              position: pos,
              heading: driveHeading,
              model: model,
              color: dRng.nextInt(14),
              length: modelLengths[model],
              halfWidth: modelHalfWidths[model],
              inDriveway: true,
            ),
          );
        }
      }
    }
    yield null;
  }
}
