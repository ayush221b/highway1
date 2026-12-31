import 'dart:math' as math;
import 'dart:typed_data';

import '../core/contracts.dart';
import '../core/features.dart';
import '../core/lamps.dart';
import '../core/solids.dart';
import 'roadside/placement.dart';
import 'clearance.dart';

/// Splits a long four-cornered outline into pieces of at most [piece] metres,
/// so each can follow a bending road. The part a car can hit then stays with
/// the railing that is drawn.
List<List<(double, double)>> alongRoad(
  List<(double, double)> ring, {
  double piece = 6,
}) {
  if (ring.length != 4) return [ring];
  double run(int i, int j) => (ring[j].$2 - ring[i].$2).abs();
  // The two sides that run with the road.
  final (a, b, c, d) = run(0, 1) > run(1, 2) ? (0, 1, 3, 2) : (1, 2, 0, 3);
  final n = (math.max(run(a, b), run(c, d)) / piece).ceil();
  if (n < 2) return [ring];
  (double, double) at(int i, int j, double t) => (
    ring[i].$1 + (ring[j].$1 - ring[i].$1) * t,
    ring[i].$2 + (ring[j].$2 - ring[i].$2) * t,
  );
  return [
    for (var k = 0; k < n; k++)
      [
        at(a, b, k / n),
        at(a, b, (k + 1) / n),
        at(c, d, (k + 1) / n),
        at(c, d, k / n),
      ],
  ];
}

/// Reference mesh coordinates run south from the midpoint of the main span.
/// Match the *common* centre of the carriageways, not a southbound lane centre.
class GateAlignment {
  GateAlignment(this.road, V3 site) : station = road.project(site.x, site.z) {
    final at = road.at(station);
    available =
        (at.position - site).length < 170 &&
        station > 1440 &&
        station + 1510 < road.length;
  }

  final RoadModel road;
  final double station;
  late final bool available;

  /// The anchorage pylons taper: their outlines are those of the foot, far
  /// below, while at the height of the road the faces stand further out.
  static double face(double x, double low, double high) =>
      high - low > 40 && x.abs() < 9.9 ? x.sign * 9.9 : x;

  static double deck(double z) {
    final a = z.abs();
    final t = math.min(a, 640.08) / 640.08;
    return 82.57 - 7.57 * t * t - .02365 * math.max(0.0, a - 640.08);
  }

  /// The lamps on the deck, where `roadway` in tool/landmarks/gate.py has them.
  Iterable<Lamp> get lamps sync* {
    for (var i = 0; i < 176; i += 4) {
      final z = 1320 - 2760 * i / 176, y = deck(z) + 8.72;
      for (final x in const [-7.9, 7.9]) {
        yield Lamp(place(x, y, z), LampKind.bridge);
      }
    }
  }

  V3 place(double x, double y, double z) {
    final p = road.at(station + z);
    // The service road passes under the west end of the Marin anchorage.
    // Leave the bottom of that pier open below the truss. These are local
    // coordinates of the stone box in the Gate model.
    if (x < -8 && x > -21 && (z + 983).abs() < 12.1 && y < 0) {
      y = deck(z) - 4;
    }
    final center = p.divided ? p.leftLanes - p.infill : 0.0;
    final width = p.divided
        ? p.rightLanes - center
        : math.max(p.rightLanes, -p.leftLanes);
    // Line up the orange railing with the continuous outer shoulder wall.
    // The toll booths sit either side of the live lanes.
    final widening = math.max(0.0, width + p.shoulder - 9.12);
    final dx = x + x.sign * widening * math.min(1.0, x.abs() / 9.12);
    final base = p.position - p.right * (dx - center);
    // Pin the foundations to sea level and the saddles to their survey height.
    final w = (1 - (y - deck(z)).abs() / 56).clamp(0.0, 1.0);
    final lift = p.position.y - deck(z) + math.tan(p.bank) * (dx - center);
    return V3(base.x, y + w * lift, base.z);
  }
}

/// Read the LM01 footprint stream independently of mesh loading.
class LandmarkBlocks {
  LandmarkBlocks(this.data);
  final ByteData data;
  int cursor = 36;

  // Local coordinates in the Gate model. Each booth, its island and its
  // windows share one decision. The overhead canopy spans all the lanes.
  final _omitted = <(double, double)>[];
  bool omitted(double x, double z) =>
      _omitted.any((v) => (v.$1 - x).abs() < 1 && (v.$2 - z).abs() < 6.1);

  double _float() {
    cursor += 4;
    return data.getFloat32(cursor - 4, Endian.little);
  }

