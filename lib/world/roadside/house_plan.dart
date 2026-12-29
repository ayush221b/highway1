import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/contracts.dart';
import '../../core/features.dart';
import 'placement.dart';

/// Ordinals on disk in BL01.
enum Occupancy {
  house,
  row,
  flats,
  shop,
  mixed,
  office,
  motel,
  fuel,
  market,
  school,
  church,
  barn,
  nursery,
  industrial,
  hospital,
  landmark;

  bool get residence => index <= flats.index;
  bool get shopfront =>
      this == shop || this == mixed || this == market || this == fuel;
  bool get warehouse => this == barn || this == industrial;
}

/// Order of the material tiles in tool/houses/bake.py.
enum Finish {
  plaster,
  lap,
  shake,
  brick,
  batten,
  tile,
  asphalt,
  metal,
  stone,
  glass,
}

enum District {
  sunset(1940, .60, [
    0xd9b99b,
    0xe4dac9,
    0xa8b9c3,
    0xc9b2ad,
    0xc7c9af,
    0xb6c9c4,
    0xe4cea4,
    0xc6c0b8,
  ]),
  richmond(1913, .52, [
    0xa2b0b4,
    0xe0c6aa,
    0xd1c3b9,
    0xb1bcaa,
    0xdacb9e,
    0xb1b9c8,
  ]),
  westlake(1956, .72, [
    0xabb18e,
    0xd7b2a6,
    0x9fbfca,
    0xdcca99,
    0xa3c3b4,
    0xdad8c7,
  ]),
  beach(1962, 1, [0xbccdd1, 0xd8d3c5, 0x8aa5af, 0xa9b8a0, 0xdac5a8, 0xb4c7c1]),
  coastFarm(1934, .64, [
    0xe0cfab,
    0x99584a,
    0xcbbd99,
    0xa5b3ab,
    0xd4ab92,
    0xebe1cb,
  ]),
  cruz(1926, .78, [0xe5af88, 0xe8d5ac, 0x89b5ab, 0x9ab7c8, 0xd9bb89, 0xe3dcd0]),
  valley(1968, .34, [
    0xb9b7a5,
    0xa9ada5,
    0xb9bfc2,
    0xdacfb9,
    0x9a5a46,
    0x899b99,
  ]),
  mission(1928, .72, [
    0xf0e4cc,
    0xe6d4b9,
    0xf2e8da,
    0xdab793,
    0xe3c496,
    0xdfc9b0,
  ]),
  carmel(1924, .8, [
    0x918477,
    0x887764,
    0xada59a,
    0xb0a087,
    0x989b92,
    0xc7b69c,
  ]),
  lodge(1952, .56, [
    0x72503d,
    0x8c6750,
    0x735f4a,
    0x65523f,
    0x785746,
    0x61513e,
  ]),
  sanSimeon(1908, .91, [
    0xeae3d3,
    0x9e4837,
    0xe4dbca,
    0xb86249,
    0xebe7db,
    0xcac2b6,
  ]),
  country(1960, .42, [0xcabca7, 0xc8c6b9, 0xb2b6a3, 0xb9b1a5, 0xe2d4be]);

  const District(this.epoch, this.salt, this.paint);
  final int epoch;
  final double salt;
  final List<int> paint;

  static District find(String town, String style, double z) {
    final key = '$town $style'.toLowerCase();
    bool any(String pattern) => RegExp(pattern).hasMatch(key);
    if (any('richmond|park presidio')) return richmond;
    if (any('daly|westlake|colma')) return westlake;
    if (any('sunset|parkside')) return sunset;
    // Golden Gate Park separates the two street grids. UTM, independent
    // of which end of the bridge the route starts at.
    if (any('san francisco|sf-row')) return z < -180900 ? richmond : sunset;
    if (any('pacifica|montara|moss beach|el granada|miramar')) return beach;
    if (any('half moon|pescadero|san gregorio|davenport')) {
      return coastFarm;
    }
    if (any('santa cruz|capitola|aptos|soquel|seacliff')) return cruz;
    if (any('watsonville|castroville|moss landing|salinas|pajaro')) {
      return valley;
    }
    if (any('carmel|pebble beach')) return carmel;
    if (any('monterey|pacific grove|seaside|marina|adobe')) return mission;
    if (any('big sur|lucia|gorda|ragged point|lodge')) return lodge;
    if (any('san simeon') && (z - 54030).abs() < 205) return sanSimeon;
    if (any('coast-farm')) return coastFarm;
    return country;
  }
}

