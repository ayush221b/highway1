import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_scene/scene.dart';

import '../../core/contracts.dart';
import 'geometry.dart';
import 'house_front.dart';
import 'house_parts.dart';
import 'house_plan.dart';
import 'house_roof.dart';
import 'placement.dart' show up;
import 'shop_courts.dart';

const _ivory = 0xefe8d7, _bronze = 0x493c30, _iron = 0x384344;
const _canvas = [0x395b51, 0x944f3a, 0x415d75, 0x89693e];

/// The shell stays resident. Every front cell includes its baked elevation
/// in the wall itself, so it doesn't fight the depth buffer on distant hills.
Iterable<void> buildBuildings(
  Iterable<HousePlan> lots,
  V3 origin,
  double Function(double, double) ground,
  Node into,
  Material material,
  PutPart put, {
  ShopNames? names,
  List<ShopCourt>? courts,
  void Function(HousePlan)? solid,
}) sync* {
  // Survey order often jumps across the entire kilometre. Keep the palette
  // and collisions in that order, then batch adjacent 128 m squares so the
  // scene and shadow cameras can cull whole groups of buildings.
  final palette = StreetPalette(names);
  final cells = List<List<(HousePlan, Exterior)>>.generate(64, (_) => []);
  var count = 0;
  for (final parcel in lots) {
    final lot = parcel.forDisplay();
    if (lot.use == Occupancy.landmark) continue;
    solid?.call(lot);
    final a = lot.ring.first - origin;
    final x = (a.x / 128).floor().clamp(0, 7);
    final z = (a.z / 128).floor().clamp(0, 7);
    // Visit quadrants in Morton order, including their four subquadrants.
    int spread(int n) => (n & 1) | ((n & 2) << 1) | ((n & 4) << 2);
    cells[spread(x) | (spread(z) << 1)].add((lot, palette.choose(lot)));
    if (++count % 12 == 0) yield null;
  }
  if (count == 0) return;
  Blocks batch() => Blocks(
    textured: true,
    painted: true,
    capacity: (count * 256).clamp(512, 49152),
  );
  // Detail, awnings and trim never enter the shadow pass. Share a
  // position-only silhouette across many visible batches. A courtyard or
  // a clipped gable still casts its actual shape into the street.
  final depth = UnlitMaterial();
  Blocks shell() => Blocks(capacity: (count * 36).clamp(256, 63488));
  var m = batch(), caster = shell();
  void flush(Blocks b, {bool shadows = false}) {
    if (b.empty) return;
    into.add(
      Node(
          name: shadows ? 'Building shadows' : 'Buildings',
          mesh: Mesh(b.mesh(), shadows ? depth : material),
        )
        ..shadowStatic = true
        ..shadowCastingMode = shadows
            ? ShadowCastingMode.shadowsOnly
            : ShadowCastingMode.off,
    );
  }

  for (final (lot, exterior) in cells.expand((cell) => cell)) {
    final y = lot.base - origin.y;
    final foot =
        math.min(
          y,
          lot.ring.map((v) => ground(v.x, v.z) - origin.y).reduce(math.min),
        ) -
        .53;
    final ring = [
      for (final p in lot.ring) V3(p.x - origin.x, 0, p.z - origin.z),
    ];
    final roof = up * (y + lot.wall);
    final paint = linearColor(exterior.paint)..a = lot.wear;
    final color = linearColor(lot.roof)..a = lot.wear;
    final trim =
        lot.district == District.lodge || lot.district == District.carmel
        ? _bronze
        : lot.district == District.sanSimeon && (exterior.paint & 255) > 150
        ? 0x43453c
        : lot.district == District.mission && lot.seed.isEven
        ? 0x46594b
        : _ivory;
    final wallKind = lot.finish.index.toDouble();
    final main = (ring[1] - ring.first).unit;
    final bay = bayEdges(lot);
    if (bay.isNotEmpty) {
      final a = ring[bay.first], b = ring[(bay.last + 1) % ring.length];
      final d = b - a;
      final entry = _Wall(
        lot,
        exterior,
        m,
        put,
        a + up * y,
        d.unit,
        d.length,
        trim,
      );
      m
        ..color = paint
        ..tag = wallKind
        ..detail = 0;
      m.quad(
        a + up * foot,
        b + up * foot,
        b + up * y,
        a + up * y,
        v0: -1,
        v1: 0,
      );
      yield* entry.front(side: false, groundOnly: true);
      final f = up * (y + entry.floor);
      caster.quad(a + up * foot, b + up * foot, b + f, a + f);
      for (final edge in bay) {
        final u = ring[edge], v = ring[(edge + 1) % ring.length];
        final w = (v - u).length;
        if (w < .001) continue;
        final left = a + d.unit * (u - a).dot(d.unit);
        final right = a + d.unit * (v - a).dot(d.unit);
        m
          ..color = linearColor(0x857766)
          ..tag = 20
          ..detail = 0;
        caster.quad(u + f, v + f, v + roof, u + roof);
        m.quad(left + f, right + f, v + f, u + f);
        final above = _Wall(
          lot,
          exterior,
          m,
          put,
          u + up * y,
          (v - u).unit,
          w,
          trim,
        );
        // All panes projecting beyond the garage line share one room.
        final projects = (left - u).length > .18 || (right - v).length > .18;
        final entrance = lot.entryRight ? bay.last : bay.first;
        yield* above.front(
          side: true,
          cheek: true,
          projects: projects,
          stair:
              lot.deco &&
              edge == entrance &&
              !projects &&
              w > 1.85 &&
              (lot.judah != null || lot.seed.isOdd),
        );
        if (w > .15) {
          above.solid(w * .5, lot.wall - .18, 0, w, .22, .16, trim);
          if (w > 1.2 && w < 2.1 && lot.deco) {
            above.solid(w * .5, lot.wall - .14, 0, w, .49, .21, exterior.paint);
            above.solid(
              w * .5,
              lot.wall + .35,
              0,
              w * .46,
              .21,
              .22,
              exterior.paint,
            );
            for (final x in [.12, w - .12]) {
              above.solid(x, lot.wall - .77, .06, .06, 1.1, .13, trim);
            }
          }
        }
      }
    }
    var corner = -1;
    if (lot.corner) {
      // Continue display windows around the longer exposed street return.
      final right = (ring[2] - ring[1]).length;
      final left = (ring.first - ring.last).length;
      corner = lot.party(1) || (!lot.party(ring.length - 1) && left > right)
          ? ring.length - 1
          : 1;
    }
    for (var i = 0; i < ring.length; i++) {
      if (bay.contains(i)) continue;
      final a = ring[i], b = ring[(i + 1) % ring.length];
      final span = (b - a).length;
      if (span < .001) continue;
      if (!lot.far) {
        caster.quad(a + up * foot, b + up * foot, b + roof, a + roof);
      }
      final street =
          !lot.party(i) &&
          (i == 0 || i == corner || (lot.use.shopfront && lot.facesMain(i)));
      final wall = _Wall(
        lot,
        exterior,
        m,
        put,
        a + up * y,
        (b - a).unit,
        span,
        trim,
      );
      m
        ..color = paint
        ..tag = wallKind
        ..detail = 0;
      if (street && span > 1.75 && !lot.far) {
        if (lot.use.shopfront) {
          courts?.add(
            ShopCourt(
              lot.ring[i],
              lot.ring[(i + 1) % ring.length],
              threshold: lot.base,
            ),
          );
        }
        m.quad(
          a + up * foot,
          b + up * foot,
          b + up * y,
          a + up * y,
          v0: -1,
          v1: 0,
        );
        if (lot.falseFront && lot.facesMain(i)) {
          yield* wall.shops(i, palette.names);
          continue;
        }
        yield* wall.front(side: i != 0);
      } else {
        if (!lot.party(i) &&
            span > 2.4 &&
            !lot.use.warehouse &&
            lot.use != Occupancy.nursery) {
          m.detail = -1;
        }
        m.quad(
          a + up * foot,
          b + up * foot,
          b + roof,
          a + roof,
          u1: math.max(1.0, (span / 3.1).roundToDouble()),
          v0: (foot - y) * lot.floors / lot.wall,
          v1: lot.floors.toDouble(),
        );
      }
      if (!lot.far && span > .55 && !lot.party(i)) {
        wall.cap(street);
      }
      if (i % 8 == 7) yield null;
    }
    var count = 0;
    try {
      for (final f in roofFaces(ring, lot.rise, lot.hip)) {
        m
          ..color = f.end ? paint : color
          ..tag = f.end ? wallKind : lot.roofing.index.toDouble()
          ..detail = 0;
        m.triangle(f.a + roof, f.b + roof, f.c + roof);
        if (!lot.far) caster.triangle(f.a + roof, f.b + roof, f.c + roof);
        if (f.verge case (final left, final right)
            when !lot.far && !lot.falseFront) {
          // Sloping bargeboards sit on the exact clipped top edge. At a
          // ridge split the second triangle can start at either wall foot.
          final edge = right - left;
          if (edge.length > .3 && (edge.cross(up)).length > .25) {
            final overhang =
                edge.cross(up).unit *
                (lot.district == District.lodge ? .62 : .27);
            final a = left + roof, b = right + roof;
            final lip = up * .145;
            m
              ..color = linearColor(trim)
              ..tag = 20;
            m.quad(
              a + overhang - lip,
              b + overhang - lip,
              b + overhang,
              a + overhang,
            );
            m.quad(a - lip, b - lip, b + overhang - lip, a + overhang - lip);
            m.color = color;
            m.quad(a + overhang, b + overhang, b, a);
          }
        }
        if (++count % 16 == 0) yield null;
      }
    } on FormatException catch (e) {
      // A bad survey must not cancel all subsequent houses on this tile.
      debugPrint('Building at ${lot.ring.first}: $e');
    }
    if (!lot.far && ring.length == 4 && main != V3.zero) {
      final back = up.cross(main);
      final depth = (ring.last - ring.first).dot(back);
      final width = (ring[1] - ring.first).length;
      if (depth > 4 && width > 3) {
        void top(
          String name,
          double x,
          double z,
          double w,
          double h,
          double d,
          double lift,
        ) {
          put(
            name,
            ring.first +
                main * (width * x) +
                back * (depth * z) +
                roof +
                up * lift,
            main,
            w,
            h,
            d,
            0xffffff,
            .63,
          );
        }

        if (lot.rise == 0) {
          if (!lot.use.residence && width > 7) {
            top('air', .64, .45, 1.86, 1.07, 2.3, .012);
          }
          if (lot.seed % 3 == 0) top('vent', .23, .27, .4, .64, .72, .01);
          if (lot.seed % 7 == 0 && lot.built >= 1970) {
            top('solar', .52, .58, 3.42, .25, 2.12, .0);
          }
        }
        if (lot.use.residence &&
            (lot.district == District.carmel ||
                lot.district == District.lodge ||
                lot.seed % 4 == 0)) {
          top(
            'chimney',
            .19,
            .25,
            lot.district == District.carmel ? 1.3 : .75,
            lot.rise * .68 + 1.23,
            1.05,
            -.15,
          );
        }
      }
    }
    if (caster.vertices >= 60416) {
      yield null;
      flush(caster, shadows: true);
      caster = shell();
    }
    if (m.vertices >= 45600) {
      yield null;
      flush(m);
      m = batch();
    }
    yield null;
  }
  flush(m);
  flush(caster, shadows: true);
}

