import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/contracts.dart';
import 'journey.dart';

/// Pure-Dart atlas data, coastal stretches, two-way navigation, arrivals,
/// skip-to-next-place logic, and 3-slot trip persistence with legacy migration.

class TripPlace {
  const TripPlace({
    required this.name,
    required this.s,
    this.description = '',
    this.x = 0,
    this.z = 0,
    this.stretch = 0,
    this.icon = 0,
    this.priority = 2,
    this.slug = '',
  });

  final String name, description, slug;
  final double s, x, z;
  final int stretch, icon, priority;

  /// Seen across the water from the road, with no way to drive there.
  bool get view => const {'Alcatraz', 'Angel Island'}.contains(name);

  String get assetPath => slug.isEmpty ? '' : 'assets/atlas/places/$slug.jpg';

  static String slugify(String name) => name
      .toLowerCase()
      .replaceAll('’', '')
      .replaceAll("'", '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
}

class AtlasSideRoad {
  const AtlasSideRoad(this.widthClass, this.points);

  /// 0 local/alley .. 4 highway.
  final int widthClass;

  /// Interleaved world (x, z) metres.
  final Float32List points;
}

class AtlasIntersection {
  const AtlasIntersection({
    required this.s,
    required this.x,
    required this.z,
    required this.side,
    required this.widthClass,
    required this.name,
  });

  final double s, x, z;

  /// -1 left (east southbound), +1 right (west southbound).
  final int side, widthClass;
  final String name;
}

enum StructureKind { bridge, archBridge, tunnel }

class AtlasStructure {
  const AtlasStructure({
    required this.s0,
    required this.s1,
    required this.x,
    required this.z,
    required this.kind,
    required this.name,
  });

  final double s0, s1, x, z;
  final StructureKind kind;
  final String name;
  double get midS => (s0 + s1) * 0.5;
}

class AtlasTown {
  const AtlasTown({
    required this.s0,
    required this.s1,
    required this.x,
    required this.z,
    required this.name,
  });

  final double s0, s1, x, z;
  final String name;
  bool contains(double s) => s >= s0 && s <= s1;
}

class AtlasLandmark {
  const AtlasLandmark({
    required this.s,
    required this.x,
    required this.z,
    required this.icon,
    required this.stretch,
    required this.name,
  });

  final double s, x, z;
  final int icon, stretch;
  final String name;
}

/// Decoded vector atlas from `assets/atlas/atlas.bin` (`ATL1`).
class AtlasData {
  AtlasData({
    required this.minX,
    required this.minZ,
    required this.maxX,
    required this.maxZ,
    required this.coastCoarse,
    required this.coastFine,
    required this.islandsCoarse,
    required this.islandsFine,
    required this.creeks,
    required this.highwayCoarse,
    required this.highwayFine,
    required this.cellSize,
    required this.sideRoadCells,
    required this.intersections,
    required this.structures,
    required this.towns,
    required this.places,
    required this.landmarks,
  });

  final double minX, minZ, maxX, maxZ, cellSize;

  /// Interleaved (x, z) metres.
  final Float32List coastCoarse, coastFine;
  final List<Float32List> islandsCoarse, islandsFine, creeks;

  /// Interleaved (x, z, s) metres.
  final Float32List highwayCoarse, highwayFine;

  final Map<int, List<AtlasSideRoad>> sideRoadCells;
  final List<AtlasIntersection> intersections;
  final List<AtlasStructure> structures;
  final List<AtlasTown> towns;
  final List<TripPlace> places;
  final List<AtlasLandmark> landmarks;

  static int cellKey(int cx, int cz) => (cx << 16) ^ (cz & 0xffff);

  double get routeLength =>
      highwayFine.length >= 3 ? highwayFine[highwayFine.length - 1] : 0;