typedef Locality = ({String name, String style});

Map<int, Locality> houseTowns(Uint8List bytes) {
  final data = jsonDecode(utf8.decode(bytes));
  final rows = data is Map ? data['towns'] ?? [data] : data;
  return {
    for (final t in rows as List)
      t['id'] as int: (
        name: t['name'] as String,
        style: t['style'] as String? ?? '',
      ),
  };
}

/// Ordered starting at the left end of the street edge, positive Y cross
/// product. Coordinates stay in world metres until the mesh is emitted.
class HousePlan {
  HousePlan(
    this.ring,
    this.base,
    this.wall,
    this.rise,
    this.use,
    this.levels,
    this.year,
    this.district,
    this.flags,
    this.roof, {
    this.clearance = 2.4,
  });
  final List<V3> ring;
  final double base, wall, rise, clearance;
  final Occupancy use;
  final int levels, year, flags, roof;
  final District district;
  bool get far => flags & 16 != 0;
  // SF assessor counts living floors. On the interwar avenues a full
  // additional storey below them holds the garage and entrance stair.
  bool get raised =>
      (district == District.sunset || district == District.richmond) &&
      (use == Occupancy.row || use == Occupancy.flats) &&
      levels <= 3 &&
      wall >= levels * 3 + 2.32 &&
      built < 1960;
  int get floors => levels + (raised ? 1 : 0);
  bool get garage =>
      flags & 8 != 0 ||
      raised ||
      // In undated Westlake tracts the raised living room typically
      // spans a ground-floor garage even on free-standing parcels.
      (district == District.westlake &&
          use.residence &&
          year == 0 &&
          levels == 2 &&
          wall > 5.1);
  bool get falseFront =>
      district == District.coastFarm &&
      (use == Occupancy.shop || use == Occupancy.mixed);
  bool get corner => flags & 4 != 0;
  bool party(int i) =>
      (i == 1 && flags & 2 != 0) || (i == ring.length - 1 && flags & 1 != 0);
  late final int seed = _address(ring.first);
  int get built => year == 0 ? district.epoch + seed % 31 - 15 : year;
  double get wear =>
      (.36 * district.salt +
              ((2026 - built) / 165).clamp(0, .55) +
              (seed % 13) * .008)
          .clamp(.08, 1.0);
  bool get entryRight => judah == 1616 || (judah != 1612 && seed % 5 < 2);
  bool get deco => district == District.sunset && built < 1955;
  bool get bay =>
      (district == District.richmond && built < 1945) || (deco && floors >= 3);
  bool get hip =>
      rise > 0 &&
      !use.warehouse &&
      use != Occupancy.nursery &&
      (district == District.westlake ||
          district == District.mission ||
          (built >= 1945 && seed % 3 == 0));
  Finish get finish {
    if (use == Occupancy.nursery) return Finish.glass;
    if (use.warehouse) return built < 1950 ? Finish.batten : Finish.metal;
    if (use == Occupancy.school && built < 1960) return Finish.brick;
    if (use == Occupancy.fuel || use == Occupancy.market || built >= 1995) {
      return Finish.plaster;
    }
    return switch (district) {
      District.richmond when built < 1930 => Finish.lap,
      District.carmel => (seed >> 13).isOdd ? Finish.shake : Finish.stone,
      District.lodge => Finish.batten,
      District.beach ||
      District.cruz => built < 1950 && seed.isOdd ? Finish.shake : Finish.lap,
      District.valley => use.residence ? Finish.lap : Finish.metal,
      District.coastFarm when use.shopfront => [
        Finish.brick,
        Finish.stone,
        Finish.lap,
        Finish.plaster,
      ][seed % 4],
      District.coastFarm || District.sanSimeon => Finish.lap,
      _ => Finish.plaster,
    };
  }