class _Wall {
  _Wall(
    this.lot,
    this.exterior,
    this.m,
    this.put,
    this.base,
    this.r,
    this.span,
    this.trim, {
    this.tenant,
  });
  final int? tenant;
  final HousePlan lot;
  int get style => lot.seed + (tenant ?? 0) * 31;
  final Exterior exterior;
  final Blocks m;
  final PutPart put;
  final V3 base, r;
  final double span;
  final int trim;
  late final V3 out = r.cross(up);
  late final floor = lot.wall / lot.floors;
  late final int accent = _canvas[(style ~/ 13) % _canvas.length];
  V3 point(double x, double y, double z) => base + r * x + up * y + out * z;

  void part(
    String name,
    double x,
    double y,
    double w,
    double h, {
    double z = 0,
    double d = 1,
    int tint = 0xffffff,
    double room = .48,
  }) {
    if (w <= 0 || h <= 0) return;
    if (name == 'planter' && !lot.use.shopfront) {
      final variant = (style + (x * 7).round()) % 3;
      name = const ['planter', 'aloe', 'trough'][variant];
      if (variant == 2) w *= 1.42;
      h *= .82 + ((style + (x * 3).round()) % 5) * .054;
      d *= .70 + w * .2;
    }
    put(name, point(x, y, z), r, w, h, d, tint, room);
  }