  Iterable<Block> read(
    V3 Function(double, double, double) place, {
    GateAlignment? gate,
    Clearance? clearance,
    required RoadFeatures features,
  }) sync* {
    final count = data.getUint32(28, Endian.little);
    for (var i = 0; i < count; i++) {
      final n = data.getUint8(cursor++), low = _float(), high = _float();
      final outline = [
        for (var j = 0; j < n; j++)
          (
            gate == null ? _float() : GateAlignment.face(_float(), low, high),
            _float(),
          ),
      ];
      if (gate != null && clearance != null && n == 4) {
        final x = (outline.first.$1 + outline[2].$1) * .5;
        final z = (outline.first.$2 + outline[2].$2) * .5;
        // Beyond the suspension model the low, twelve-metre islands
        // precede their four-metre booths in the footprint stream.
        if (z > 1440 && high - low < 1) {
          final island = Block(
            [for (final (u, v) in outline) place(u, low, v)],
            place(x, low, z).y,
            place(x, high + 5.4, z).y,
          );
          if (clearance.place(
                'toll island',
                Footprint.polygon(island),
                highwayOnly: true,
              ) ==
              null) {
            _omitted.add((x, z));
          }
        }
        if (omitted(x, z)) continue;
      }
      // The orange railing mesh has a single continuous collision face in
      // Collisions. Keep the solid only beyond that wall on the approaches.
      final railing =
          gate != null &&
          outline.every((v) => v.$1.abs() >= 9.15 && v.$1.abs() <= 9.40);
      for (final part in gate == null ? [outline] : alongRoad(outline)) {
        if (railing) {
          final s = gate.station + (part.first.$2 + part[2].$2) * .5;
          if (features.bridges.contains(s) ||
              gate.road.at(s).kind == RoadKind.bridge) {
            continue;
          }
        }
        final ring = <V3>[];
        var lo = double.infinity, hi = -double.infinity;
        for (final (x, z) in part) {
          final p = place(x, low, z);
          ring.add(p);
          lo = math.min(lo, p.y);
          hi = math.max(hi, place(x, high, z).y);
        }
        yield Block(ring, lo, hi);
      }
    }
  }
}

class LandmarkSite {
  LandmarkSite(this.name, Map<String, dynamic> data)
    : anchor = V3(data['x'], data['y'], data['z']),
      turn = data['turn'],
      radius = (data['radius'] as num).toDouble(),
      reach = (data['reach'] as num).toDouble(),
      ground = data['ground'];

  final String name, ground;
  final double radius, reach;
  V3 anchor;
  double turn;
  GateAlignment? gate;
  void align(RoadModel road) {
    if (name == 'gate') {
      final fit = GateAlignment(road, anchor);
      if (fit.available) gate = fit;
    } else if (ground == 'road') {
      final s = road.project(anchor.x, anchor.z);
      final p = road.at(s);
      if ((p.position - anchor).length > 45) return;
      // +X is east in the model. The plaque faces the road from the west rail.
      turn = p.heading - math.pi;
      anchor = name == 'bixby' ? p.atOffset(p.edge(1) + .64) : p.position;
    }
  }

  late final double _cos = math.cos(turn), _sin = math.sin(turn);
  V3 point(double x, double y, double z) {
    if (gate case final fit?) return fit.place(x, y, z) - anchor;
    return V3(x * _cos - z * _sin, y, x * _sin + z * _cos);
  }

  /// Surveyed groups of buildings move as a unit, including their mesh.
  bool fit(Clearance clearance, List<Block> blocks, {List<Block>? omitted}) {
    bool fits(List<Block> group) => group.every(
      (b) => clearance.canStand(Footprint.polygon(b), highwayOnly: true),
    );
    if (fits(blocks)) return true;
    if (ground == 'land') {
      for (var i = 1; i <= 16; i++) {
        for (var j = 0; j < 16; j++) {
          final a = j * math.pi / 8;
          final delta = V3(math.cos(a), 0, math.sin(a)) * (i * .25);
          final shifted = [
            for (final b in blocks)
              Block([for (final v in b.ring) v + delta], b.low, b.high),
          ];
          if (fits(shifted)) {
            blocks.setAll(0, shifted);
            anchor += delta;
            clearance.recordChange(name, moved: true);
            return true;
          }
        }
      }
    }
    // Large sites contain many separate sheds, tanks and piers. Retain
    // all the buildings that fit when the whole group cannot be moved.
    blocks.removeWhere((b) {
      if (clearance.canStand(Footprint.polygon(b), highwayOnly: true)) {
        return false;
      }
      clearance.recordChange(name, moved: false);
      omitted?.add(b);
      return true;
    });
    return blocks.isNotEmpty;
  }

  V3 worldPoint(double x, double y, double z) => point(x, y, z) + anchor;
}

/// The index contains only the header and outlines of each near mesh. Even
/// sites without building replacements (piers, for example) reserve streets.
/// Use a separate site for alignment so fitting a mesh cannot move its index.
void reserveLandmarks(
  ByteData index,
  Map<String, dynamic> table,
  RoadModel road,
  RoadFeatures features,
  Clearance clearance,
) {
  var offset = 0;
  while (offset < index.lengthInBytes) {
    final n = index.getUint8(offset);
    final size = index.getUint32(offset + 1, Endian.little);
    offset += 5;
    final name = String.fromCharCodes(
      Uint8List.sublistView(index, offset, offset + n),
    );
    offset += n;
    final site = LandmarkSite(name, table[name])..align(road);
    final stream = LandmarkBlocks(
      ByteData.sublistView(index, offset, offset + size),
    );
    offset += size;
    for (final b in stream.read(
      site.worldPoint,
      gate: site.gate,
      features: features,
    )) {
      clearance.landmarks.add(site, b);
    }
  }
}
