/// Pure-Dart reader for town data (`.st`, `.bl`, `towns.json`) per CONTRACT.md.
///
/// Temporary reader owned by the `streets` job until `lib/core/town.dart`
/// merges; callers only depend on these immutable data types.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../../core/contracts.dart';

/// Town metadata from `towns.json`.
class TownInfo {
  const TownInfo({
    required this.id,
    required this.name,
    required this.population,
    required this.elevationFt,
    required this.style,
    required this.s0,
    required this.s1,
  });

  final int id;
  final String name;
  final int population;
  final int elevationFt;

  /// One of: `city`, `coast`, `coast-farm`, `bay`, `big-sur`.
  final String style;
  final double s0, s1;

  bool get isCity => style == 'city';

  /// True for the narrowed high-polish zones:
  /// - Zone A: Golden Gate to Pigeon Point (miles 0..51: SF, Pacifica, Half Moon Bay)
  /// - Zone B: Carmel to McWay Falls (miles 123..161: Carmel, Big Sur)
  /// - Arrival at Hearst Castle (San Simeon / Hearst).
  /// Everywhere else (Santa Cruz, Moss Landing, Monterey, Ragged Point) stays
  /// strictly data-driven with no extra hand polish.
  bool get isFeatured {
    final lower = name.toLowerCase();
    if (lower.contains('santa cruz') ||
        lower.contains('moss landing') ||
        lower.contains('monterey') ||
        lower.contains('ragged point') ||
        lower.contains('marina') ||
        lower.contains('seaside') ||
        lower.contains('capitola') ||
        lower.contains('aptos')) {
      return false;
    }
    const mile = 1609.344;
    if (s0 < 56 * mile) return true;
    if (s0 >= 122 * mile && s0 <= 166 * mile) return true;
    if (lower.contains('san simeon') || lower.contains('hearst')) return true;
    return lower.contains('san francisco') ||
        lower.contains('pacifica') ||
        lower.contains('half moon bay') ||
        lower.contains('carmel');
  }

  static List<TownInfo> parseList(String text) {
    final decoded = jsonDecode(text) as List<dynamic>;
    return [
      for (final raw in decoded)
        if (raw is Map<String, dynamic>)
          TownInfo(
            id: (raw['id'] as num).toInt(),
            name: (raw['name'] as String?) ?? '',
            population: (raw['population'] as num?)?.toInt() ?? 0,
            elevationFt: (raw['elevation_ft'] as num?)?.toInt() ?? 0,
            style: (raw['style'] as String?) ?? 'coast',
            s0: (raw['s0'] as num?)?.toDouble() ?? 0,
            s1: (raw['s1'] as num?)?.toDouble() ?? 0,
          ),
    ];
  }
}

/// Median treatment on a town street or town stretch of Highway 1.
enum MedianKind {
  painted(0),
  kerb(1),
  planted(2),
  barrier(3);

  const MedianKind(this.code);
  final int code;

  static MedianKind fromCode(int code) => switch (code) {
    1 => MedianKind.kerb,
    2 => MedianKind.planted,
    3 => MedianKind.barrier,
    _ => MedianKind.painted,
  };
}

/// One street polyline from a tile's `.st` file.
class TownStreet {
  const TownStreet({
    required this.index,
    required this.name,
    required this.roadClass,
    required this.width,
    required this.lanesFwd,
    required this.lanesBack,
    required this.oneWay,
    required this.parkLeft,
    required this.parkRight,
    required this.walkLeft,
    required this.walkRight,
    required this.median,
    required this.tram,
    required this.grade,
    required this.isHighway,
    required this.points,
  });

  final int index;
  final String name;

  /// 5 highway, 4 main, 3 connector, 2 local, 1 service/alley, 0 path.
  final int roadClass;
  final double width;
  final int lanesFwd, lanesBack;
  final bool oneWay;
  final bool parkLeft, parkRight;
  final double walkLeft, walkRight;
  final MedianKind median;
  final bool tram;
  final int grade;
  final bool isHighway;

  /// World XZ vertices (y = 0 until sampled on terrain).
  final List<V3> points;

  bool get isMainStreet {
    final lower = name.toLowerCase();
    return lower == 'main street' ||
        lower == 'main st' ||
        lower == 'ocean avenue' ||
        lower == 'ocean ave';
  }

  double get halfWidth => width * 0.5;

  /// Only ground-level (`grade != 0`) roads are draped onto terrain; overpasses
  /// and tunnels (`grade == 0`) must never drape across sunken freeways.
  bool get drivable => roadClass >= 1 && grade != 0;
}

/// An intersection or crossing node from `.st`.
class StreetNode {
  const StreetNode({
    required this.kind,
    required this.x,
    required this.z,
    required this.streetIndices,
    required this.hasSignal,
    required this.zebraMask,
    required this.hasStop,
  });

  final String kind;
  final double x, z;
  final List<int> streetIndices;
  final bool hasSignal;
  final int zebraMask;
  final bool hasStop;

  V3 get position => V3(x, 0, z);
}