  /// World (x, z, heading) along Highway 1 at station [s] metres.
  ({double x, double z, double heading}) worldAtS(double s) {
    final h = highwayFine;
    final n = h.length ~/ 3;
    if (n == 0) return (x: 0, z: 0, heading: math.pi);
    if (n == 1) return (x: h[0], z: h[1], heading: math.pi);
    var lo = 0, hi = n - 1;
    while (lo + 1 < hi) {
      final mid = (lo + hi) >> 1;
      if (h[mid * 3 + 2] <= s) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final i0 = lo * 3, i1 = hi * 3;
    final s0 = h[i0 + 2], s1 = h[i1 + 2];
    final t = s1 > s0 ? ((s - s0) / (s1 - s0)).clamp(0.0, 1.0) : 0.0;
    final x = h[i0] + (h[i1] - h[i0]) * t;
    final z = h[i0 + 1] + (h[i1 + 1] - h[i0 + 1]) * t;
    final dx = h[i1] - h[i0], dz = h[i1 + 1] - h[i0 + 1];
    final heading = math.atan2(dx, -dz);
    return (x: x, z: z, heading: heading);
  }

  /// Side roads intersecting the given world-space bounding box.
  Iterable<AtlasSideRoad> sideRoadsInBox(
    double x0,
    double z0,
    double x1,
    double z1,
  ) sync* {
    if (cellSize <= 0) return;
    final cx0 = (x0 / cellSize).floor();
    final cx1 = (x1 / cellSize).floor();
    final cz0 = (z0 / cellSize).floor();
    final cz1 = (z1 / cellSize).floor();
    for (var cx = cx0; cx <= cx1; cx++) {
      for (var cz = cz0; cz <= cz1; cz++) {
        final list = sideRoadCells[cellKey(cx, cz)];
        if (list != null) yield* list;
      }
    }
  }

  TripPlace? placeNamed(String name) {
    final low = name.toLowerCase();
    for (final p in places) {
      if (p.name.toLowerCase() == low) return p;
    }
    for (final p in places) {
      if (p.name.toLowerCase().contains(low)) return p;
    }
    return null;
  }

  factory AtlasData.parse(Uint8List bytes) {
    final bd = ByteData.sublistView(bytes);
    var o = 0;

    if (bytes.length < 20 ||
        bytes[0] != 0x41 ||
        bytes[1] != 0x54 ||
        bytes[2] != 0x4C ||
        bytes[3] != 0x31) {
      throw const FormatException('Invalid atlas header (expected ATL1)');
    }
    o = 4;

    double f32() {
      final v = bd.getFloat32(o, Endian.little);
      o += 4;
      return v;
    }

    int u8() => bytes[o++];
    int i8() {
      final v = bd.getInt8(o);
      o += 1;
      return v;
    }

    int u16() {
      final v = bd.getUint16(o, Endian.little);
      o += 2;
      return v;
    }

    int i16() {
      final v = bd.getInt16(o, Endian.little);
      o += 2;
      return v;
    }

    int u32() {
      final v = bd.getUint32(o, Endian.little);
      o += 4;
      return v;
    }

    String str() {
      final len = u16();
      final s = utf8.decode(bytes.sublist(o, o + len));
      o += len;
      return s;
    }

    Float32List poly2() {
      final n = u32();
      final out = Float32List(n * 2);
      for (var i = 0; i < out.length; i++) {
        out[i] = f32();
      }
      return out;
    }

    Float32List poly3() {
      final n = u32();
      final out = Float32List(n * 3);
      for (var i = 0; i < out.length; i++) {
        out[i] = f32();
      }
      return out;
    }

    final minX = f32(), minZ = f32(), maxX = f32(), maxZ = f32();
    final coastCoarse = poly2();
    final coastFine = poly2();

    final icCount = u16();
    final islandsCoarse = [for (var i = 0; i < icCount; i++) poly2()];
    final ifCount = u16();
    final islandsFine = [for (var i = 0; i < ifCount; i++) poly2()];

    final creekCount = u16();
    final creeks = [for (var i = 0; i < creekCount; i++) poly2()];

    final highwayCoarse = poly3();
    final highwayFine = poly3();

    final cellSize = f32();
    final cellCount = u32();
    final sideRoadCells = <int, List<AtlasSideRoad>>{};
    for (var c = 0; c < cellCount; c++) {
      final cx = i16();
      final cz = i16();
      final ox = cx * cellSize, oz = cz * cellSize;
      final itemCount = u16();
      final list = <AtlasSideRoad>[];
      for (var k = 0; k < itemCount; k++) {
        final wc = u8();
        final nPts = u16();
        final pts = Float32List(nPts * 2);
        for (var j = 0; j < nPts; j++) {
          pts[j * 2] = ox + i16();
          pts[j * 2 + 1] = oz + i16();
        }
        list.add(AtlasSideRoad(wc, pts));
      }
      sideRoadCells[cellKey(cx, cz)] = list;
    }

    final intCount = u16();
    final intersections = <AtlasIntersection>[];
    for (var i = 0; i < intCount; i++) {
      final s = f32(), x = f32(), z = f32();
      final side = i8();
      final wc = u8();
      final name = str();
      intersections.add(
        AtlasIntersection(
          s: s,
          x: x,
          z: z,
          side: side,
          widthClass: wc,
          name: name,
        ),
      );
    }

    final stCount = u16();
    final structures = <AtlasStructure>[];
    for (var i = 0; i < stCount; i++) {
      final s0 = f32(), s1 = f32(), x = f32(), z = f32();
      final k = u8().clamp(0, StructureKind.values.length - 1);
      final name = str();
      structures.add(
        AtlasStructure(
          s0: s0,
          s1: s1,
          x: x,
          z: z,
          kind: StructureKind.values[k],
          name: name,
        ),
      );
    }

    final townCount = u16();
    final towns = <AtlasTown>[];
    for (var i = 0; i < townCount; i++) {
      final s0 = f32(), s1 = f32(), x = f32(), z = f32();
      final name = str();
      towns.add(AtlasTown(s0: s0, s1: s1, x: x, z: z, name: name));
    }

    final placeCount = u16();
    final places = <TripPlace>[];
    for (var i = 0; i < placeCount; i++) {
      final s = f32(), x = f32(), z = f32();
      final stretch = u8();
      final icon = u8();
      final priority = u8();
      final name = str();
      final description = str();
      final slug = str();
      places.add(
        TripPlace(
          name: name,
          s: s,
          x: x,
          z: z,
          stretch: stretch,
          icon: icon,
          priority: priority,
          description: description,
          slug: slug,
        ),
      );
    }

    final lmCount = u16();
    final landmarks = <AtlasLandmark>[];
    for (var i = 0; i < lmCount; i++) {
      final s = f32(), x = f32(), z = f32();
      final icon = u8();
      final stretch = u8();
      final name = str();
      landmarks.add(
        AtlasLandmark(
          s: s,
          x: x,
          z: z,
          icon: icon,
          stretch: stretch,
          name: name,
        ),
      );
    }

    return AtlasData(
      minX: minX,
      minZ: minZ,
      maxX: maxX,
      maxZ: maxZ,
      coastCoarse: coastCoarse,
      coastFine: coastFine,
      islandsCoarse: islandsCoarse,
      islandsFine: islandsFine,
      creeks: creeks,
      highwayCoarse: highwayCoarse,
      highwayFine: highwayFine,
      cellSize: cellSize,
      sideRoadCells: sideRoadCells,
      intersections: intersections,
      structures: structures,
      towns: towns,
      places: places,
      landmarks: landmarks,
    );
  }
}

/// The ten coastal stretches from San Francisco to Hearst Castle.
class CoastStretch {
  const CoastStretch(this.index, this.name, this.startS, this.endS);
  final int index;
  final String name;
  final double startS, endS;
}

const stretchNames = [
  'Golden Gate',
  'San Francisco',
  'Pacifica & Devil’s Slide',
  'Half Moon Bay & Pigeon Point',
  'Santa Cruz',
  'Moss Landing & Bay',
  'Monterey & Carmel',
  'Bixby Creek & Point Sur',
  'Big Sur',
  'San Simeon & Hearst Castle',
];

/// Anchors the ten stretches to named places so shifting the Marin start
/// never breaks stretch positions.
List<CoastStretch> computeStretches(
  List<TripPlace> places,
  double totalLength,
) {
  final stations = {for (final p in places) p.name: p.s};
  final cuts = <double>[0];
  for (final name in const [
    'San Francisco',
    'Sharp Park',
    'Pillar Point',
    'Año Nuevo',
    'Watsonville',
    'Marina',
    'Garrapata Creek Bridge',
    'Andrew Molera State Park',
    'Piedras Blancas',
  ]) {
    final at = stations[name] ?? cuts.last;
    cuts.add(at.clamp(cuts.last, totalLength));
  }
  cuts.add(totalLength);
  return [
    for (var i = 0; i < stretchNames.length; i++)
      CoastStretch(i, stretchNames[i], cuts[i], cuts[i + 1]),
  ];
}

enum CueKind {
  straight,
  leftBend,
  rightBend,
  bridge,
  tunnel,
  turnAround,
  arrive,
}

/// Offer to skip a long quiet stretch to the next place.
class SkipOffer {
  const SkipOffer({
    required this.fromName,
    required this.toPlace,
    required this.distanceMetres,
    required this.arriveS,
    required this.goingSouth,
  });

