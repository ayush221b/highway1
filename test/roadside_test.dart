import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/world/roadside/placement.dart';
import 'package:highway1/world/roadside/sample.dart';

class Bend implements RoadModel {
  Bend({this.divided = false});
  final bool divided;
  @override
  double get length => 4500;
  @override
  RoadPoint at(double s) {
    const radius = 31.0;
    final h = s / radius;
    return RoadPoint(
      s: s,
      position: V3(
        89000 + radius * (1 - math.cos(h)),
        120 + s * .034,
        -190000 - radius * math.sin(h),
      ),
      heading: h,
      grade: .034,
      curvature: s >= 224 && s < 270 ? -1 / radius : 0,
      bank: .065,
      lanesSouth: 2,
      lanesNorth: divided ? 0 : 1,
      laneWidth: 3.5,
      shoulder: .7 + .4 * math.sin(h),
      speedLimit: 24.6,
      kind: RoadKind.open,
      divided: divided,
    );
  }

  @override
  double project(double x, double z, {double? hint}) =>
      math.atan2(-190000 - z, 89031 - x) * 31;
}

void main() {
  test(
    'sample stations and origin keep all 64 footprints outside the pavement',
    () {
      final road = SampleRoad();
      final features = road.features;
      expect(features.buildings.length, 64);
      expect(features.buildings.every((b) => clearsRoad(b, road)), isTrue);
      final boards = signsIn(road, features, 0, road.length).toList();
      expect(boards.map((sign) => sign.kind).toSet(), SignKind.values.toSet());
      for (final sign in boards.where((s) => s.kind == SignKind.curve)) {
        expect(road.at(sign.road.s + 80).curvature.abs(), greaterThan(.0001));
      }
      expect(
        boards.firstWhere((sign) => sign.kind == SignKind.guide).second,
        'Big Sur  25',
      );
      expect(
        boards.firstWhere((sign) => sign.kind == SignKind.postmile).label,
        'MON',
      );
      expect((road.at(916).position - datum).z, -916);
      expect(road.ground(datum.x, datum.z - 648), lessThan(datum.y - 70));
    },
  );

  final f = RoadFeatures.parse('''{
    "bridges":[{"name":"Bixby Creek","start":412,"end":630,"height":79,"type":"arch"}],
    "guardrails":[{"start":48,"end":84,"side":"left"},{"start":5,"end":165,"side":"right"}],
    "tunnels":[{"start":800,"end":980,"name":"MacArthur"}],
    "towns":[{"start":1100,"end":1280}],
    "places":[{"s":4010,"name":"Big Sur","description":"A valley."},{"s":3000,"name":"Carmel"}],
    "turnouts":[{"s":340,"side":"left"}],
    "sideRoads":[{"points":[[2,5],[4,6]],"widthClass":3,"name":"Ocean Ave"}],
    "buildings":[{"s":95,"polygon":[[0,0],[3,0],[3,4],[0,0]],"height":5,"roofColor":[1,2,3]}]
  }''')..beaches = [(700, 'Pfeiffer Beach')];
  test('parse and search overlapping ranges without losing nested records', () {
    expect(f.bridges.all.single.arch, isTrue);
    expect(f.guardRails.within(60, 61).length, 2);
    expect(f.guardRails.within(84, 90).single.side, 1);
    expect(f.guardRails.contains(165), isFalse);
    expect(f.towns.contains(1100), isTrue);
    expect(f.tunnels.all.single.name, 'MacArthur');
    expect(f.places.last.description, 'A valley.');
    expect(f.sideRoads.single.points.last.z, 6);
    expect(f.sideRoads.single.widthClass, 3);
    expect(f.sideRoads.single.name, 'Ocean Ave');
    expect(f.buildingsIn(95, 96).single.roofColor, 0x010203);
    expect(f.buildings.single.footprint.length, 3);
    expect(
      () => RoadFeatures.parse('{"bridges":[{"start":23,"end":20}]}'),
      throwsFormatException,
    );
  });
  test(
    'mapped rail ways coalesce by side and viewpoints face the correct turnout',
    () {
      final f = RoadFeatures.parse('''{
      "guardRails":[{"start":0,"end":4,"points":[[88994,-190000],[88995,-190004]],"source":"osm"},
        {"start":2,"end":6,"side":"left","source":"drop"}],
      "turnouts":[{"s":60,"x":89060,"z":-190029,"type":"viewpoint"},{"s":61,"type":"turnout"}]
    }''');
      final road = Bend();
      expect(f.guardRails.all.first.points.length, 2);
      final rail = f.railsFor(road).all.single;
      expect((rail.start, rail.end, rail.side), (0, 6, -1));
      final vista = signsIn(
        road,
        f,
        0,
        40,
      ).where((s) => s.kind == SignKind.vista).single;
      expect(vista.left, isTrue);
    },
  );
  test('near tiles decode signed tile indices, little endian and RGB', () {
    final tile = PlantTile(
      ByteData.sublistView(
        Uint8List.fromList([64, 0, 0, 1, 44, 1, 2, 54, 4, 5, 6, 7]),
      ),
      -2,
      1,
    );
    expect(tile[0], (
      x: -2047.0,
      z: 1028.0,
      height: 3.0,
      kind: 2,
      turn: 54,
      rgb: 0x040506,
      spare: 7,
    ));
    expect(() => PlantTile(ByteData(13), 0, 0), throwsFormatException);
  });
  for (final divided in [false, true]) {
    final road = Bend(divided: divided);
    test('rail tracks both banked edges within 5 cm, divided=$divided', () {
      for (final side in [-1, 1]) {
        final points = railStations(road, side, 3.45, 129.14).toList();
        for (var i = 1; i < points.length; i++) {
          final a = points[i - 1], b = points[i];
          for (var j = 0; j <= 10; j++) {
            final t = j / 10, p = road.at(a.s + (b.s - a.s) * t);
            final edge = side * (p.shoulder + (divided || side < 0 ? 3.5 : 7));
            final q =
                a.atOffset(a.edge(side)) * (1 - t) +
                b.atOffset(b.edge(side)) * t;
            expect((q - p.atOffset(edge)).length, lessThan(.05));
            expect(
              (q - p.position).dot(p.right) * side,
              greaterThan(edge.abs() - p.shoulder),
            );
          }
        }
      }
    });
    test(
      'every board clears pavement and faces approaching cars, divided=$divided',
      () {
        final all = signsIn(road, f, 0, 1024).toList();
        expect(all.map((s) => s.kind).toSet(), SignKind.values.toSet());
        final split = [
          for (var i = 0.0; i < 1024; i += 128) ...signsIn(road, f, i, i + 128),
        ];
        expect(
          split.map((e) => (e.kind, e.road.s)),
          unorderedEquals(all.map((e) => (e.kind, e.road.s))),
        );
        for (final s in all) {
          final p = s.road;
          expect(
            (s.base - p.position).dot(p.right) - s.width / 2,
            greaterThan(p.edge(1)),
          );
          expect(s.normal.dot(p.forward), closeTo(-1, 1e-10));
          expect(
            (poleFoot(p) - p.position).dot(p.right),
            greaterThan(p.edge(1)),
          );
          if (s.kind == SignKind.curve) {
            expect(s.value % 5, 0);
            expect(s.value, lessThan(55));
            expect(s.left, isTrue);
          }
        }
        Building house(double x) => Building(
          0,
          [V3(x, 0, -190000), V3(x + 4, 0, -190000), V3(x, 0, -190004)],
          5,
          0,
        );
        expect(clearsRoad(house(89000), road), isFalse);
        expect(clearsRoad(house(89010), road), isTrue);
      },
    );
  }
}