/// A street-side prop from `.st` `things`.
class StreetThing {
  const StreetThing({
    required this.kind,
    required this.x,
    required this.z,
    required this.heading,
    required this.text,
  });

  /// signal|lamp|stop|sign|hydrant|bin|bench|shelter|pole|palm|flag
  final String kind;
  final double x, z;
  final double heading;
  final String text;

  V3 get position => V3(x, 0, z);
}

/// A fence, hedge or wall polyline from `.st` `fences`.
class StreetFence {
  const StreetFence({
    required this.kind,
    required this.height,
    required this.points,
  });

  /// wood|wire|hedge|wall
  final String kind;
  final double height;
  final List<V3> points;
}

/// Minimal building footprint record from `.bl`, used for driveway cuts
/// (`garage` flag bit 8) and tile town identity.
class StreetBuilding {
  const StreetBuilding({
    required this.baseHeight,
    required this.use,
    required this.townId,
    required this.flags,
    required this.frontEdgeIndex,
    required this.corners,
  });

  final double baseHeight;
  final int use;
  final int townId;
  final int flags;
  final int frontEdgeIndex;
  final List<V3> corners;

  bool get hasGarage => (flags & 8) != 0;

  /// World-space midpoint and outward normal of the front edge facing the street.
  (V3 mid, V3 outward)? get frontEdge {
    final n = corners.length;
    if (n < 3) return null;
    final i = frontEdgeIndex % n;
    final a = corners[i], b = corners[(i + 1) % n];
    final edge = b - a;
    if (edge.length < 0.2) return null;
    // Corners are anticlockwise seen from above (+x east, +z south).
    // In XZ (x right, z down), outward normal of a->b is (-dz, dx).
    final out = V3(-edge.z, 0, edge.x).unit;
    return ((a + b) * 0.5, out);
  }

  /// Decodes `BL01` binary building records per CONTRACT.md.
  static List<StreetBuilding> unpack(Uint8List bytes, double x0, double z0) {
    if (bytes.length < 6) return const [];
    if (bytes[0] != 0x42 ||
        bytes[1] != 0x4C ||
        bytes[2] != 0x30 ||
        bytes[3] != 0x31) {
      throw const FormatException('Invalid BL01 header');
    }
    final d = ByteData.sublistView(bytes);
    final count = d.getUint16(4, Endian.little);
    final out = <StreetBuilding>[];
    var o = 6;
    for (var i = 0; i < count && o + 19 <= bytes.length; i++) {
      final baseH = d.getFloat32(o, Endian.little);
      // wall_cm (o+4), ridge_cm (o+6)
      final use = d.getUint8(o + 8);
      // levels (o+9), year (o+10)
      final townId = d.getUint8(o + 12);
      final flags = d.getUint8(o + 13);
      // r,g,b (o+14..16)
      final front = d.getUint8(o + 17);
      final nc = d.getUint8(o + 18);
      o += 19;
      if (o + nc * 4 > bytes.length) break;
      final corners = <V3>[];
      for (var k = 0; k < nc; k++) {
        final cx = d.getInt16(o + k * 4, Endian.little) / 16.0;
        final cz = d.getInt16(o + k * 4 + 2, Endian.little) / 16.0;
        corners.add(V3(x0 + cx, baseH, z0 + cz));
      }
      o += nc * 4;
      out.add(
        StreetBuilding(
          baseHeight: baseH,
          use: use,
          townId: townId,
          flags: flags,
          frontEdgeIndex: front,
          corners: corners,
        ),
      );
    }
    return out;
  }
}

/// Complete decoded street & town tile for one 1,024 m ground square.
class StreetTile {
  const StreetTile({
    required this.ix,
    required this.iz,
    required this.streets,
    required this.nodes,
    required this.things,
    required this.fences,
    required this.buildings,
    required this.town,
  });

  final int ix, iz;
  double get x0 => ix * 1024.0;
  double get z0 => iz * 1024.0;

  final List<TownStreet> streets;
  final List<StreetNode> nodes;
  final List<StreetThing> things;
  final List<StreetFence> fences;
  final List<StreetBuilding> buildings;
  final TownInfo? town;

  /// True in dense cities (e.g. San Francisco) where power wires are buried
  /// and steel lamp posts stand instead of timber utility poles.
  bool get isFeatured => town?.isFeatured ?? false;

  /// True when the tile's town buries power wires underground (SF, Daly City,
  /// Carmel, or tiles with no `.st` timber poles and urban infrastructure).
  bool get hasBuriedWires {
    if (town != null) {
      if (town!.isCity) return true;
      final lower = town!.name.toLowerCase();
      if (lower.contains('carmel')) return true;
    }
    final hasTimber = things.any((t) => t.kind == 'pole');
    return !hasTimber && streets.any((s) => s.tram);
  }