  final String fromName;
  final TripPlace toPlace;
  final double distanceMetres;
  final double arriveS;
  final bool goingSouth;
}

/// Live navigation and orientation state for one driving frame.
class Guidance {
  const Guidance({
    required this.currentPlace,
    required this.currentStretch,
    required this.stretchIndex,
    required this.headingSouth,
    required this.hasRoute,
    required this.isStoryGoal,
    required this.targetName,
    required this.targetS,
    required this.goingSouth,
    required this.remainingMetres,
    required this.etaSeconds,
    required this.wrongWay,
    required this.instruction,
    required this.cueKind,
    this.nextCueName,
    this.nextCueDistance,
    this.skipOffer,
  });

  final String currentPlace;
  final String currentStretch;
  final int stretchIndex;
  final bool headingSouth;
  final bool hasRoute;
  final bool isStoryGoal;
  final String targetName;
  final double targetS;
  final bool goingSouth;
  final double remainingMetres;
  final double etaSeconds;
  final bool wrongWay;
  final String instruction;
  final CueKind cueKind;
  final String? nextCueName;
  final double? nextCueDistance;
  final SkipOffer? skipOffer;

  @override
  bool operator ==(Object other) =>
      other is Guidance &&
      currentPlace == other.currentPlace &&
      currentStretch == other.currentStretch &&
      stretchIndex == other.stretchIndex &&
      headingSouth == other.headingSouth &&
      hasRoute == other.hasRoute &&
      isStoryGoal == other.isStoryGoal &&
      targetName == other.targetName &&
      (targetS - other.targetS).abs() < 1 &&
      goingSouth == other.goingSouth &&
      (remainingMetres / 50).round() == (other.remainingMetres / 50).round() &&
      (etaSeconds / 30).round() == (other.etaSeconds / 30).round() &&
      wrongWay == other.wrongWay &&
      instruction == other.instruction &&
      cueKind == other.cueKind &&
      nextCueName == other.nextCueName &&
      skipOffer?.toPlace.name == other.skipOffer?.toPlace.name;

  @override
  int get hashCode => Object.hash(
    currentPlace,
    targetName,
    hasRoute,
    wrongWay,
    instruction,
    cueKind,
    (remainingMetres / 50).round(),
    skipOffer?.toPlace.name,
  );
}

/// Announced once when entering a town or landmark, like a film title card.
class ArrivalNotice {
  const ArrivalNotice({
    required this.id,
    required this.name,
    required this.description,
    required this.stretchIndex,
    required this.placesFound,
    required this.totalPlaces,
    this.isDestination = false,
    this.scenic,
  });