  Finish get roofing => rise == 0
      ? Finish.asphalt
      : use == Occupancy.nursery
      ? Finish.glass
      : use.warehouse
      ? Finish.metal
      : district == District.mission
      ? Finish.tile
      : district == District.carmel || district == District.lodge
      ? Finish.shake
      : Finish.asphalt;

  // South-facing row in the Judah Street photo study. Match a survey
  // vertex within the property, independent of the chosen front cheek.
  int? get judah {
    if (district != District.sunset || built != 1938) return null;
    final p = ring.first;
    if ((p.z + 179503.5).abs() > 2.3) return null;
    final x = p.x - 45835.8;
    if (x >= -7 && x < -.1) return 1620;
    if (x >= -.1 && x < 8.3) return 1616;
    if (x >= 8.3 && x < 16.9) return 1612;
    if (x >= 16.9 && x < 25.4) return 1608;
    return null;
  }

  int paint(int variant) {
    final study = switch (judah) {
      1620 => 0xe5ddcd,
      1616 => 0xcaa37e,
      1612 => 0x8b969e,
      1608 => 0xcca99d,
      _ => null,
    };
    if (study != null) return study;
    if (finish == Finish.glass) return 0xb6d2cf;
    if (finish == Finish.brick) {
      return [0xa15e48, 0x995448, 0xad7354, 0x844d40][(seed + variant) % 4];
    }
    if (finish == Finish.stone) {
      return [0xb6aa96, 0xa99b83, 0xc1b09a, 0x998d79][(seed + variant) % 4];
    }
    if (use == Occupancy.hospital || use == Occupancy.fuel) return 0xe8e6da;
    final palette = district.paint;
    final tint = palette[((seed ^ (seed >> 11)) + variant) % palette.length];
    // Mixes from one paint fan, with a small independent change of value.
    final value = (seed ~/ 17) % 25 - 14;
    return tint + value * 0x010101;
  }

  static int _address(V3 p) {
    final x = (p.x * 16).round(), z = (p.z * 16).round();
    final a = (x * 524287 ^ z * 131071) & 0x7fffffff;
    final b = ((a ^ (a >> 13)) * 65537) & 0x7fffffff;
    return b ^ (b >> 9);
  }

  // This stretch of Main Street is outside the exporter’s 300 m
  // highway corridor. BL01 has footprints here, but most are marked
  // outline-only and carry the town default (3.1 m, quarter-height ridge,
  // no date or recorded use). Limit the reconstruction to shop-width
  // edges facing the surveyed centreline. Never fill gaps between parcels.
  bool facesMain(int edge) {
    if (district != District.coastFarm || party(edge)) return false;
    final a = ring[edge], b = ring[(edge + 1) % ring.length];
    final p = (a + b) * .5;
    if (p.z < -147060 || p.z > -146786) return false;
    final v = b - a;
    // The inset shopping court also has two long wings facing the
    // parking area. Their designated front edges are the short ends.
    final court = const V3(50410, 0, -146955) - p;
    if (court.x.abs() < 35 &&
        court.z.abs() < 48 &&
        v.length > 7 &&
        v.x * court.z - v.z * court.x > .66 * v.length * court.length) {
      return true;
    }
    final side = p.x - (50400 + (p.z + 146925) * .58);
    // A fuel canopy and pumps occupy the deeper setback.
    return side.abs() < (use == Occupancy.fuel ? 37 : 26) &&
        v.length >= 2.6 &&
        (.58 * v.x + v.z) * side.sign > .85 * v.length;
  }

