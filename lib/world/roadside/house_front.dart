import 'dart:math' as math;

import 'house_plan.dart';

/// First twelve meshes of house.bin and slots of elevations.png.
enum Opening {
  sash,
  casement,
  picture,
  shop,
  ribbon,
  chapel,
  garage,
  door,
  arch,
  barnDoor,
  bay,
  stair;

  bool get entrance => this == door || this == arch;
}

typedef Panel = ({
  Opening opening,
  double left,
  double right,
  double bottom,
  double width,
  double height,
  int room,
});

/// A module fills one whole wall cell. The print and the near model both
/// use the same sill, head, centre and room lighting.
Iterable<Panel> frontage(
  HousePlan lot,
  double span,
  double floor,
  int level, {
  bool side = false,
  bool stair = false,
}) sync* {
  final district = lot.district, use = lot.use;
  final sash = lot.built < 1945 ? Opening.sash : Opening.casement;
  final entry =
      (lot.deco || district == District.mission || use == Occupancy.church)
      ? Opening.arch
      : Opening.door;
  final ground = level == 0;
  final flip = lot.entryRight;
  final cells = <(Opening, double)>[];
  void repeat(Opening opening, double nominal, {bool centre = false}) {
    var count = (span / nominal).round().clamp(1, 48);
    if (centre && count.isEven) count++;
    for (var i = 0; i < count; i++) {
      cells.add((centre && i == count ~/ 2 ? entry : opening, 1));
    }
  }

  if (stair && level == 1) {
    cells.add((Opening.stair, 1));
  } else if (use == Occupancy.nursery) {
    if (!ground || side) return;
    cells.add((Opening.door, 1));
  } else if (ground && use.shopfront) {
    final pitch = district == District.coastFarm
        ? 2.65 + (lot.seed % 6) * .27
        : 3.6;
    final count = (span / pitch).round().clamp(2, 36);
    for (var i = 0; i < count; i++) {
      cells.add(
        i == (lot.corner ? 0 : count ~/ 2)
            ? (Opening.door, .59)
            : (Opening.shop, 1),
      );
    }
  } else if (use.warehouse) {
    repeat(
      !ground
          ? Opening.ribbon
          : use == Occupancy.barn && lot.built < 1960
          ? Opening.barnDoor
          : Opening.garage,
      7,
    );
  } else if (use == Occupancy.church) {
    repeat(Opening.chapel, 3, centre: ground && !side);
  } else if (use == Occupancy.office ||
      use == Occupancy.hospital ||
      use == Occupancy.school ||
      use == Occupancy.market ||
      use == Occupancy.fuel) {
    repeat(Opening.ribbon, 4.8, centre: ground && !side);
  } else if (use == Occupancy.motel) {
    final rooms = math.max(1, (span / 5).round()).clamp(1, 36);
    for (var i = 0; i < rooms; i++) {
      cells.addAll([(Opening.door, .56), (Opening.picture, 1)]);
    }
  } else if (ground && lot.garage && !side && span >= 2.7 && span < 4.1) {
    cells.add((Opening.garage, 1));
  } else if (ground && lot.garage && span >= 4.1 && !side) {
    cells.add((entry, lot.bay ? .53 : .65));
    if (lot.bay && span >= 7.2) {
      cells.addAll([(Opening.garage, 1), (Opening.garage, 1)]);
    } else {
      cells.add((Opening.garage, 1.42));
      if (span > 7.1) {
        final ranch = district == District.beach && lot.built >= 1950;
        cells.add(ranch ? (Opening.picture, 1.33) : (sash, .67));
      }
    }
  } else if (!ground && lot.bay && !side && span > 5) {
    if (lot.deco || span > 8.8) {
      cells.addAll([(sash, .78), (Opening.bay, 1.42), (sash, .78)]);
    } else {
      cells.addAll([(Opening.bay, 1.28), (Opening.bay, 1.28)]);
    }
  } else if (ground &&
      !side &&
      span > 5 &&
      (district == District.beach ||
          district == District.cruz ||
          district == District.carmel ||
          district == District.sanSimeon ||
          use == Occupancy.flats)) {
    repeat(sash, 3, centre: true);
    if (cells.length >= 3 &&
        lot.seed % 3 == 0 &&
        district != District.mission &&
        district != District.sanSimeon) {
      // A living room to one side of the porch on detached cottages.
      cells[0] = (lot.built >= 1945 ? Opening.picture : Opening.bay, 1.42);
    }
  } else if (span >= 4.3 && span < 12 && !side) {
    final wide =
        district == District.westlake ||
        district == District.sunset ||
        district == District.lodge ||
        lot.built >= 1950;
    cells.addAll([
      (ground ? entry : sash, .77),
      (wide ? Opening.picture : sash, wide ? 1.41 : 1),
    ]);
    if (span >= 8.8) cells.add((sash, .8));
  } else {
    repeat(sash, 3.15, centre: ground && !side);
  }

  final unit = span / cells.fold(0.0, (s, a) => s + a.$2);
  var left = 0.0;
  for (final (i, (kind, weight)) in (flip ? cells.reversed : cells).indexed) {
    final size = unit * weight;
    final room =
        (lot.seed + level * 73 + i * 137 + (side ? (span * 457).round() : 0)) %
        997;
    final (width, h, bottom) = switch (kind) {
      Opening.sash => (
        math.min(size * .64, 1.38 + room % 4 * .084),
        floor * .55,
        floor * .242,
      ),
      Opening.casement => (
        math.min(size * .73, 2.06),
        floor * .54,
        floor * .26,
      ),
      Opening.picture => (
        math.min(size * .86, 4.75),
        floor * (district == District.lodge ? .74 : .61),
        floor * .207,
      ),
      Opening.ribbon => (size * .93, floor * .50, floor * .337),
      Opening.chapel => (math.min(size * .57, 1.68), floor * .675, floor * .16),
      Opening.shop => (size * .96, math.min(floor * .81, 3.3), .093),
      Opening.stair => (math.min(.74, size * .45), floor * .59, floor * .18),
      Opening.bay => (size * .966, floor * .992, floor * .004),
      Opening.garage || Opening.barnDoor => (
        math.min(size * .87, use.warehouse ? 5.8 : 3.89),
        math.min(floor * .806, use.warehouse ? 5.1 : 2.48),
        .0,
      ),
      Opening.door || Opening.arch => (
        math.min(size * .86, kind == Opening.arch ? 1.72 : 1.39),
        math.min(floor * .765, kind == Opening.arch ? 2.67 : 2.35),
        use.residence && ground && lot.clearance > 1.35
            ? math.min(.27, floor * .12)
            : .0,
      ),
    };
    yield (
      opening: kind,
      left: left,
      right: left + size,
      bottom: bottom,
      width: width,
      height: h,
      room: room,
    );
    left += size;
  }
}