  /// About a scenic drive instead of a place: how long it is, or nothing once
  /// it is over.
  final String? scenic;
  final int id;
  final String name, description;
  final int stretchIndex, placesFound, totalPlaces;
  final bool isDestination;
}

/// Formats distance for California road signs and atlas labels.
String formatDistance(double metres, {required bool metric}) {
  final d = metres.abs();
  if (d < 1) return metric ? '0 km' : '0 mi';
  if (metric) {
    if (d < 950) {
      final rounded = ((d / 10).round() * 10).clamp(10, 950);
      return '$rounded m';
    }
    final km = d / 1000;
    return km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';
  }
  final miles = d / 1609.344;
  if (miles < 0.2) {
    final ft = ((d / 0.3048) / 50).round() * 50;
    return '${math.max(50, ft)} ft';
  }
  return miles < 10 ? '${miles.toStringAsFixed(1)} mi' : '${miles.round()} mi';
}

/// Formats estimated driving time (e.g. "14 min", "1 hr 12 min").
String formatDuration(double seconds) {
  final mins = (seconds / 60).round();
  if (mins <= 1) return '1 min';
  if (mins < 60) return '$mins min';
  final h = mins ~/ 60;
  final m = mins % 60;
  return m == 0 ? '$h hr' : '$h hr $m min';
}

/// Formats cumulative played time for save slots (e.g. "12 min", "1h 24m").
String formatPlayedTime(double seconds) {
  final totalMin = (seconds / 60).floor();
  if (totalMin < 1) return seconds < 10 ? 'New' : '< 1 min';
  if (totalMin < 60) return '$totalMin min';
  final h = totalMin ~/ 60;
  final m = totalMin % 60;
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}

/// Computes guidance, two-way routing, arrival discovery, and skip offers.
class TripNavigator {
  TripNavigator({
    required this.places,
    this.atlas,
    this.road,
    double? routeLength,
  }) : length =
           road?.length ?? routeLength ?? atlas?.routeLength ?? places.last.s;

  final List<TripPlace> places;
  final AtlasData? atlas;
  final RoadModel? road;
  final double length;
  late final stretches = computeStretches(places, length);
  late final pigeon = places.where((p) => p.name == 'Pigeon Point').firstOrNull;
  late final carmel = places
      .where((p) => p.name == 'Carmel-by-the-Sea')
      .firstOrNull;

  /// Stop at a chosen destination inside the gap, never jump over it.
  TripPlace? crossing(double at, bool south, TripPlace? goal) {
    final northEnd = pigeon;
    final southEnd = carmel;
    if (northEnd == null ||
        southEnd == null ||
        at < northEnd.s - 260 ||
        at > southEnd.s + 260) {
      return null;
    }
    final end = south ? southEnd : northEnd;
    if (goal != null && (goal.s - at).abs() < (end.s - at).abs()) return goal;
    return end;
  }

  bool preferMap(double from, double to) {
    final a = pigeon, b = carmel;
    if (a == null || b == null) return false;
    // Include drivers who stopped overnight partway across the bay.
    final start = math.max(math.min(from, to), a.s);
    final end = math.min(math.max(from, to), b.s);
    return start < end &&
        (to >= b.s - 260 || to <= a.s + 260) &&
        estimateSeconds(start, end) >= skipThresholdSeconds;
  }

  TripPlace? destination;
  bool _wrongWay = false;
  double? _lastS;
  final Set<String> _insidePlaces = {};

  /// Distance in metres above which "Skip to the next place" is offered
  /// (~5 minutes of open-road driving at 50 mph / 22.3 m/s ≈ 6,500 m).
  static const double skipThresholdSeconds = 270;

  /// Estimate driving time between [fromS] and [toS] using road limits when
  /// loaded, or coastal average speed (22 m/s ≈ 49 mph) otherwise.
  double estimateSeconds(double fromS, double toS) {
    final dist = (toS - fromS).abs();
    if (dist < 1) return 0;
    final r = road;
    if (r == null) return dist / 22.0;
    final lo = math.min(fromS, toS).clamp(0.0, r.length);
    final hi = math.max(fromS, toS).clamp(0.0, r.length);
    final steps = math.min(60, math.max(1, (dist / 1200).ceil()));
    final ds = (hi - lo) / steps;
    var seconds = 0.0;
    for (var i = 0; i < steps; i++) {
      final mid = lo + (i + 0.5) * ds;
      final limit = r.at(mid).speedLimit;
      // Realistic cruise is ~92% of posted speed limit, clamped sensibly.
      final v = (limit > 5 ? limit * 0.92 : 21.0).clamp(11.0, 29.0);
      seconds += ds / v;
    }
    return seconds;
  }

  /// Heading of Highway 1 southbound at [s].
  double roadHeadingAt(double s) {
    final r = road;
    if (r != null) return r.at(s.clamp(0.0, r.length)).heading;
    final a = atlas;
    if (a != null) return a.worldAtS(s).heading;
    return math.pi;
  }

  CoastStretch stretchAt(double s) {
    for (final st in stretches) {
      if (s < st.endS) return st;
    }
    return stretches.last;
  }

  /// Reset per-drive tracking after a jump or trip switch.
  void resetPass(double s) {
    _lastS = s;
    _wrongWay = false;
    _insidePlaces.clear();
    // Mark whatever place we spawned directly inside as already entered so
    // starting a drive doesn't fire a duplicate arrival banner if undesired.
    for (final p in places) {
      if ((p.s - s).abs() < 260) _insidePlaces.add(p.name);
    }
  }