  void solid(
    double x,
    double y,
    double z,
    double w,
    double h,
    double d,
    int rgb,
  ) {
    m
      ..color = linearColor(rgb)
      ..tag = 20
      ..detail = 0;
    m.post(point(x, y, z), r, out * -1, w, h, d);
  }

  // Independent leases within one surveyed shell. The piers and roofs
  // line up with the end walls, even when the building turns a corner.
  Iterable<void> shops(int edge, ShopNames names) sync* {
    for (final (i, lease) in shopUnits(lot, edge, names).indexed) {
      final index = edge * 13 + i;
      final (:left, :right, :label) = lease;
      final tint = i == 0
          ? exterior.paint
          : lot.district.paint[(lot.seed + i) % lot.district.paint.length];
      final unit = _Wall(
        lot,
        (paint: tint, shop: label),
        m,
        put,
        point(left, 0, 0),
        r,
        right - left,
        trim,
        tenant: index,
      );
      yield* unit.front(side: false);
      unit.cap(true);
      yield null;
    }
  }

  // Carry the canvas silhouette in the wall mesh on the open square.
  // It is visible from the other side, beyond the joinery distance.
  void canopy() {
    final h = math.min(floor * .69, 2.9);
    final l = span * .054, r = span - l;
    final d = .91 + style % 4 * .16;
    final top = h + .57 + style % 3 * .055;
    final seams = style.isOdd ? (span / .32).round() : 1;
    m
      ..tag = 20
      ..detail = 0;
    for (var i = 0; i < seams; i++) {
      final a = l + (r - l) * i / seams, b = l + (r - l) * (i + 1) / seams;
      m.color = linearColor(i.isEven ? accent : 0xe6d8bf);
      m.quad(
        point(a, h + .19, d),
        point(b, h + .19, d),
        point(b, top, .02),
        point(a, top, .02),
      );
      m.quad(
        point(a, h, d),
        point(b, h, d),
        point(b, h + .19, d),
        point(a, h + .19, d),
      );
    }
    m.color = linearColor(accent);
    m.triangle(
      point(l, h + .19, d),
      point(l, top, .02),
      point(l, h + .19, .02),
    );
    m.triangle(
      point(r, h + .19, d),
      point(r, h + .19, .02),
      point(r, top, .02),
    );
    m.quad(
      point(l, top, .02),
      point(r, top, .02),
      point(r, h + .19, d),
      point(l, h + .19, d),
    );
  }