  HousePlan forDisplay() {
    if (!far || district != District.coastFarm) return this;
    final typical =
        use == Occupancy.house &&
        year == 0 &&
        levels == 1 &&
        wall == 2.33 &&
        rise == .78;
    if (!typical && !use.shopfront) return this;
    var edge = -1;
    for (var i = 0; i < ring.length; i++) {
      if (facesMain(i) && (edge < 0 || _span(i) > _span(edge))) edge = i;
    }
    if (edge < 0 ||
        (edge != 0 && flags & 3 != 0) ||
        (typical && _span(edge) < 4.5)) {
      return this;
    }
    final frontage = [...ring.skip(edge), ...ring.take(edge)];
    final flats =
        typical && _span(edge) > 7 && _span(edge) < 21 && seed % 3 == 0;
    return HousePlan(
      frontage,
      base,
      typical ? (flats ? 6.6 : 3.53) + (seed ~/ 7 % 6) * .16 : wall,
      typical && flats ? 0 : rise,
      typical ? (flats ? Occupancy.mixed : Occupancy.shop) : use,
      flats ? 2 : levels,
      year,
      district,
      flags & ~(typical ? 24 : 16),
      roof,
      clearance: clearance,
    );
  }

  double _span(int edge) =>
      (ring[(edge + 1) % ring.length] - ring[edge]).length;

  static bool mapped(Uint8List bytes) =>
      bytes.length >= 4 &&
      ByteData.sublistView(bytes).getUint32(0) == 0x424c3031;

  /// Wall and ridge heights that a building of this [use] can have.
  ///
  /// The laser survey sees the first thing below it. Under trees that is the
  /// tree top, which made 30 m cabins in Big Sur and Carmel. Such a reading
  /// says nothing about the roof, so an ordinary height takes its place.
  static (double wall, double ridge) believable(
    Occupancy use,
    double wall,
    double ridge, {
    int levels = 0,
    bool city = false,
    int seed = 0,
  }) {
    // Nobody can stand up in a shed with lower walls than this.
    if (wall < 2.2 && use != Occupancy.landmark) {
      if (ridge > 0) ridge += 2.2 - wall;
      wall = 2.2;
    }
    final home =
        use == Occupancy.house || use == Occupancy.row || use == Occupancy.barn;
    final trade =
        use == Occupancy.shop ||
        use == Occupancy.market ||
        use == Occupancy.fuel;
    if (city || use == Occupancy.landmark || use == Occupancy.industrial) {
      return (wall, ridge);
    }
    // Most floor counts in the survey were worked out from the same height,
    // so a cabin under a 25 m redwood claims eight. Outside San Francisco
    // houses have three at most, and inns and offices five.
    levels = math.min(levels, home || trade ? 3 : 5);
    if (!home && !trade) {
      // Schools, churches, inns and halls outside the city are low as well.
      final most =
          math.max(levels, use == Occupancy.hospital ? 5 : 3) * 3.4 + 2;
      return wall <= most ? (wall, ridge) : (6.2, ridge > 0 ? 8.4 : 0);
    }
    final most = math.max(levels, home ? 2 : 1) * 3.2 + (home ? 1.2 : 3);
    var w = wall;
    if (w > most) {
      w = levels > 0 && levels < 3
          ? levels * 2.9
          : trade
          ? 4.4
          : seed % 4 == 0
          ? 5.6
          : 2.9;
    } else if (use != Occupancy.barn) {
      w = math.max(w, 2.7);
    }
    if (ridge <= 0) return (w, 0);
    return (w, w + (ridge - wall).clamp(.4, 3.2));
  }