  /// Evaluates current guidance and checks for newly entered towns/landmarks
  /// or destination arrival.
  ({Guidance guidance, TripPlace? enteredPlace, bool arrivedAtDestination})
  evaluate({
    required double s,
    required double carHeading,
    RoadPart? activeLeg,
    bool trackArrivals = true,
    bool metric = false,
  }) {
    final clampedS = s.clamp(0.0, length).toDouble();
    final roadHdg = roadHeadingAt(clampedS);
    // Dot product between car's forward direction and Highway 1 southbound.
    final southDot = math.cos(carHeading - roadHdg);
    final headingSouth = southDot >= 0;

    // 1. Determine current place ("Where is this?").
    final stretch = stretchAt(clampedS);
    String currentPlace = stretch.name;
    final a = atlas;
    AtlasTown? inTown;
    if (a != null) {
      for (final t in a.towns) {
        if (t.contains(clampedS)) {
          inTown = t;
          break;
        }
      }
    }
    TripPlace? nearest;
    var nearestDist = double.infinity;
    for (final p in places) {
      final d = (p.s - clampedS).abs();
      if (d < nearestDist) {
        nearestDist = d;
        nearest = p;
      }
    }
    if (inTown != null) {
      currentPlace = inTown.name;
    } else if (nearest != null && nearestDist <= 1400) {
      currentPlace = nearest.name;
    } else if (nearest != null) {
      currentPlace = 'Near ${nearest.name}';
    }

    // 2. Determine active target (Story leg goal OR chosen destination OR next place ahead).
    final bool isStoryGoal = activeLeg != null;
    // On a scenic drive nobody minds a driver who goes back for another look.
    final stroll = activeLeg != null && activeLeg is! Leg;
    TripPlace? storyTarget;
    if (activeLeg != null) {
      TripPlace? closest;
      var bestD = double.infinity;
      for (final p in places) {
        final d = (p.s - activeLeg.end).abs();
        if (d < bestD) {
          bestD = d;
          closest = p;
        }
      }
      storyTarget = TripPlace(
        name: stroll
            ? 'End of the drive'
            : closest != null && bestD < 8000
            ? closest.name
            : activeLeg.title,
        s: activeLeg.end,
        description: activeLeg.brief,
      );
    }
    final TripPlace? routeTarget = isStoryGoal ? storyTarget : destination;
    final bool hasRoute = routeTarget != null;

    TripPlace nextAhead(bool south) {
      if (south) {
        for (final p in places) {
          if (p.s > clampedS + 300) return p;
        }
        return places.last;
      } else {
        for (var i = places.length - 1; i >= 0; i--) {
          if (places[i].s < clampedS - 300) return places[i];
        }
        return places.first;
      }
    }

    final TripPlace target = routeTarget ?? nextAhead(headingSouth);
    final double delta = target.s - clampedS;
    final bool goingSouth = hasRoute ? delta >= 0 : headingSouth;
    final double remaining = delta.abs();
    final double eta = estimateSeconds(clampedS, target.s);

    // 3. Wrong-way detection with hysteresis (works southbound & northbound!).
    if (hasRoute && !stroll && remaining > 120) {
      final targetDot = goingSouth ? southDot : -southDot;
      if (!_wrongWay && targetDot < -0.35) {
        _wrongWay = true;
      } else if (_wrongWay && targetDot > -0.08) {
        _wrongWay = false;
      }
    } else {
      _wrongWay = false;
    }

    // 4. Arrival check for destination & town/landmark discovery.
    var arrivedAtDestination = false;
    if (!isStoryGoal && destination != null) {
      final prev = _lastS;
      final crossed =
          prev != null &&
          ((prev < destination!.s && clampedS >= destination!.s) ||
              (prev > destination!.s && clampedS <= destination!.s));
      if (remaining <= 220 || crossed) {
        arrivedAtDestination = true;
      }
    }

    TripPlace? enteredPlace;
    if (trackArrivals) {
      for (final p in places) {
        final dist = (p.s - clampedS).abs();
        if (dist <= 260) {
          if (_insidePlaces.add(p.name)) {
            enteredPlace ??= p;
          }
        } else if (dist > 900) {
          _insidePlaces.remove(p.name);
        }
      }
      if (arrivedAtDestination && destination != null) {
        enteredPlace = destination;
        _insidePlaces.add(destination!.name);
      }
      _lastS = clampedS;
    }

    // The playable road never leaves Highway 1. A side road is a map
    // feature, never a turn instruction.
    String instruction = goingSouth ? 'Highway 1 South' : 'Highway 1 North';
    var cueKind = CueKind.straight;
    String? nextCueName;
    double? nextCueDist;

    if (_wrongWay) {
      instruction = 'Turn around when it is safe';
      cueKind = CueKind.turnAround;
    } else if (hasRoute && remaining <= 320) {
      instruction = 'Arriving at ${target.name}';
      cueKind = CueKind.arrive;
    } else {
      // Announce an upcoming bridge or tunnel.
      final dir = goingSouth ? 1.0 : -1.0;
      double bestDist = double.infinity;

      if (a != null) {
        for (final st in a.structures) {
          final entryS = goingSouth ? st.s0 : st.s1;
          final ahead = (entryS - clampedS) * dir;
          if (ahead > 40 && ahead < 1100 && ahead < bestDist) {
            bestDist = ahead;
            nextCueName = st.name;
            nextCueDist = ahead;
            cueKind = st.kind == StructureKind.tunnel
                ? CueKind.tunnel
                : CueKind.bridge;
            instruction =
                '${st.name}  ·  ${formatDistance(ahead, metric: metric)}';
          }
        }
      }

      // Check road curvature ahead for sharp bends if no closer named feature.
      final r = road;
      if (r != null && bestDist > 420) {
        var maxCurv = 0.0;
        var bendDist = 0.0;
        for (var d = 60.0; d <= 380.0; d += 30.0) {
          final sampleS = (clampedS + d * dir).clamp(0.0, r.length);
          // Positive curvature bends right southbound; flip sign northbound.
          final c = r.at(sampleS).curvature * dir;
          if (c.abs() > maxCurv.abs()) {
            maxCurv = c;
            bendDist = d;
          }
        }
        // A single noisy sample is not a turn. Integrate over the
        // surrounding 48 metres and require at least 35 degrees of bend.
        var turn = 0.0;
        if (maxCurv.abs() >= 0.015) {
          for (var offset = -22; offset <= 22; offset += 4) {
            final at = clampedS + (bendDist + offset) * dir;
            if (at >= 0 && at <= r.length) turn += r.at(at).curvature * dir * 4;
          }
        }
        if (turn.abs() >= 35 * math.pi / 180) {
          final right = turn > 0;
          cueKind = right ? CueKind.rightBend : CueKind.leftBend;
          final sharp = maxCurv.abs() >= 0.018 ? 'Sharp ' : '';
          instruction =
              '$sharp${right ? 'Right' : 'Left'} bend  ·  ${formatDistance(bendDist, metric: metric)}';
          nextCueDist = bendDist;
        }
      }
    }

    // 6. Shorter days: offer "Skip to the next place" when nothing lies within ~5 min.
    SkipOffer? skipOffer;
    if (!isStoryGoal && !_wrongWay) {
      final next = nextAhead(goingSouth);
      final skipTarget =
          crossing(clampedS, goingSouth, routeTarget) ??
          (hasRoute && remaining < (next.s - clampedS).abs() ? target : next);
      final skipDist = (skipTarget.s - clampedS).abs();
      final skipEta = estimateSeconds(clampedS, skipTarget.s);
      if (skipDist > 1200 && skipEta >= skipThresholdSeconds) {
        final arriveOffset = goingSouth ? -360.0 : 360.0;
        final arriveS = (skipTarget.s + arriveOffset)
            .clamp(16.0, math.max(16.0, length - 140.0))
            .toDouble();
        // Only offer if skipping actually advances meaningfully.
        if ((arriveS - clampedS).abs() > 800) {
          skipOffer = SkipOffer(
            fromName: currentPlace,
            toPlace: skipTarget,
            distanceMetres: skipDist,
            arriveS: arriveS,
            goingSouth: goingSouth,
          );
        }
      }
    }

    return (
      guidance: Guidance(
        currentPlace: currentPlace,
        currentStretch: stretch.name,
        stretchIndex: stretch.index,
        headingSouth: headingSouth,
        hasRoute: hasRoute,
        isStoryGoal: isStoryGoal,
        targetName: target.name,
        targetS: target.s,
        goingSouth: goingSouth,
        remainingMetres: remaining,
        etaSeconds: eta,
        wrongWay: _wrongWay,
        instruction: instruction,
        cueKind: cueKind,
        nextCueName: nextCueName,
        nextCueDistance: nextCueDist,
        skipOffer: skipOffer,
      ),
      enteredPlace: enteredPlace,
      arrivedAtDestination: arrivedAtDestination,
    );
  }
}

/// One of the three saved trips shown on the start menu and trips manager.
class SavedTrip {
  SavedTrip({
    required this.slot,
    required this.s,
    required this.place,
    this.timePlayed = 0,
    this.milesDriven = 0,
    Set<String>? visited,
    this.destination,
    List<double?>? storyTimes,
    this.secret = false,
    this.colour = 'red',
    this.damage = '[]',
    this.damageTotal = 0,
    this.picture,
    DateTime? savedAt,
  }) : visited = Set<String>.from(visited ?? const {}),
       storyTimes = List<double?>.generate(
         storyChapterCount,
         (i) =>
             storyTimes != null && i < storyTimes.length ? storyTimes[i] : null,
       ),
       savedAt = savedAt ?? DateTime.now();