  // Pick a sequence of related displays, with blinds between counters.
  // Use the same code on the deep pane and on the distant print.
  double shopRoom(int pane, int room) {
    final sequence = switch (lot.use) {
      Occupancy.fuel => const [1, 4, 1, 0],
      Occupancy.market => const [2, 5, 4, 1],
      _ => switch (exterior.shop % 4) {
        0 => const [2, 1, 4, 5],
        1 => const [4, 1, 0, 5],
        2 => const [0, 1, 4, 5],
        _ => const [3, 5, 1, 3, 1, 5],
      },
    };
    return (sequence[pane % sequence.length] + .1 + room * .0008) / 6;
  }

  Iterable<void> front({
    required bool side,
    bool groundOnly = false,
    bool cheek = false,
    bool projects = false,
    bool stair = false,
  }) sync* {
    final district = lot.district, use = lot.use;
    final ample = lot.clearance > 1.35;
    final paint = linearColor(exterior.paint)..a = lot.wear;
    final wallKind = lot.finish.index.toDouble();
    var count = 0;
    for (
      var level = cheek ? 1 : 0;
      level < (groundOnly ? 1 : lot.floors);
      level++
    ) {
      final y = floor * level;
      final cells = cheek && span < .62
          ? const <Panel>[]
          : frontage(lot, span, floor, level, side: side, stair: stair);
      var filled = false, display = 0;
      for (final p in cells) {
        filled = true;
        final x = (p.left + p.right) * .5;
        final y0 = y + p.bottom;
        final room = projects ? (lot.seed + level * 73) % 997 : p.room;
        final kind = p.opening;
        final id = kind == Opening.shop
            ? shopRoom(display++, room)
            : (room + .5) / 998;
        m
          ..color = paint
          // The fractional tag locates grade in these opening UVs.
          ..tag = wallKind + p.bottom / p.height * .25
          ..detail = kind.index + 1 + id + (level > 0 ? 16 : 0);
        m.quad(
          point(p.left, y, 0),
          point(p.right, y, 0),
          point(p.right, y + floor, 0),
          point(p.left, y + floor, 0),
          u0: .5 + (p.left - x) / p.width,
          u1: .5 + (p.right - x) / p.width,
          v0: -p.bottom / p.height,
          v1: (floor - p.bottom) / p.height,
        );
        final tint = kind == Opening.shop
            ? 0xffffff
            : kind == Opening.ribbon
            ? _iron
            : kind == Opening.garage
            ? (lot.judah != null
                  ? 0xfff8eb
                  : lot.seed.isEven
                  ? 0xc3bcb1
                  : _ivory)
            : kind == Opening.bay && lot.deco
            ? exterior.paint
            : trim;
        part(kind.name, x, y0, p.width, p.height, tint: tint, room: id);
        if (district == District.westlake &&
            kind == Opening.picture &&
            level == 1 &&
            !side &&
            lot.seed % 3 != 0) {
          // The rail returns meet the wall at the ends of the picture window.
          final width = p.width + .38;
          solid(x, floor - .09, .30, width, .18, .66, trim);
          part('railing', x, floor, width - .1, 1.02, d: .5, tint: _bronze);
        }
        if (level == 0 && district == District.mission && lot.floors > 1) {
          // Support the gallery at the wall piers, keeping the entry clear.
          solid(math.max(.15, p.left), 0, 1.04, .135, lot.wall, .135, trim);
        }
        if (kind.entrance && level == 0 && !side) {
          if (ample && use == Occupancy.motel && district == District.lodge) {
            part(
              'porch',
              x,
              -.14,
              math.min(p.right - p.left + .72, 3.2),
              math.min(3.34, floor * .94),
              d: 1.38,
              tint: _bronze,
            );
            if (p.room.isEven) {
              part('planter', x + p.width * .8, -.08, .78, .89, z: .44);
            }
          }
          if (kind == Opening.arch &&
              lot.deco &&
              (lot.judah != null || lot.seed.isOdd)) {
            part('gate', x, y0, p.width * .84, p.height * .95);
          }
          if (p.bottom > 0 && ample) {
            part('steps', x, -.12, p.width * 1.09, p.bottom + .12);
          }
          if (ample &&
              use.residence &&
              (district == District.cruz ||
                  district == District.carmel ||
                  district == District.beach ||
                  district == District.lodge ||
                  district == District.sanSimeon ||
                  district == District.coastFarm)) {
            part(
              'porch',
              x,
              -.08,
              math.min(span * .91, district == District.cruz ? span : 3.04),
              floor * .97,
              tint: trim,
              d: district == District.lodge ? 1.38 : 1,
            );
          }
          if (use.residence) {
            if (ample && district == District.carmel && span > 4.55) {
              garden(x);
            } else if (ample && span > 4.55) {
              final far = x < span * .5 ? span - .61 : .61;
              final near = x < span * .5
                  ? x + p.width * .57 + .41
                  : x - p.width * .57 - .41;
              if (!lot.garage && lot.seed % 4 != 0) {
                part('planter', near, -.04, .7, .76, z: .36);
              }
              if (district == District.beach &&
                  span > 5 &&
                  !lot.garage &&
                  lot.seed.isOdd) {
                part('board', far, -.03, .76, 2.12, z: .12);
              } else if (lot.seed % 3 == 0 && !lot.bay) {
                part('bin', far, -.04, .57, 1.03, z: .06);
              } else if (!lot.garage) {
                part(
                  'hedge',
                  far < span * .5 ? span * .16 : span * .84,
                  -.15,
                  span * .28,
                  .91,
                  z: .4,
                );
              }
            }
          }
        }
        if (kind == Opening.shop &&
            tenant == null &&
            use != Occupancy.fuel &&
            use != Occupancy.market &&
            (district != District.coastFarm || lot.seed % 4 != 1)) {
          part(
            'awning',
            x,
            y + math.min(floor * .69, 2.9),
            p.right - p.left - .065,
            .52 + (lot.seed % 3) * .095,
            d: .76 + (lot.seed % 5) * .105,
            tint: accent,
          );
        }
        if (++count % 12 == 0) yield null;
      }
      if (!filled) {
        m
          ..color = paint
          ..tag = wallKind
          ..detail = 0;
        m.quad(
          point(0, y, 0),
          point(span, y, 0),
          point(span, y + floor, 0),
          point(0, y + floor, 0),
        );
      }
      if (filled &&
          level == 0 &&
          district == District.mission &&
          lot.floors > 1) {
        solid(span - .15, 0, 1.04, .135, lot.wall, .135, trim);
      }
      if (level > 0 &&
          (use == Occupancy.motel ||
              district == District.mission ||
              district == District.lodge ||
              (use == Occupancy.flats && !lot.bay && lot.seed.isOdd))) {
        final n = (span / 4.4).ceil();
        for (var j = 0; j < n; j++) {
          final x = (j + .5) * span / n;
          part('balcony', x, y - .12, span / n, 1.18, tint: trim);
          if (j == 0 && lot.seed % 5 == 0 && use.residence) {
            part('laundry', x, y + .99, span / n * .87, .82);
          }
        }
      }
    }
    if (tenant != null) {
      if (style % 4 != 1) canopy();
      for (final x in [.125, span - .125]) {
        solid(x, 0, .041, .25, floor, .18, exterior.paint);
      }
      solid(span * .5, floor - .29, .041, span, .21, .17, trim);
    }
    if (!side) identity();
  }