  /// Stream individual records so a dense tile can yield to the drive.
  static Iterable<HousePlan> decode(
    Uint8List bytes,
    V3 origin,
    Map<int, Locality> towns,
  ) sync* {
    final d = ByteData.sublistView(bytes);
    int word(int i) => d.getUint16(i, Endian.little);
    if (!mapped(bytes) || bytes.length < 6) {
      throw const FormatException('Expected BL01');
    }
    var o = 6;
    for (var i = 0; i < word(4); i++) {
      if (o + 19 > bytes.length) throw FormatException('Short BL01 record $i');
      final base = d.getFloat32(o, Endian.little),
          h = word(o + 4) / 100,
          ridge = word(o + 6) / 100;
      final code = bytes[o + 8], levels = bytes[o + 9], year = word(o + 10);
      final town = towns[bytes[o + 12]], flags = bytes[o + 13];
      final roof = bytes[o + 14] << 16 | bytes[o + 15] << 8 | bytes[o + 16];
      final front = bytes[o + 17], n = bytes[o + 18];
      o += 19;
      if (n < 3 ||
          front >= n ||
          o + n * 4 > bytes.length ||
          code >= Occupancy.values.length ||
          !base.isFinite ||
          (h <= 0 && code != 15)) {
        throw FormatException('Invalid BL01 record $i');
      }
      final ring = <V3>[];
      for (var j = 0; j < n; j++) {
        final k = o + 4 * ((front + j) % n);
        ring.add(
          V3(
            origin.x + d.getInt16(k, Endian.little) / 16,
            0,
            origin.z + d.getInt16(k + 2, Endian.little) / 16,
          ),
        );
      }
      o += 4 * n;
      final district = District.find(
        town?.name ?? '',
        town?.style ?? '',
        ring.first.z,
      );
      final (wall, top) = believable(
        Occupancy.values[code],
        h,
        ridge,
        levels: levels,
        city: town?.name == 'San Francisco',
        seed: ring.first.x.round() ^ ring.first.z.round(),
      );
      yield HousePlan(
        ring,
        base,
        wall,
        top,
        Occupancy.values[code],
        // Rows of windows have to fit the wall they are on.
        (levels > 0 && wall == h ? levels : (wall / 3.1).round()).clamp(
          1,
          math.max(1, (wall / 2.4).floor()),
        ),
        year,
        district,
        flags,
        roof,
      );
    }
    if (o != bytes.length) throw FormatException('Extra BL01 bytes at $o');
  }

  /// Old route packs have only a maximum height and guessed street edge.
  static HousePlan legacy(
    Building b,
    RoadModel road,
    RoadFeatures features,
    double Function(double, double) ground,
  ) {
    final front = buildingFront(b, road.at(b.s), features);
    final ring = [
      ...front.ring.skip(front.index),
      ...front.ring.take(front.index),
    ];
    final town = features.towns.within(b.s, b.s + 1).firstOrNull?.name ?? '';
    final district = District.find(town, '', ring.first.z);
    final width = (ring[1] - ring.first).length;
    final city =
        district == District.richmond ||
        district == District.sunset ||
        district == District.westlake;
    final area = front.area;
    final use = city && width < 12 && b.height >= 6 && area < 340
        ? Occupancy.row
        : district == District.valley && area > 340
        ? Occupancy.industrial
        : district == District.coastFarm && area > 380 && b.pitched == true
        ? Occupancy.barn
        : switch (front.use) {
            BuildingUse.shop => Occupancy.shop,
            BuildingUse.block => Occupancy.office,
            BuildingUse.flats => Occupancy.flats,
            BuildingUse.house => Occupancy.house,
          };
    final rise =
        b.pitched == true ||
            (b.pitched == null && !city && use.residence && b.height < 9)
        ? math.min(b.height * .24, 2.4)
        : 0.0;
    final h = b.height - rise;
    final base = ring.map((p) => ground(p.x, p.z)).reduce(math.max) - .06;
    return HousePlan(
      ring,
      base,
      h,
      rise,
      use,
      math.max(1, (h / 3.12).round()),
      0,
      district,
      (b.plain ? 16 : 0) | (use == Occupancy.row ? 11 : 0),
      b.roofColor,
      clearance: front.gap,
    );
  }
}

typedef Exterior = ({int paint, int shop});

/// Persistent across tile unloads and floating-origin changes. Use the
/// centre of each actual lease, including the returns of corner buildings.
class ShopNames {
  final _blocks = <(int, int), Map<(int, int, int), (V3, int)>>{};

  // Matches the order in tool/houses/lettering.py.
  static int first(HousePlan lot) => switch (lot.use) {
    Occupancy.shop || Occupancy.mixed => 0,
    Occupancy.market => 160,
    Occupancy.fuel => 176,
    Occupancy.motel => lot.district == District.lodge ? 208 : 192,
    Occupancy.industrial => 224,
    Occupancy.school => 240,
    _ => -1,
  };