  final int slot;
  final double s;
  final String place;
  final double timePlayed;

  /// Cumulative metres driven on this trip.
  final double milesDriven;
  final Set<String> visited;
  final String? destination;
  final List<double?> storyTimes;
  final bool secret;
  final String colour;
  final String damage;
  final double damageTotal;

  /// Optional base64 JPEG data URL captured from the live view.
  final String? picture;
  final DateTime savedAt;

  int get stamps => storyTimes.whereType<double>().length;

  /// 1-based current story chapter (1..10).
  int get storyChapter {
    final first = storyTimes.indexOf(null);
    return first < 0 ? storyChapterCount : first + 1;
  }

  String get damageSummary {
    if (damageTotal <= 0.01) return 'No damage';
    if (damageTotal < 0.25) return 'Light damage';
    if (damageTotal < 0.65) return 'Moderate damage';
    if (damageTotal < 0.99) return 'Heavy damage';
    return 'Wrecked';
  }

  SavedTrip copyWith({
    int? slot,
    double? s,
    String? place,
    double? timePlayed,
    double? milesDriven,
    Set<String>? visited,
    String? destination,
    bool clearDestination = false,
    List<double?>? storyTimes,
    bool? secret,
    String? colour,
    String? damage,
    double? damageTotal,
    String? picture,
    DateTime? savedAt,
  }) => SavedTrip(
    slot: slot ?? this.slot,
    s: s ?? this.s,
    place: place ?? this.place,
    timePlayed: timePlayed ?? this.timePlayed,
    milesDriven: milesDriven ?? this.milesDriven,
    visited: visited ?? this.visited,
    destination: clearDestination ? null : (destination ?? this.destination),
    storyTimes: storyTimes ?? this.storyTimes,
    secret: secret ?? this.secret,
    colour: colour ?? this.colour,
    damage: damage ?? this.damage,
    damageTotal: damageTotal ?? this.damageTotal,
    picture: picture ?? this.picture,
    savedAt: savedAt ?? this.savedAt,
  );

  Map<String, dynamic> toJson() => {
    'v': 2,
    'origin': 'gate',
    'slot': slot,
    's': s,
    'place': place,
    'timePlayed': timePlayed,
    'milesDriven': milesDriven,
    'visited': visited.toList()..sort(),
    if (destination != null) 'destination': destination,
    'storyTimes': storyTimes,
    'secret': secret,
    'colour': colour,
    'damage': damage,
    'damageTotal': damageTotal,
    if (picture != null) 'picture': picture,
    'savedAt': savedAt.toUtc().toIso8601String(),
  };