  void garden(double door) {
    // A short cross gable shelters the porch. Keep its peak under the
    // measured ridge and the path between the planted beds unobstructed.
    final peak = math.min(lot.wall + lot.rise, floor + 1.02);
    final eave = floor * .97 - .10;
    if (peak > eave + .39) {
      final apex = door + (lot.seed.isEven ? .29 : -.21);
      final left = door - 1.63, right = door + 1.63;
      m
        ..color = (linearColor(exterior.paint)..a = lot.wear)
        ..tag = lot.finish.index.toDouble()
        ..detail = 16;
      m.triangle(
        point(left, eave, 1.26),
        point(right, eave, 1.26),
        point(apex, peak, 1.26),
      );
      m
        ..color = (linearColor(lot.roof)..a = lot.wear)
        ..tag = Finish.shake.index.toDouble()
        ..detail = 0;
      for (final (a, b, c, d) in [
        (left, eave, apex, peak),
        (apex, peak, right, eave),
      ]) {
        m.quad(
          point(a, b, 1.42),
          point(c, d, 1.42),
          point(c, d, -.03),
          point(a, b, -.03),
        );
      }
    }
    for (final (l, r) in [(.12, door - 1.24), (door + 1.24, span - .12)]) {
      if (r - l < .72) continue;
      final n = ((r - l) / 2.2).ceil();
      for (var i = 0; i < n; i++) {
        final at = l + (r - l) * (i + .5) / n;
        final h = .68 + (lot.seed + i * 3) % 7 * .125;
        part('hedge', at, -.16, (r - l) / n, h, z: .29, d: 1.21);
        if (i.isEven) {
          part('planter', at + .17, -.11, .64, .68 + h * .21, z: .98);
        }
      }
    }
  }