/// A surveyed street bay can span several edges including a pair of
/// chamfers. Walk only forward-facing returns within a shallow strip, never
/// across a light well. The wall under the cantilever is one garage line.
List<int> bayEdges(HousePlan lot) {
  final p = lot.ring, n = p.length;
  if (n < 6 ||
      lot.floors < 2 ||
      !lot.use.residence ||
      lot.far ||
      (lot.district != District.sunset && lot.district != District.richmond)) {
    return const [];
  }
  final r = (p[1] - p[0]).unit;
  final indices = [0];
  bool contiguous(int i) {
    final a = p[i], b = p[(i + 1) % n];
    final d = b - a;
    final lateral = r.x * (b.z - p.first.z) - r.z * (b.x - p.first.x);
    return (d.length < .13 || d.unit.dot(r) > .48) && lateral.abs() < 1.37;
  }

  for (var i = 1; i < n && contiguous(i); i++) {
    indices.add(i);
  }
  for (var i = n - 1; i > indices.last && contiguous(i); i--) {
    indices.insert(0, i);
  }
  if (indices.length < 3) return const [];
  final a = p[indices.first], b = p[(indices.last + 1) % n], d = b - a;
  if (d.length < 4.2 || d.length > 15) return const [];
  for (final i in indices) {
    final t = p[i] - a;
    if ((t.z * d.x - t.x * d.z) / d.length < -.16) return const [];
  }
  return indices;
}