  /// v1 measured from Lake Street. The origin travels with each v2 record,
  /// so importing or retrying a partially migrated collection is idempotent.
  static SavedTrip? fromJson(
    Map<String, dynamic> map, {
    required int fallbackSlot,
    required double maxLength,
    double lakeStreet = 0,
    String Function(double s)? placeForS,
  }) {
    double? cleanDouble(Object? raw, {double min = 0, double max = 1e9}) {
      final v = raw is num
          ? raw.toDouble()
          : raw is String
          ? double.tryParse(raw)
          : null;
      if (v == null || !v.isFinite || v < min || v > max) return null;
      return v;
    }

    if (map['v'] != null && map['v'] != 1 && map['v'] != 2) return null;
    final gate =
        map['v'] == 2 ||
        map['origin'] == 'gate' ||
        map['position.gate'] != null;
    final rawS = map['position.gate'] ?? map['s'] ?? map['position'];
    final station = cleanDouble(rawS, max: maxLength);
    final parsedS = station == null ? null : station + (gate ? 0 : lakeStreet);
    if (rawS != null && (parsedS == null || parsedS > maxLength)) return null;

    // Parse story times from either 'storyTimes' list or legacy 'leg.1'..'leg.10'.
    final times = List<double?>.filled(storyChapterCount, null);
    final rawTimes = map['storyTimes'];
    if (rawTimes is List) {
      for (var i = 0; i < storyChapterCount && i < rawTimes.length; i++) {
        times[i] = cleanDouble(rawTimes[i], min: 0.001, max: 1e8);
      }
    } else {
      for (var i = 0; i < storyChapterCount; i++) {
        times[i] = cleanDouble(map['leg.${i + 1}'], min: 0.001, max: 1e8);
      }
    }

    final secret = map['secret'] == true || map['secret'] == '221B';
    final hasAnyData = parsedS != null || times.any((t) => t != null) || secret;
    if (!hasAnyData) return null;

    final s = parsedS ?? 0.0;
    final visited = <String>{};
    if (map['visited'] is List) {
      for (final v in map['visited'] as List) {
        if (v is String && v.trim().isNotEmpty) visited.add(v.trim());
      }
    }
    final placeName =
        (map['place'] is String && (map['place'] as String).trim().isNotEmpty)
        ? (map['place'] as String).trim()
        : (placeForS?.call(s) ?? 'San Francisco');

    final colour = map['colour'] is String ? map['colour'] as String : 'red';
    final damage = map['damage'] is String
        ? map['damage'] as String
        : (map['bodywork'] is String ? map['bodywork'] as String : '[]');
    final damageTotal =
        cleanDouble(map['damageTotal'], min: 0, max: 1) ??
        _estimateDamageFromJson(damage);
    final picture =
        map['picture'] is String &&
            (map['picture'] as String).startsWith('data:image/')
        ? map['picture'] as String
        : null;
    final savedAt = map['savedAt'] is String
        ? DateTime.tryParse(map['savedAt'] as String) ?? DateTime.now()
        : DateTime.now();

    return SavedTrip(
      slot: fallbackSlot,
      s: s,
      place: placeName,
      timePlayed: cleanDouble(map['timePlayed'], min: 0, max: 1e8) ?? 0,
      milesDriven: cleanDouble(map['milesDriven'], min: 0, max: 1e9) ?? 0,
      visited: visited,
      destination: map['destination'] is String
          ? map['destination'] as String
          : null,
      storyTimes: times,
      secret: secret,
      colour: colour,
      damage: damage,
      damageTotal: damageTotal,
      picture: picture,
      savedAt: savedAt,
    );
  }

  static double _estimateDamageFromJson(String jsonText) {
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is List && decoded.isNotEmpty) {
        return (decoded.length * 0.14).clamp(0.08, 1.0);
      }
    } catch (_) {}
    return 0;
  }
}

/// Abstract key-value store reader/writer used by [TripSaveStore].
typedef ReadStore = String? Function(String key);
typedef WriteStore = void Function(String key, String value);

/// Manages the 3 trip save slots, legacy migration, and JSON export/import.
class TripSaveStore {
  TripSaveStore(
    this._read,
    this._write, {
    required this.maxLength,
    this.lakeStreet,
    this.placeForS,
  });

  static const int slotCount = 3;
  final ReadStore _read;
  final WriteStore _write;
  final double maxLength;
  // Null only for previews, before the driving route is loaded.
  final double? lakeStreet;
  SavedTrip? _pendingLegacy;
  final Set<int> _unreadable = {};
  final String Function(double s)? placeForS;

  bool storageError = false;

  /// Probes whether storage works on this browser/device.
  bool probe() {
    try {
      const key = '_probe';
      _write(key, '1');
      if (_read(key) != '1') {
        storageError = true;
        return false;
      }
      return true;
    } catch (_) {
      storageError = true;
      return false;
    }
  }

  String? _safeRead(String key) {
    try {
      return _read(key);
    } catch (_) {
      storageError = true;
      return null;
    }
  }

  bool _safeWrite(String key, String value) {
    try {
      _write(key, value);
      if (_read(key) == value) return true;
      storageError = true;
      return false;
    } catch (_) {
      storageError = true;
      return false;
    }
  }