  void identity() {
    final use = lot.use, district = lot.district;
    final mid = span * .5;
    final doorHeight = math.min(floor * .835, 3.6);
    final label = exterior.shop;
    if (district == District.coastFarm &&
        use.shopfront &&
        use != Occupancy.fuel &&
        span > 5.8 &&
        style.isOdd) {
      final left = style % 3;
      final right = (left + 1 + style % 2) % 3;
      for (final (i, variant) in [left, right].indexed) {
        if (i == 1 && style % 5 == 1) continue;
        final x = i == 0 ? .72 : span - .72;
        final type = const ['planter', 'aloe', 'trough'][variant];
        part(
          type,
          x,
          .018,
          variant == 2 ? 1.18 : .77,
          .98 + i * .16,
          z: .32,
          d: .87,
        );
      }
    }
    if (label >= 0 && span > 3.8) {
      final fascia = lot.falseFront && lot.floors == 1;
      final store = use == Occupancy.shop || use == Occupancy.mixed;
      final hang = store && (label ~/ 3) % 3 == 1 && lot.clearance > 1.6;
      final painted = fascia && !hang && (label.isEven || style.isEven);
      final h = math.min(
        span * .156,
        fascia
            ? .72
            : store
            ? .54
            : .405,
      );
      final y = fascia
          ? lot.wall + .119
          : use == Occupancy.motel
          ? lot.wall - (lot.rise > 0 ? .85 : .55)
          : store
          ? math.min(floor * .69, 2.9) + .705
          : doorHeight + .017;
      final z = hang
          ? 1.62
          : fascia
          ? .233
          : use == Occupancy.fuel
          ? math.min(6.6, lot.clearance) + .052
          : use == Occupancy.market || use == Occupancy.school
          ? 1.643
          : .187;
      final half = h * 2.7;
      if (hang) {
        // Two iron cantilevers and a pair of short drop rods. The panel
        // clears the canvas even when viewed along the block.
        for (final x in [mid - half * .67, mid + half * .67]) {
          solid(x, y + h + .29, z * .5, .055, .065, z + .09, _iron);
          solid(x, y + h, z - .046, .034, .32, .039, _iron);
          solid(x, y + h + .185, .049, .129, .25, .15, _iron);
        }
      }
      if (!painted) {
        solid(
          mid,
          y - .033,
          z - .064,
          half * 2 + .069,
          h + .066,
          .116,
          label.isEven ? _bronze : 0xd1bd91,
        );
      }
      m
        ..tag = painted ? 23 : 22
        ..detail = label.toDouble()
        ..color = linearColor(
          painted
              ? exterior.paint
              : label % 5 == 1
              ? 0xe8ddbe
              : accent,
        );
      m.quad(
        point(mid - half, y, z),
        point(mid + half, y, z),
        point(mid + half, y + h, z),
        point(mid - half, y + h, z),
      );
    }
    if (use == Occupancy.fuel) {
      final canopy = math.min(span, 14.0);
      final reach = math.min(6.6, lot.clearance);
      solid(mid, doorHeight, reach * .5, canopy, .48, reach, 0xe5ddd2);
      solid(mid, doorHeight + .15, reach + .018, canopy, .21, .05, 0xb74b34);
      for (final x in [mid - canopy * .31, mid + canopy * .31]) {
        solid(x, 0, reach * .73, .32, doorHeight, .41, 0xc7c7c0);
        solid(x, 0, reach * .83, .84, 1.55, .58, 0xb13e29);
        solid(x, .78, reach * .83 + .295, .63, .56, .04, _iron);
        solid(x, 1.12, reach * .83 + .318, .46, .14, .02, 0xa4bdb4);
        solid(x, .21, reach * .83 + .296, .84, .091, .02, 0xe9cdbc);
        for (final side in [-.49, .49]) {
          solid(x + side, .27, reach * .83, .043, 1.02, .064, _iron);
          solid(x + side * .89, 1.27, reach * .83, .15, .11, .091, _iron);
          solid(x + side * .89, .25, reach * .83, .119, .071, .063, _iron);
        }
      }
    } else if (use == Occupancy.market ||
        use == Occupancy.school ||
        use == Occupancy.hospital) {
      final width = use == Occupancy.market ? span : math.min(6.8, span);
      solid(mid, doorHeight, .76, width, .34, 1.6, accent);
      for (final x in [mid - width * .43, mid + width * .43]) {
        solid(x, 0, 1.23, .27, doorHeight, .27, 0xc6bfae);
      }
      if (use == Occupancy.hospital) {
        solid(mid, lot.wall, .07, .41, 1.52, .26, 0xac4036);
        solid(mid, lot.wall + .57, .08, 1.48, .4, .27, 0xac4036);
      }
    } else if (use == Occupancy.church) {
      final h = lot.wall + lot.rise;
      solid(
        mid,
        lot.wall - .42,
        -.45,
        1.72,
        lot.rise + 1.72,
        1.2,
        exterior.paint,
      );
      part('chapel', mid, h + .04, .87, .98, z: .16, tint: trim);
      solid(mid, h + 1.3, -.45, 1.95, .17, 1.42, _bronze);
      solid(mid, h + 1.47, -.45, .12, 1.31, .12, _bronze);
      solid(mid, h + 2.24, -.45, .78, .12, .12, _bronze);
    }
    if (use.warehouse) {
      solid(mid, doorHeight + .07, .69, span * .91, .21, 1.43, 0x5e5b51);
    }
    if (district == District.westlake && lot.floors > 1) {
      solid(mid, floor - .13, .056, span, .12, .18, _bronze);
    }
    if (lot.finish == Finish.shake) {
      part('shingles', mid, lot.wall - .57, span, .52, tint: exterior.paint);
    }
  }