  static StreetTile parse(
    int ix,
    int iz,
    String stJson, {
    Uint8List? blBytes,
    List<TownInfo> towns = const [],
    double? highwayStation,
  }) {
    final x0 = ix * 1024.0, z0 = iz * 1024.0;
    final map = jsonDecode(stJson) as Map<String, dynamic>;

    List<V3> readPoly(List<dynamic> p) {
      final out = <V3>[];
      for (var i = 0; i + 1 < p.length; i += 2) {
        out.add(
          V3(
            x0 + (p[i] as num).toDouble(),
            0,
            z0 + (p[i + 1] as num).toDouble(),
          ),
        );
      }
      return out;
    }

    final rawStreets = (map['streets'] as List<dynamic>?) ?? const [];
    final streets = <TownStreet>[];
    for (var i = 0; i < rawStreets.length; i++) {
      final s = rawStreets[i] as Map<String, dynamic>;
      final l = (s['l'] as List<dynamic>?) ?? const [1, 1];
      final park = (s['park'] as List<dynamic>?) ?? const [0, 0];
      final walk = (s['walk'] as List<dynamic>?) ?? const [0, 0];
      final pts = readPoly((s['p'] as List<dynamic>?) ?? const []);
      if (pts.length < 2) continue;
      streets.add(
        TownStreet(
          index: i,
          name: (s['n'] as String?) ?? '',
          roadClass: (s['c'] as num?)?.toInt() ?? 2,
          width: (s['w'] as num?)?.toDouble() ?? 7.0,
          lanesFwd: l.isNotEmpty ? (l[0] as num).toInt() : 1,
          lanesBack: l.length > 1 ? (l[1] as num).toInt() : 0,
          oneWay: ((s['one'] as num?)?.toInt() ?? 0) != 0,
          parkLeft: park.isNotEmpty && ((park[0] as num).toInt() != 0),
          parkRight: park.length > 1 && ((park[1] as num).toInt() != 0),
          walkLeft: walk.isNotEmpty ? (walk[0] as num).toDouble() : 0.0,
          walkRight: walk.length > 1 ? (walk[1] as num).toDouble() : 0.0,
          median: MedianKind.fromCode((s['med'] as num?)?.toInt() ?? 0),
          tram: ((s['tram'] as num?)?.toInt() ?? 0) != 0,
          grade: (s['grade'] as num?)?.toInt() ?? 1,
          isHighway: ((s['hw'] as num?)?.toInt() ?? 0) != 0,
          points: pts,
        ),
      );
    }

    final rawNodes = (map['nodes'] as List<dynamic>?) ?? const [];
    final nodes = <StreetNode>[
      for (final raw in rawNodes)
        if (raw is Map<String, dynamic>)
          StreetNode(
            kind: (raw['k'] as String?) ?? 'cross',
            x: x0 + (raw['x'] as num).toDouble(),
            z: z0 + (raw['z'] as num).toDouble(),
            streetIndices: [
              for (final idx in (raw['st'] as List<dynamic>?) ?? const [])
                (idx as num).toInt(),
            ],
            hasSignal: ((raw['sig'] as num?)?.toInt() ?? 0) != 0,
            zebraMask: (raw['zebra'] as num?)?.toInt() ?? 0,
            hasStop: ((raw['stop'] as num?)?.toInt() ?? 0) != 0,
          ),
    ];

    final rawThings = (map['things'] as List<dynamic>?) ?? const [];
    final things = <StreetThing>[
      for (final raw in rawThings)
        if (raw is Map<String, dynamic>)
          StreetThing(
            kind: (raw['k'] as String?) ?? '',
            x: x0 + (raw['x'] as num).toDouble(),
            z: z0 + (raw['z'] as num).toDouble(),
            heading: (raw['h'] as num?)?.toDouble() ?? 0,
            text: (raw['t'] as String?) ?? '',
          ),
    ];

    final rawFences = (map['fences'] as List<dynamic>?) ?? const [];
    final fences = <StreetFence>[
      for (final raw in rawFences)
        if (raw is Map<String, dynamic>)
          StreetFence(
            kind: (raw['k'] as String?) ?? 'wood',
            height: (raw['h'] as num?)?.toDouble() ?? 1.2,
            points: readPoly((raw['p'] as List<dynamic>?) ?? const []),
          ),
    ];

    final buildings = blBytes == null
        ? const <StreetBuilding>[]
        : StreetBuilding.unpack(blBytes, x0, z0);

    TownInfo? town;
    if (towns.isNotEmpty) {
      if (buildings.isNotEmpty) {
        final counts = <int, int>{};
        for (final b in buildings) {
          counts[b.townId] = (counts[b.townId] ?? 0) + 1;
        }
        final topId = counts.entries
            .reduce((a, b) => a.value >= b.value ? a : b)
            .key;
        for (final t in towns) {
          if (t.id == topId) {
            town = t;
            break;
          }
        }
      }
      if (town == null && highwayStation != null) {
        for (final t in towns) {
          if (highwayStation >= t.s0 - 200 && highwayStation <= t.s1 + 200) {
            town = t;
            break;
          }
        }
      }
    }

    return StreetTile(
      ix: ix,
      iz: iz,
      streets: streets,
      nodes: nodes,
      things: things,
      fences: fences,
      buildings: buildings,
      town: town,
    );
  }
}