  /// Each slot is one atomic storage write, including its origin. Keep
  /// reading independent slots even when the browser rejects a conversion.
  ({List<SavedTrip?> slots, int activeSlot}) loadAll() {
    final slots = List<SavedTrip?>.filled(slotCount, null);
    var hasSlots = false;
    for (var i = 0; i < slotCount; i++) {
      final key = 'save.${i + 1}';
      final String? raw;
      try {
        raw = _read(key);
      } catch (_) {
        storageError = true;
        _unreadable.add(i);
        continue;
      }
      if (raw == null) continue;
      hasSlots = true; // An empty value is an explicit deletion.
      if (raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final parsed = SavedTrip.fromJson(
          decoded,
          fallbackSlot: i,
          maxLength: maxLength,
          lakeStreet: lakeStreet ?? 0,
          placeForS: placeForS,
        );
        if (parsed == null) throw const FormatException();
        slots[i] = parsed;
        if (lakeStreet != null && decoded['v'] != 2) {
          _safeWrite(key, jsonEncode({...decoded, ...parsed.toJson()}));
        }
      } catch (_) {
        storageError = true;
        _unreadable.add(i);
      }
    }
    // A slot's mirror is never an extra trip, even if slot one is empty.
    if (!hasSlots && !storageError) {
      final legacy = _readLegacy();
      slots[0] = legacy;
      if (legacy != null && !storageError) {
        _pendingLegacy = legacy;
        if (lakeStreet != null && _persistLegacy()) {
          _safeWrite('position.gate', '${legacy.s}');
        }
      }
    }

    final savedActive = int.tryParse(_safeRead('activeSlot') ?? '');
    var active =
        (savedActive != null && savedActive >= 0 && savedActive < slotCount)
        ? savedActive
        : 0;
    if (slots[active] == null) {
      final latest = mostRecentSlot(slots);
      if (latest != null) active = latest;
    }
    return (slots: slots, activeSlot: active);
  }

  SavedTrip? _readLegacy() {
    final map = <String, dynamic>{};
    final gate = _safeRead('position.gate');
    if (gate != null) {
      map['position.gate'] = gate;
    } else {
      final pos = _safeRead('position');
      if (pos != null) map['position'] = pos;
    }
    for (var i = 1; i <= storyChapterCount; i++) {
      final v = _safeRead('leg.$i');
      if (v != null) map['leg.$i'] = v;
    }
    final sec = _safeRead('secret');
    if (sec != null) map['secret'] = sec;
    final col = _safeRead('colour');
    if (col != null) map['colour'] = col;
    final body = _safeRead('bodywork');
    if (body != null) map['bodywork'] = body;
    return SavedTrip.fromJson(
      map,
      fallbackSlot: 0,
      maxLength: maxLength,
      lakeStreet: lakeStreet ?? 0,
      placeForS: placeForS,
    );
  }

  /// Most recently saved occupied slot index, or null if none.
  static int? mostRecentSlot(List<SavedTrip?> slots) {
    int? best;
    DateTime? latest;
    for (var i = 0; i < slots.length; i++) {
      final s = slots[i];
      if (s == null) continue;
      if (latest == null || s.savedAt.isAfter(latest)) {
        latest = s.savedAt;
        best = i;
      }
    }
    return best;
  }

  bool _persistLegacy() {
    final legacy = _pendingLegacy;
    if (legacy == null) return true;
    if (!_safeWrite('save.1', jsonEncode(legacy.toJson()))) return false;
    _pendingLegacy = null;
    return true;
  }

  bool saveTrip(SavedTrip trip, {bool mirrorLegacy = true}) {
    if (_unreadable.contains(trip.slot)) return false;
    if (trip.slot != 0 && !_persistLegacy()) return false;
    final ok = _safeWrite('save.${trip.slot + 1}', jsonEncode(trip.toJson()));
    if (ok) {
      _pendingLegacy = null;
      if (mirrorLegacy) {
        setActiveSlot(trip.slot);
        _safeWrite(
          lakeStreet == null ? 'position' : 'position.gate',
          '${trip.s}',
        );
        _safeWrite('bodywork', trip.damage);
        if (trip.secret) _safeWrite('secret', '221B');
        for (var i = 0; i < trip.storyTimes.length; i++) {
          final t = trip.storyTimes[i];
          if (t != null) _safeWrite('leg.${i + 1}', '$t');
        }
      }
    }
    return ok;
  }

  bool deleteSlot(int slot) {
    if (slot < 0 || slot >= slotCount || _unreadable.contains(slot)) {
      return false;
    }
    if (slot != 0 && !_persistLegacy()) return false;
    if (!_safeWrite('save.${slot + 1}', '')) return false;
    if (slot == 0) _pendingLegacy = null;
    return true;
  }

  void setActiveSlot(int slot) {
    if (slot >= 0 && slot < slotCount) {
      _safeWrite('activeSlot', '$slot');
    }
  }

  /// Export a trip as formatted, human-readable JSON text.
  static String exportTrip(SavedTrip trip) =>
      const JsonEncoder.withIndent('  ')
          .convert({'game': 'Highway 1', ...trip.toJson()});

  /// Parse an imported JSON file into a [SavedTrip] for [targetSlot].
  /// Throws [FormatException] with a plain user-facing message if unreadable.
  SavedTrip importTrip(String jsonText, {required int targetSlot}) {
    final Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (_) {
      throw const FormatException('This file is not a valid Highway 1 save.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('This file is not a valid Highway 1 save.');
    }
    final trip = SavedTrip.fromJson(
      decoded,
      fallbackSlot: targetSlot,
      maxLength: maxLength,
      lakeStreet: lakeStreet ?? 0,
      placeForS: placeForS,
    );
    if (trip == null) {
      throw const FormatException(
        'This file does not contain a Highway 1 trip.',
      );
    }
    return trip;
  }
}
