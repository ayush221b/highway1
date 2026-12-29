import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/world/regions.dart';
import 'package:highway1/world/town_cover.dart';
import 'package:highway1/world/trees.dart';
import 'package:highway1/world/tree_models.dart';

void main() {
  test(
    'all eight coastal regions dominate at their real coordinates and sum to 1',
    () {
      final samples = [
        // (name, x, z, y, expected region)
        (
          'Marin Headlands',
          45000.0,
          -187000.0,
          120.0,
          CoastRegion.marinHeadlands,
        ),
        (
          'San Francisco GGP',
          46033.0,
          -180694.0,
          82.0,
          CoastRegion.sanFrancisco,
        ),
        ('Half Moon Bay', 50033.0, -146511.0, 20.0, CoastRegion.sanMateo),
        ('Santa Cruz', 86124.0, -92686.0, 26.0, CoastRegion.santaCruz),
        ('Castroville', 110205.0, -69656.0, 4.0, CoastRegion.montereyBay),
        ('Carmel', 97433.0, -46233.0, 114.0, CoastRegion.montereyCarmel),
        ('Bixby Creek', 98334.0, -25870.0, 86.0, CoastRegion.bigSur),
        ('Big Sur Village', 107083.0, -14569.0, 43.0, CoastRegion.bigSur),
        ('San Simeon', 163888.0, 53853.0, 16.0, CoastRegion.sanSimeon),
      ];

      for (final (name, x, z, y, expected) in samples) {
        final r = RegionSample.at(x, z, y);
        final sum =
            r.marin +
            r.sf +
            r.sanMateo +
            r.santaCruz +
            r.montereyBay +
            r.montereyCarmel +
            r.bigSur +
            r.sanSimeon;
        expect(sum, closeTo(1.0, 1e-9), reason: '$name weights must sum to 1');
        expect(r.dominant, expected, reason: '$name dominant region');
      }
    },
  );

  test('sub-biomes activate in their real corridors', () {
    final ggp = RegionSample.at(46033, -180694, 80);
    expect(ggp.goldenGatePark, greaterThan(0.9));

    final sunset = RegionSample.at(46221, -176884, 85);
    expect(sunset.sunsetDistrict, greaterThan(0.9));
    expect(sunset.goldenGateFogZone, greaterThan(0.8));

    final hmb = RegionSample.at(50033, -146511, 20);
    expect(hmb.sanMateoFarms, greaterThan(0.9));

    final castroville = RegionSample.at(110205, -69656, 4);
    expect(castroville.montereyBayFarms, greaterThan(0.9));

    final marina = RegionSample.at(106451, -60390, 22);
    expect(marina.montereyDunes, greaterThan(0.9));

    final bigSurRedwoods = RegionSample.at(107428, -14234, 56);
    expect(bigSurRedwoods.redwoodCanyon, greaterThan(0.9));

    final hearst = RegionSample.at(163888, 53853, 16);
    expect(hearst.hearstRanch, greaterThan(0.9));
  });

  test(
    'regional air varies from foggy northern morning to golden southern sun',
    () {
      final sfMorning = RegionalAir.sample(46221, -176884, 55, 8.0);
      final sfAfternoon = RegionalAir.sample(46221, -176884, 55, 15.0);
      final sanSimeon = RegionalAir.sample(163888, 53853, 16, 15.0);
      final redwoods = RegionalAir.sample(107428, -14234, 56, 14.0);

      expect(sfMorning.fogBank, greaterThan(0.7));
      expect(sfMorning.hazeDensity, greaterThan(sfAfternoon.hazeDensity * 4));
      expect(sfAfternoon.coolMarine, greaterThan(0.8));
      expect(sanSimeon.warmth, greaterThan(0.9));
      expect(sanSimeon.hazeDensity, lessThan(sfAfternoon.hazeDensity * 0.25));
      expect(sanSimeon.sunTintR, greaterThan(sfAfternoon.sunTintR));
      expect(redwoods.redwoodShade, greaterThan(0.85));
      expect(redwoods.fogTintG, greaterThan(redwoods.fogTintR));
    },
  );

  test('region weights blend smoothly without step jumps', () {
    var prev = RegionSample.at(50000, -190000, 30);
    for (var z = -189500.0; z <= 58000.0; z += 500.0) {
      final cur = RegionSample.at(100000, z, 30);
      for (final r in CoastRegion.values) {
        expect(
          (cur.weightOf(r) - prev.weightOf(r)).abs(),
          lessThan(0.30),
          reason: 'smooth transition for $r at z=$z',
        );
      }
      prev = cur;
    }
  });

  test(
    'TownCover parses .st JSON areas, fences, streets, and integer tree kinds',
    () {
      const sample = '''
    {"v":1,
     "streets":[{"n":"Judah Street","c":3,"w":15.0,"p":[0,50, 120,50]}],
     "trees":[[120.5, 340.0, 14.0, 8.5, 1], [200, 410, 9.5, 6.0, 2], [40, 20, 8.0, 6.0, 0]],
     "areas":[{"k":"farm","n":"Coastal Patch","crop":"pumpkin","p":[10,10, 110,10, 110,90, 10,90]},
              {"k":"park","n":"Ocean View Avenue Park","p":[200,200, 260,200, 260,260, 200,260]}],
     "fences":[{"k":"wood","h":1.2,"p":[10,10, 110,10, 110,90]}]}
    ''';
      final cover = TownCover.parse(Uint8List.fromList(utf8.encode(sample)));
      expect(cover, isNotNull);
      expect(cover!.trees, hasLength(3));
      expect(cover.trees.first.kind, '1');
      expect(cover.areas, hasLength(2));
      expect(cover.areas.first.crop, 'pumpkin');
      expect(cover.areas.first.contains(50, 50), isTrue);
      expect(cover.areas.first.contains(5, 50), isFalse);
      expect(cover.fences, hasLength(1));
      expect(cover.fences.first.points, hasLength(3));
      expect(cover.streets, hasLength(1));
      expect(cover.onStreet(60, 52), isTrue);
      expect(cover.onStreet(60, 80), isFalse);
    },
  );

  test(
    'Half Moon Bay sub-biome activates at ?go=47884 and ?go=48600 coordinates',
    () {
      final hmb1 = RegionSample.at(50086, -147016, 17.4);
      final hmb2 = RegionSample.at(50017, -146303, 21.0);
      expect(hmb1.halfMoonBay, greaterThan(0.9));
      expect(hmb2.halfMoonBay, greaterThan(0.9));
      expect(hmb1.sanMateoFarms, greaterThan(0.9));
    },
  );

  test('each source tree has two complete variants and both mesh levels', () {
    final bytes = File('assets/world/trees.bin').readAsBytesSync();
    final models = TreeMesh.decode(ByteData.sublistView(bytes)).toList();
    expect(
      TreeSpecies.values.map(TreeModel.of).toSet(),
      containsAll(TreeModel.values),
    );
    expect(models, hasLength(TreeModel.values.length * 4));
    for (final mesh in models) {
      final count = mesh.indices.length ~/ 3;
      final label = '${mesh.model} middle=${mesh.middle}';
      expect(
        count,
        mesh.middle
            ? inInclusiveRange(600, 1200)
            : inInclusiveRange(2500, 6000),
        reason: label,
      );
      expect(
        mesh.leafTriangles,
        inInclusiveRange(100, count - 24),
        reason: label,
      );
      expect(
        mesh.indices.every((index) => index * 3 < mesh.positions.length),
        isTrue,
      );
      expect(mesh.normals.every((n) => n.isFinite && n.abs() <= 1), isTrue);
      final heights = [
        for (var i = 1; i < mesh.positions.length; i += 3) mesh.positions[i],
      ];
      expect(
        heights.reduce((a, b) => a > b ? a : b),
        closeTo(1, .02),
        reason: label,
      );
    }
    final size = [
      'trees.bin',
      'trunks.jpg',
      'sprays.png',
    ].map((f) => File('assets/world/$f').lengthSync()).reduce((a, b) => a + b);
    expect(size, lessThan(4000000));
  });

  test(
    'planting clearance decodes signed BL01 coordinates in the tile frame',
    () {
      final bytes = Uint8List(6 + 19 + 16);
      final data = ByteData.sublistView(bytes)
        ..setUint32(0, 0x424c3031)
        ..setUint16(4, 1, Endian.little)
        ..setUint16(10, 400, Endian.little)
        ..setUint8(24, 4);
      for (final (i, value) in [-1, 4, 10, 4, 10, 9, -1, 9].indexed) {
        data.setInt16(25 + i * 2, value * 16, Endian.little);
      }
      final sites = PlantingClearance.fromBytes(bytes, 4096, -2048);
      expect(sites.hits(4101, -2042), isTrue);
      expect(sites.hits(4110, -2042), isFalse);
      expect(sites.hits(5, 6), isFalse);
    },
  );

  test(
    'the park wood follows the mapped boundary and keeps clearings open',
    () {
      final park = TownCover.parse(
        Uint8List.fromList(
          utf8.encode(
            '{"areas":['
            '{"k":"park","n":"Golden Gate Park","p":[0,0,90,0,90,90,0,90]},'
            '{"k":"park","n":"South Lawn","p":[10,10,20,10,20,20,10,20]},'
            '{"k":"water","p":[30,30,40,30,40,40,30,40]}]}',
          ),
        ),
      )!;
      expect(park.inGoldenGatePark(95, 50), isFalse);
      expect(park.inGoldenGatePark(25, 25), isTrue);
      expect(park.isParkClearing(15, 15), isTrue);
      expect(park.isParkClearing(35, 35), isTrue);
      expect(park.isParkClearing(25, 25), isFalse);
      expect(
        {for (var i = 0; i < 5; i++) TreeSpecies.parkTree(0, i)},
        {
          TreeSpecies.montereyCypress,
          TreeSpecies.montereyPine,
          TreeSpecies.eucalyptus,
        },
      );
    },
  );

  test('near meshes keep the measured stem at 1.3 metres', () {
    // Intersect every wood triangle with the breast-height plane. Looking
    // only at nearby vertices misses long edges left by the decimator.
    final data = File('assets/world/trees.bin').readAsBytesSync();
    for (final mesh in TreeMesh.decode(ByteData.sublistView(data))) {
      if (mesh.middle) continue;
      final height = const {
        TreeModel.redwood: 60.0,
        TreeModel.pine: 23.0,
        TreeModel.gum: 26.0,
        TreeModel.ornamental: 6.0,
        TreeModel.plane: 12.0,
        TreeModel.cypress: 14.0,
      }[mesh.model];
      if (height == null) continue;
      (double, double) section(double at) {
        final points = mesh.positions, indices = mesh.indices;
        final xs = <double>[], zs = <double>[];
        for (var i = 0; i < indices.length - 3 * mesh.leafTriangles; i += 3) {
          for (var j = 0; j < 3; j++) {
            final a = 3 * indices[i + j], b = 3 * indices[i + (j + 1) % 3];
            final y0 = points[a + 1], y1 = points[b + 1];
            if ((y0 < at) == (y1 < at)) continue;
            final t = (at - y0) / (y1 - y0);
            xs.add(points[a] + (points[b] - points[a]) * t);
            zs.add(points[a + 2] + (points[b + 2] - points[a + 2]) * t);
          }
        }
        double span(List<double> values) =>
            values.reduce(math.max) - values.reduce(math.min);
        return (span(xs), span(zs));
      }

      final (x, z) = section(1.3 / height);
      final diameter = (x + z) * .5;
      expect(diameter, inInclusiveRange(.025, .040), reason: mesh.model.name);
      if (mesh.model == TreeModel.redwood) {
        expect(math.max(x, z) * height, lessThanOrEqualTo(2.2));
      }
      if (mesh.model == TreeModel.cypress) {
        // A fitted trunk must not balloon back to the island tree's full
        // girth just above the calibrated section, below the first fork.
        final (a, b) = section(.20);
        expect((a + b) * .5, lessThan(1.55 * diameter));
      }
    }
  });

  test('town export codes survive the species lookup outside the canyon', () {
    final sf = RegionSample.at(46221, -176884, 86);
    final river = RegionSample.at(107083, -14569, 43);
    for (final (i, species) in [
      TreeSpecies.californiaFanPalm,
      TreeSpecies.montereyPine,
      TreeSpecies.montereyCypress,
      TreeSpecies.eucalyptus,
      TreeSpecies.coastRedwood,
    ].indexed) {
      expect(TreeSpecies.fromTag('${i + 1}', sf, 11), species);
      expect(
        TreeSpecies.fromTag('${i + 1}', river, 11),
        TreeSpecies.coastRedwood,
      );
    }
  });

  test('the river road and its uphill bank stay under the canopy', () {
    for (final point in [
      (107083.0, -14569.0, 43.0),
      (111013.0, -10101.0, 285.0),
      (111074.0, -10120.0, 352.0),
    ]) {
      expect(
        RegionSample.at(point.$1, point.$2, point.$3).redwoodCanyon,
        greaterThan(.9),
      );
    }
    expect(TreeModel.redwood.radius(60) * 2, lessThanOrEqualTo(2.2));
    for (final sp in [
      TreeModel.pine,
      TreeModel.gum,
      TreeModel.ornamental,
      TreeModel.plane,
    ]) {
      expect(sp.diameter, inInclusiveRange(1 / 40, 1 / 25));
    }
  });
}