  int choose(HousePlan lot, V3 centre) {
    final start = first(lot);
    if (start < 0 || lot.far) return -1;
    final x = (centre.x / 1000).floor(), z = (centre.z / 1000).floor();
    final block = _blocks[(x, z)] ??= {};
    // Two neighbouring survey rings can name opposite sides of their
    // shared edge. Distinguish them even when their midpoints coincide.
    final address = (
      (centre.x * 1024).round(),
      (centre.z * 1024).round(),
      lot.seed,
    );
    if (block[address] case (_, final id)) return id;
    final used = <int>{};
    for (var i = x - 1; i <= x + 1; i++) {
      for (var j = z - 1; j <= z + 1; j++) {
        final nearby = _blocks[(i, j)];
        if (nearby == null) continue;
        for (final (p, id) in nearby.values) {
          final dx = p.x - centre.x, dz = p.z - centre.z;
          if (dx * dx + dz * dz <= 1000000) used.add(id);
        }
      }
    }
    final seed = HousePlan._address(centre);
    // Step through the whole range with a stride coprime to 16 and 160.
    // A very dense specialist district may borrow an independent name.
    for (final base in start == 0 ? const [0] : [start, 0]) {
      final length = base == 0 ? 160 : 16;
      for (var k = 0; k < length; k++) {
        final id = base + ((seed >> 6) + k * 37) % length;
        if (used.contains(id)) continue;
        block[address] = (centre, id);
        return id;
      }
    }
    // An unlettered shop is preferable to duplicating a local business.
    return -1;
  }
}

/// Divide a commercial shell without moving either end of the frontage.
Iterable<({double left, double right, int label})> shopUnits(
  HousePlan lot,
  int edge,
  ShopNames directory,
) sync* {
  final a = lot.ring[edge], b = lot.ring[(edge + 1) % lot.ring.length];
  final span = (b - a).length;
  final count = (span / 9.3).round().clamp(1, 12);
  var left = 0.0;
  for (var i = 0; i < count; i++) {
    final right = i == count - 1
        ? span
        : span * (i + 1 + ((lot.seed + i * 3) % 5 - 2) * .077) / count;
    final centre = a + (b - a).unit * ((left + right) * .5);
    yield (left: left, right: right, label: directory.choose(lot, centre));
    left = right;
  }
}

/// Keep paint selection local, while checking lettering across tile seams.
class StreetPalette {
  StreetPalette([ShopNames? names]) : names = names ?? ShopNames();
  final ShopNames names;
  final _blocks = <(int, int), List<(V3, Exterior)>>{};

  Exterior choose(HousePlan lot) {
    final p = (lot.ring[0] + lot.ring[1]) * .5;
    final split = lot.falseFront && lot.facesMain(0);
    final initial = (
      paint: lot.paint(0),
      shop: split ? -1 : names.choose(lot, p),
    );
    if (lot.far || (!lot.use.shopfront && !lot.use.residence)) return initial;
    final x = (p.x / 16).floor(), z = (p.z / 16).floor();
    final used = <int>[];
    for (var i = x - 1; i <= x + 1; i++) {
      for (var j = z - 1; j <= z + 1; j++) {
        final near = _blocks[(i, j)];
        if (near == null) continue;
        for (final (at, style) in near) {
          final delta = p - at;
          if (delta.dot(delta) > 16 * 16) continue;
          used.add(style.paint);
        }
      }
    }
    var paint = initial.paint;
    bool similar(int other) =>
        ((paint >> 16) - (other >> 16)).abs() < 17 &&
        (((paint >> 8) & 255) - ((other >> 8) & 255)).abs() < 17 &&
        ((paint & 255) - (other & 255)).abs() < 17;
    for (var k = 1; k < lot.district.paint.length && used.any(similar); k++) {
      paint = lot.paint(k);
    }
    final selected = (paint: paint, shop: initial.shop);
    (_blocks[(x, z)] ??= []).add((p, selected));
    return selected;
  }
}