  void cap(bool street) {
    final h = lot.wall, mid = span * .5, district = lot.district;
    final western = street && lot.falseFront;
    if (lot.rise > 0 && !western) {
      part('eave', mid, h - .19, span, .26, tint: trim);
      if (street && span > 4 && h > 2) {
        part(
          'drain',
          lot.seed.isEven ? .105 : span - .105,
          .08,
          .105,
          h - .17,
          tint: trim,
        );
      }
      if (district == District.mission) part('tiles', mid, h - .09, span, .195);
      return;
    }
    if (!street) {
      // Omit the hidden sides and bottom of the coping on return walls.
      m
        ..color = linearColor(trim)
        ..tag = 20
        ..detail = 0;
      m.quad(
        point(0, h - .1, .07),
        point(span, h - .1, .07),
        point(span, h + .1, .07),
        point(0, h + .1, .07),
      );
      m.quad(
        point(0, h + .1, .07),
        point(span, h + .1, .07),
        point(span, h + .1, -.13),
        point(0, h + .1, -.13),
      );
      return;
    }
    solid(mid, h - .112, 0, span, .216, .28, trim);
    if (western) {
      final crest = math.max(1.08 + (style % 5) * .215, lot.rise + .21);
      solid(mid, h - .19, .063, span, crest, .31, exterior.paint);
      solid(mid, h + crest - .19, .069, span, .117, .37, trim);
      if (style % 3 == 0) {
        part('cornice', mid, h + crest - .18, span, .28, tint: trim);
        return;
      }
      for (final x in [span * .069, span * .931]) {
        solid(x, h + crest - .16, .077, span * .134, .43, .34, exterior.paint);
        solid(x, h + crest + .27, .08, span * .14, .08, .38, trim);
      }
      if (style % 3 == 1) return;
      solid(mid, h + crest - .09, .07, span * .48, .36, .28, exterior.paint);
      part('cornice', mid, h + crest + .23, span * .49, .18, tint: trim);
    } else if (district == District.richmond || lot.built < 1925) {
      part('cornice', mid, h - .34, span, .48, tint: trim);
    } else if (lot.deco && lot.seed % 3 != 0) {
      final w = span * (lot.bay ? .47 : .62);
      solid(mid, h - .15, .075, w, .39, .32, exterior.paint);
      solid(mid, h + .24, .075, w * .67, .19, .32, exterior.paint);
      solid(mid, h + .43, .075, w * .31, .13, .32, trim);
    } else if (lot.deco || district == District.mission) {
      part('tiles', mid, h - .085, span, .261);
    }
  }
}
