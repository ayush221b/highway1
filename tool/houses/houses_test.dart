import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/roadside/house_plan.dart';
import 'package:highway1/world/roadside/shop_courts.dart';
import 'package:highway1/world/roadside/house_front.dart';
import 'package:highway1/world/roadside/buildings.dart';
import 'package:flutter_scene/scene.dart'
    show Mesh, MeshGeometry, Node, UnlitMaterial, ShadowCastingMode;
import 'package:highway1/world/roadside/house_parts.dart';
import 'package:highway1/world/work_queue.dart';
import 'package:highway1/world/roadside/house_roof.dart';

// Instance selection builds transforms only. No GPU upload in this test.
class _CpuGeometry extends Fake implements MeshGeometry {}

HousePlan house(
  Occupancy use,
  District town, {
  int year = 1938,
  int flags = 11,
  int levels = 3,
}) => HousePlan(
  const [V3(0, 0, 0), V3(9, 0, 0), V3(9, 0, -16), V3(0, 0, -16)],
  0,
  levels * 3.0,
  0,
  use,
  levels,
  year,
  town,
  flags,
  0x886655,
);
void main() {
  if (Platform.environment['TOWN_SAMPLE'] case final dir?) {
    test('every supplied survey tile decodes and preserves roof coverage', () {
      final towns = houseTowns(File('$dir/towns.json').readAsBytesSync());
      var read = 0;
      final names = ShopNames(), leases = <int, List<V3>>{};
      void checkName(V3 at, int name) {
        if (name < 0) fail('No lettering for shop at $at');
        final other = leases[name] ??= [];
        for (final p in other) {
          if ((at - p).length <= 1000) fail('Shop $name at both $at and $p');
        }
        other.add(at);
      }

      final problems = <String>[];
      for (final file in Directory('$dir/n').listSync().whereType<File>()) {
        if (!file.path.endsWith('.bl')) continue;
        final name = file.uri.pathSegments.last.split('.').first;
        final [i, j] = name.split('_').map(double.parse).toList();
        final origin = V3(i * 1024, 0, j * 1024);
        final palette = StreetPalette(names);
        for (final h in HousePlan.decode(
          file.readAsBytesSync(),
          origin,
          towns,
        )) {
          read++;
          final lot = h.forDisplay();
          if (!lot.far && ShopNames.first(lot) >= 0) {
            final front = palette.choose(lot);
            final vertices = lot.ring;
            for (var i = 0; i < vertices.length; i++) {
              final a = vertices[i], b = vertices[(i + 1) % vertices.length];
              if (lot.falseFront && lot.facesMain(i)) {
                for (final e in shopUnits(lot, i, names)) {
                  checkName(
                    a + (b - a).unit * ((e.left + e.right) * .5),
                    e.label,
                  );
                }
              } else if (i == 0 && !lot.party(i) && (b - a).length > 3.8) {
                checkName((a + b) * .5, front.shop);
              }
            }
          }
          final ring = h.ring.map((p) => p - origin).toList();
          var twice = 0.0;
          for (var k = 0; k < ring.length; k++) {
            twice += ring[k].cross(ring[(k + 1) % ring.length]).y;
          }
          try {
            final area = roofFaces(
              ring,
              h.rise,
              h.hip,
            ).fold(0.0, (a, f) => a + (f.b - f.a).cross(f.c - f.a).y);
            if ((area - twice).abs() > .002) {
              problems.add(
                '$name at ${ring.first} lost ${(twice - area) / 2} m²',
              );
            }
          } on FormatException catch (e) {
            problems.add('$name $e');
          }
        }
      }
      final signed = leases.values.fold(0, (n, list) => n + list.length);
      expect(
        read,
        greaterThan(0),
        reason: 'Checked $signed leases on $read lots',
      );
      expect(
        problems.take(4),
        isEmpty,
        reason: '${problems.length} of $read roofs failed',
      );
    });
  }
  test('all Blender parts are named, finite and in elevation atlas order', () {
    final bytes = File('assets/world/house.bin').readAsBytesSync();
    final data = ByteData.sublistView(bytes);
    expect(ascii.decode(bytes.take(4).toList()), 'HPT1');
    final models = <String>[];
    var i = 4;
    while (i < data.lengthInBytes) {
      final length = bytes[i++];
      models.add(ascii.decode(bytes.sublist(i, i + length)));
      i += length;
      final count = data.getUint16(i, Endian.little);
      i += 2;
      expect(count, greaterThan(0));
      for (var j = 0; j < count; j++) {
        final corners = bytes[i];
        expect(corners, anyOf(3, 4));
        i += 8;
        for (var k = 0; k < corners * 3; k++) {
          expect(data.getFloat32(i, Endian.little).isFinite, isTrue);
          i += 4;
        }
      }
    }
    expect(
      models.take(Opening.values.length),
      Opening.values.map((o) => o.name),
    );
    expect(models.toSet(), hasLength(models.length));
    expect(models, isNot(contains('palm')));
    final atlas = PartAtlas(data);
    expect(atlas.parts.keys, orderedEquals(models));
    expect(atlas.pixels.every((v) => v.isFinite), isTrue);
    expect(atlas.parts.values.last.end, lessThanOrEqualTo(128));
    // The shader addresses six RGBA texels per quad. Empty texels use a
    // zero surface tag so the vertex stage can collapse the padding.
    for (final rows in atlas.parts.values) {
      for (var page = rows.first; page < rows.end; page++) {
        final first = page * 192 * 4;
        expect(atlas.pixels[first + 19], inInclusiveRange(32, 38));
        expect(atlas.pixels[first + 23], anyOf(0, 1));
        for (var corner = 0; corner < 4; corner++) {
          expect(atlas.pixels[first + corner * 4 + 3], 0);
        }
      }
    }
    expect(
      models,
      containsAll([
        'balcony',
        'steps',
        'porch',
        'planter',
        'aloe',
        'trough',
        'eave',
        'cornice',
        'railing',
        'air',
        'solar',
        'board',
        'laundry',
        'bin',
        'vent',
        'chimney',
        'tiles',
        'shingles',
        'hedge',
        'awning',
        'drain',
        'gate',
      ]),
    );
  });

  test(
    'opposite survey fronts can share a midpoint without sharing a name',
    () {
      final names = ShopNames();
      final a = house(Occupancy.shop, District.beach);
      final b = HousePlan(
        [a.ring[1], a.ring[0], const V3(0, 0, 10), const V3(9, 0, 10)],
        0,
        3,
        0,
        Occupancy.shop,
        1,
        0,
        District.beach,
        0,
        0x888888,
      );
      final p = (a.ring.first + a.ring[1]) * .5;
      expect(names.choose(a, p), isNot(names.choose(b, p)));
      expect(names.choose(a, p), names.choose(a, p));
    },
  );

  test('dense retail blocks stay distinct across tiles and reloads', () {
    final names = ShopNames();
    final shop = house(Occupancy.shop, District.coastFarm, flags: 0);
    final ids = <int>{};
    for (var i = 0; i < 128; i++) {
      final p = V3(1010.0 + i % 16 * 5, 0, -1040.0 + i ~/ 16 * 9);
      final name = names.choose(shop, p);
      expect(name, inInclusiveRange(0, 159));
      expect(ids.add(name), isTrue);
      expect(names.choose(shop, p), name);
    }
  });

  test(
    'forecourt meets a diagonal walk and keeps both ends of the shop clear',
    () {
      final court = ShopCourt(
        const V3(-5, 0, 0),
        const V3(5, 0, 0),
        threshold: 11,
      );
      for (var i = 0; i <= court.count; i++) {
        court.sample(i, (x, z) => z > 6 + x * .25 ? .21 : null, (_, _) => 1e9);
      }
      expect(court.ends.first.depth, closeTo(4.75, .1));
      expect(court.ends.last.depth, closeTo(7.25, .1));
      double slope(double x, double z) => 10.6 - z * .04;
      expect(court.vertex(0, 0, slope).y, closeTo(11.024, .001));
      expect(court.vertex(0, .2, slope).y, closeTo(11.024, .001));
      final seam = court.vertex(0, 1, slope);
      expect(seam.y, closeTo(slope(seam.x, seam.z) + .198, .001));
      expect(court.clearance(-7.9, 0), lessThanOrEqualTo(0));
      expect(court.clearance(1, -2.95), lessThanOrEqualTo(0));
      expect(court.clearance(2, 5), lessThanOrEqualTo(0));
      expect(court.clearance(1, 10), greaterThan(2));
      final narrow = ShopCourt(V3.zero, const V3(3, 0, 0), threshold: 0);
      for (var i = 0; i <= narrow.count; i++) {
        narrow.sample(i, (_, _) => .16, (_, _) => 0);
      }
      expect(narrow.ends.first.depth, 0);
      expect(narrow.clearance(1, 2.95), lessThanOrEqualTo(0));
      expect(narrow.clearance(1, 5), greaterThan(1));
    },
  );

  test('neighbouring shop signs and stucco colours vary on a regular grid', () {
    List<Exterior> row(Occupancy use) {
      final block = StreetPalette();
      final lot = house(use, District.sunset, flags: 3);
      return [
        for (var i = -16; i < 16; i++)
          block.choose(
            HousePlan(
              [for (final p in lot.ring) p + V3(i * 9.0, 0, 0)],
              lot.base,
              lot.wall,
              lot.rise,
              lot.use,
              lot.levels,
              lot.year,
              lot.district,
              lot.flags,
              lot.roof,
            ),
          ),
      ];
    }

    final shops = row(Occupancy.mixed), houses = row(Occupancy.row);
    expect(shops, row(Occupancy.mixed));
    for (var i = 1; i < shops.length; i++) {
      expect(shops[i].shop, isNot(shops[i - 1].shop));
      expect(houses[i].paint, isNot(houses[i - 1].paint));
    }
  });
  test('town names take precedence over a shared farming style', () {
    expect(
      District.find('San Simeon', 'coast-farm', 54021),
      District.sanSimeon,
    );
    expect(
      District.find('San Simeon', 'coast-farm', 52811),
      District.coastFarm,
    );
    expect(District.find('Watsonville', 'coast-farm', 0), District.valley);
    expect(District.find('Castroville', 'coast-farm', 0), District.valley);
    expect(District.find('Half Moon Bay', 'coast-farm', 0), District.coastFarm);
    final westlake = house(
      Occupancy.house,
      District.westlake,
      levels: 2,
      flags: 0,
      year: 0,
    );
    expect(westlake.garage, isTrue);
  });
  test('only default outlines gain inferred tenancies on Main Street', () {
    // Surveyed lot immediately east of the Main Street test camera.
    const east = [
      V3(50435, 0, -146896),
      V3(50440, 0, -146889),
      V3(50458, 0, -146902),
      V3(50452, 0, -146912),
      V3(50439, 0, -146902),
    ];
    HousePlan lot({
      double wall = 2.33,
      int year = 0,
      int flags = 24,
      Occupancy use = Occupancy.house,
      List<V3> ring = east,
    }) => HousePlan(
      ring,
      20.1,
      wall,
      .78,
      use,
      1,
      year,
      District.coastFarm,
      flags,
      0x706452,
    );
    final raw = lot();
    final street = raw.forDisplay();
    expect(raw.far, isTrue);
    expect(street.far, isFalse);
    expect(street.ring, unorderedEquals(east));
    expect(street.use.shopfront, isTrue);
    expect(street.garage, isFalse);
    expect(street.wall, greaterThan(3.5));
    final known = lot(wall: 5.42, year: 1920, use: Occupancy.shop).forDisplay();
    expect(known.far, isFalse);
    expect(known.wall, 5.42);
    expect(known.year, 1920);
    for (final h in [
      lot(wall: 4.07),
      lot(year: 1955),
      lot(flags: 8),
      lot(use: Occupancy.landmark),
      lot(ring: [for (final p in east) p + const V3(120, 0, 0)]),
    ]) {
      expect(h.forDisplay(), same(h));
    }
  });

  test('the two wings opposite Main Street face their forecourt', () {
    // Offsets from the 49_-144 survey. Neither long face comes first in
    // the input. The west shop has a known height and use.
    HousePlan wing(List<(int, int)> xy, Occupancy use) => HousePlan(
      [for (final (x, z) in xy) V3(50400.0 + x, 0, z - 147000.0)],
      19.4,
      use == Occupancy.shop ? 3.1 : 2.33,
      use == Occupancy.shop ? 0 : .78,
      use,
      1,
      0,
      District.coastFarm,
      16,
      0x605b51,
    );
    final west = wing([
      (-33, -8),
      (-27, 8),
      (10, -5),
      (5, -21),
    ], Occupancy.shop);
    final east = wing([
      (50, 40),
      (61, 34),
      (30, -30),
      (7, -22),
      (12, -5),
      (26, -10),
    ], Occupancy.house);
    final station = wing([
      (38, 71),
      (31, 74),
      (38, 91),
      (45, 88),
    ], Occupancy.fuel);
    for (final lot in [west, east, station]) {
      final h = lot.forDisplay();
      expect(h.far, isFalse);
      expect(h.use.shopfront, isTrue);
      expect(h.facesMain(0), isTrue);
      expect(h.ring, unorderedEquals(lot.ring));
      expect(
        (h.ring.first - h.ring[1]).length,
        greaterThan(lot == station ? 16 : 35),
      );
      if (lot.use != Occupancy.house) {
        expect(h.wall, lot.wall);
        expect(h.use, lot.use);
      }
    }
  });

  test('a postwar coastal garage sits beside a wide picture window', () {
    final lot = house(
      Occupancy.house,
      District.beach,
      year: 1964,
      flags: 8,
      levels: 1,
    );
    expect(
      frontage(lot, 11, 3, 0).map((p) => p.opening),
      unorderedEquals([Opening.garage, Opening.door, Opening.picture]),
    );
  });

  test('Judah duplex and later remodel occupy the same lot', () {
    final duplex = house(Occupancy.row, District.sunset);
    final lower = frontage(duplex, 9, 3, 0).map((p) => p.opening);
    expect(lower.where((o) => o == Opening.garage), hasLength(2));
    expect(lower, contains(Opening.arch));
    expect(frontage(duplex, 9, 3, 1).elementAt(1).opening, Opening.bay);
    final remodel = house(Occupancy.row, District.sunset, year: 1982);
    expect(
      frontage(remodel, 9, 3, 1).map((p) => p.opening),
      contains(Opening.picture),
    );
    expect(remodel.wear, lessThan(duplex.wear));
  });
  test('all street elevations partition the wall without overlap', () {
    for (final town in District.values) {
      for (final use in Occupancy.values) {
        final h = house(use, town);
        for (final span in [2.3, 4.6, 7.62, 12.5, 48.0]) {
          for (var l = 0; l < 3; l++) {
            var x = 0.0;
            for (final p in frontage(h, span, 3, l)) {
              expect(p.left, closeTo(x, 1e-7));
              expect(p.width, lessThanOrEqualTo(p.right - p.left + .00001));
              expect(p.bottom + p.height, lessThanOrEqualTo(3));
              x = p.right;
            }
            if (l == 0 || use != Occupancy.nursery) {
              expect(x, closeTo(span, 1e-7));
            }
          }
        }
      }
    }
  });
  test('an existing bay spans the two side windows and three cheeks', () {
    final lot = HousePlan(
      const [
        V3(0, 0, 0),
        V3(2.7, 0, 0),
        V3(3.5, 0, .7),
        V3(5.2, 0, .7),
        V3(6, 0, 0),
        V3(8.4, 0, 0),
        V3(8.4, 0, -12),
        V3(0, 0, -12),
      ],
      0,
      9.5,
      0,
      Occupancy.flats,
      3,
      1938,
      District.sunset,
      11,
      0x776655,
    );
    expect(bayEdges(lot), [0, 1, 2, 3, 4]);
    final rotated = HousePlan(
      [...lot.ring.skip(2), ...lot.ring.take(2)],
      0,
      9.5,
      0,
      Occupancy.flats,
      3,
      1938,
      District.sunset,
      11,
      0x776655,
    );
    expect(bayEdges(rotated), [6, 7, 0, 1, 2]);
  });
  test('a rectangular hip has an actual ridge, including on a rotated lot', () {
    final ridge = roofFaces(
      house(Occupancy.house, District.westlake).ring,
      1.32,
      true,
    ).expand((f) => [f.a, f.b, f.c]).where((p) => (p.y - 1.32).abs() < .0001);
    expect(ridge.any((p) => (p.z + 4.5).abs() < .0001), isTrue);
    expect(ridge.any((p) => (p.z + 11.5).abs() < .0001), isTrue);
    final turn = house(Occupancy.house, District.westlake).ring
        .map((p) => V3(.8 * p.x + .6 * p.z, 0, -.6 * p.x + .8 * p.z))
        .toList();
    final faces = roofFaces(turn, 1.32, true);
    expect(
      faces.fold(0.0, (a, f) => a + (f.b - f.a).cross(f.c - f.a).y * .5),
      closeTo(144, .00001),
    );
  });
  test('Judah assessor excludes the garage from its residential levels', () {
    final h = HousePlan(
      house(Occupancy.flats, District.sunset).ring,
      76.175,
      9.54,
      0,
      Occupancy.flats,
      2,
      1938,
      District.sunset,
      3,
      0xaba393,
    );
    expect(h.levels, 2);
    expect(h.floors, 3);
    expect(h.garage && h.bay, isTrue);
    final stair = frontage(h, 2.37, 3.18, 1, side: true, stair: true).single;
    expect(stair.opening, Opening.stair);
    expect(stair.width, lessThan(1));
    expect(
      frontage(h, 2.37, 3.18, 2, side: true, stair: true).single.opening,
      Opening.sash,
    );
  });
  test(
    'near instances enter before 68 m and leave after it, across a tile edge',
    () {
      final node = Node();
      final parts = HouseParts(Mesh(_CpuGeometry(), UnlitMaterial()), {
        'sash': (first: 0, end: 2),
        'arch': (first: 2, end: 4),
      });
      final queue = WorkQueue();
      const origin = V3(1024, 0, -2048);
      const right = V3(1, 0, 0);
      final put = parts.begin('tile', origin, node);
      put('sash', V3.zero, right, 1, 2, 1, 0xffffff, .43);
      put('arch', V3.zero, right, 1, 2, 1, 0xffffff, .54);
      parts.finish('tile');
      void move(double range) {
        parts.follow(origin - right * range, queue);
        queue.run(1000);
        expect(queue.length, 0);
      }

      bool visible() => node.children.any((child) => child.children.isNotEmpty);
      move(210);
      expect(visible(), isFalse);
      move(89);
      expect(visible(), isTrue);
      final old = node.children.single;
      expect(old.children, hasLength(1));
      expect(old.children.single.shadowCastingMode, ShadowCastingMode.off);
      move(77);
      expect(node.children.single, same(old));
      move(46);
      expect(visible(), isTrue);
      expect(node.children.single, isNot(same(old)));
      move(83);
      expect(visible(), isTrue);
      // At 68 m the last visible relief has fully retracted.
      move(68);
      expect(visible(), isTrue);
      move(104);
      expect(node.children, isEmpty);
      parts.follow(origin, queue);
      parts.drop('tile');
      queue.run(1000);
      expect(visible(), isFalse);
    },
  );
  test('landmark footprint stays empty', () {
    final node = Node();
    final jobs = buildBuildings(
      [house(Occupancy.landmark, District.cruz)],
      V3.zero,
      (_, _) => 0,
      node,
      UnlitMaterial(),
      (_, _, _, _, _, _, _, _) => fail('part on landmark'),
      solid: (_) => fail('collision on landmark'),
    );
    expect(jobs, isEmpty);
  });

  test('BL01 signed corners, origin, frontage rotation and field layout', () {
    final bytes = Uint8List.fromList([
      66,
      76,
      48,
      49,
      1,
      0,
      0,
      0,
      0,
      65,
      88,
      2,
      200,
      0,
      4,
      2,
      148,
      7,
      3,
      13,
      180,
      90,
      45,
      1,
      4,
      240,
      255,
      0,
      0,
      240,
      255,
      96,
      0,
      80,
      0,
      96,
      0,
      80,
      0,
      0,
      0,
    ]);
    final towns = houseTowns(
      Uint8List.fromList('[{"id":3,"name":"Half Moon Bay"}]'.codeUnits),
    );
    HousePlan decode() =>
        HousePlan.decode(bytes, const V3(1024, 0, -2048), towns).single;
    final h = decode();
    expect(h.ring.first.x, 1023);
    expect(h.ring.first.z, -2042);
    expect(h.ring[1].x, 1029);
    expect(h.district, District.coastFarm);
    expect(h.use, Occupancy.mixed);
    expect(
      [h.base, h.wall, h.rise, h.levels, h.built, h.roof],
      [8, 6, 2, 2, 1940, 0xb45a2d],
    );
    expect(h.garage && h.corner && h.party(3) && !h.party(1), isTrue);
    bytes[14] = 15;
    expect(decode().use, Occupancy.landmark);
    bytes[24] = 10;
    expect(decode, throwsFormatException);
  });
  const court = [
    V3(0, 0, 0),
    V3(0, 0, 12),
    V3(8, 0, 12),
    V3(8, 0, 0),
    V3(6, 0, 0),
    V3(6, 0, 5),
    V3(2, 0, 5),
    V3(2, 0, 0),
  ];
  for (final (rise, hip) in [(0.0, false), (2.2, false), (2.2, true)]) {
    test('roof rise $rise hip $hip follows a courtyard with a light well', () {
      final faces = roofFaces(court, rise, hip).toList();
      var area = 0.0, peak = 0.0;
      for (final f in faces) {
        final normal = (f.b - f.a).cross(f.c - f.a);
        if (f.end) {
          expect(normal.y, closeTo(0, .0001));
          continue;
        }
        expect(normal.y, greaterThan(0));
        area += normal.y * .5;
        final centre = (f.a + f.b + f.c) * (1 / 3);
        expect(centre.z < 5 && centre.x > 2 && centre.x < 6, isFalse);
        for (final p in [f.a, f.b, f.c]) {
          if (p.y > peak) peak = p.y;
        }
      }
      expect(area, closeTo(76, .00001));
      expect(peak, closeTo(rise, .00001));
    });
  }
}
