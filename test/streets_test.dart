import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/core/solids.dart';
import 'package:highway1/game/collisions.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/traffic/traffic_system.dart';
import 'package:highway1/world/roadside/placement.dart';
import 'package:highway1/world/street/cross_traffic.dart';
import 'package:highway1/world/street/signal_controller.dart';
import 'package:highway1/world/street/street_graph.dart';
import 'package:highway1/world/street/town_data.dart';

import 'core_test.dart' show Flat, straight;

/// Synthetic T + 4-way grid with a signalized crossing, a stop-sign crossing,
/// tram rails, parking lanes, and a garage building for deterministic testing.
StreetTile _syntheticTile() {
  const json = '''{
    "v": 1,
    "streets": [
      {"n": "19th Avenue", "c": 5, "w": 10.4, "l": [3, 0], "one": 1, "park": [0, 0], "walk": [0, 2.4], "med": 0, "tram": 0, "grade": 1, "hw": 1, "p": [500, 100, 500, 300, 500, 500]},
      {"n": "Judah Street", "c": 3, "w": 11.2, "l": [1, 1], "one": 0, "park": [1, 1], "walk": [2.6, 2.6], "med": 0, "tram": 1, "grade": 1, "hw": 0, "p": [120, 300, 300, 300, 500, 300, 720, 300]},
      {"n": "20th Avenue", "c": 2, "w": 10.4, "l": [1, 1], "one": 0, "park": [1, 1], "walk": [2.2, 2.2], "med": 0, "tram": 0, "grade": 1, "hw": 0, "p": [300, 140, 300, 300, 300, 480]}
    ],
    "nodes": [
      {"k": "cross", "x": 500, "z": 300, "st": [0, 1], "sig": 1, "zebra": 15, "stop": 0},
      {"k": "cross", "x": 300, "z": 300, "st": [1, 2], "sig": 0, "zebra": 5, "stop": 1}
    ],
    "things": [
      {"k": "hydrant", "x": 250, "z": 306, "h": 0, "t": ""},
      {"k": "lamp", "x": 492, "z": 260, "h": 0, "t": ""}
    ],
    "trees": [],
    "areas": [],
    "fences": [
      {"k": "wood", "h": 1.2, "p": [320, 320, 340, 320]}
    ]
  }''';

  final parsed = StreetTile.parse(
    0,
    0,
    json,
    towns: const [
      TownInfo(
        id: 0,
        name: 'San Francisco',
        population: 873965,
        elevationFt: 52,
        style: 'city',
        s0: 0,
        s1: 10000,
      ),
    ],
  );
  // Attach a garage building facing Judah Street near x=380, z=312.
  return StreetTile(
    ix: parsed.ix,
    iz: parsed.iz,
    streets: parsed.streets,
    nodes: parsed.nodes,
    things: parsed.things,
    fences: parsed.fences,
    town: parsed.town,
    buildings: const [
      StreetBuilding(
        baseHeight: 10,
        use: 1,
        townId: 0,
        flags: 8, // garage bit
        frontEdgeIndex: 0,
        corners: [
          V3(375, 10, 311),
          V3(385, 10, 311),
          V3(385, 10, 324),
          V3(375, 10, 324),
        ],
      ),
    ],
  );
}

void main() {
  group('Street joins, corners, driveways, and surfaces', () {
    test(
      'crossing arms compute non-overlapping setbacks and rounded fillets',
      () {
        final tile = _syntheticTile();
        final graph = StreetGraph.build(tile);

        // Two 4-way crossings: (500,300) and (300,300).
        expect(graph.junctions.length, greaterThanOrEqualTo(2));
        final crossing20th = graph.junctions.firstWhere(
          (j) => (j.center - const V3(300, 0, 300)).length < 1.0,
        );
        expect(crossing20th.arms.length, 4);
        expect(crossing20th.fillets.length, 4);
        expect(crossing20th.polygon.length, greaterThanOrEqualTo(12));

        // Every arm has positive setback so ribbons stop cleanly at the fillet.
        for (final arm in crossing20th.arms) {
          expect(arm.setback, greaterThan(arm.halfWidth));
          expect(arm.setback, lessThan(arm.segment.length * 0.45));
        }

        // Adjacent ribbons never overlap past their setback into the junction.
        for (final seg in graph.segments) {
          expect(seg.startSetback + seg.endSetback, lessThan(seg.length));
        }

        // Rounded fillets contain curved interior points and ADA curb ramps.
        for (final f in crossing20th.fillets) {
          expect(f.curbArc.length, 6);
          expect(f.outerArc.length, 6);
          expect(f.hasRamp, isTrue);
        }
      },
    );

    test('garage buildings cut driveways and keep parked cars clear', () {
      final tile = _syntheticTile();
      final graph = StreetGraph.build(tile);

      final judahEast = graph.segments.firstWhere(
        (s) =>
            s.street.name == 'Judah Street' &&
            s.start.x >= 299 &&
            s.end.x <= 501,
      );
      expect(judahEast.driveways, isNotEmpty);
      final cut = judahEast.driveways.first;
      expect((judahEast.pointAt(cut.along).x - 380).abs(), lessThan(2.0));

      // Sidewalk surface dips inside the driveway apron vs normal 16 cm curb.
      final inDrive = graph.surfaceAt(
        380,
        300 + judahEast.street.halfWidth + 1.0,
      );
      final onWalk = graph.surfaceAt(
        415,
        300 + judahEast.street.halfWidth + 1.0,
      );
      expect(inDrive, isNotNull);
      expect(inDrive!.inDriveway, isTrue);
      expect(inDrive.kind, SurfaceKind.concrete);
      expect(onWalk, isNotNull);
      expect(onWalk!.inDriveway, isFalse);
      expect(inDrive.lift, lessThan(onWalk.lift - 0.08));

      // No curb-parked car blocks the driveway mouth or fire hydrant at (250, 306).
      expect(graph.parkedCars, isNotEmpty);
      for (final car in graph.parkedCars.where((c) => !c.inDriveway)) {
        expect((car.position - const V3(380, 0, 305)).length, greaterThan(3.5));
        expect((car.position - const V3(250, 0, 306)).length, greaterThan(4.2));
      }
    });

    test(
      'side streets are drivable asphalt and end naturally with physical caps',
      () {
        final tile = _syntheticTile();
        final graph = StreetGraph.build(tile);

        // Middle of Judah Street west of 19th Ave is asphalt.
        final hit = graph.surfaceAt(400, 300);
        expect(hit, isNotNull);
        expect(hit!.kind, SurfaceKind.asphalt);
        expect(hit.isSidewalk, isFalse);

        // Crossing interior at 20th & Judah is smooth asphalt.
        final jHit = graph.surfaceAt(300, 300);
        expect(jHit, isNotNull);
        expect(jHit!.kind, SurfaceKind.asphalt);

        // Natural road-end closures placed around ~300 m off Highway 1 (or dead ends).
        expect(graph.endCaps, isNotEmpty);
      },
    );

    test('town streets never place concrete median barriers by default and SF buries wires', () {
      final road = straight(count: 200);
      road.divided.fillRange(0, road.count, 1);
      road.kind.fillRange(0, road.count, RoadKind.town.index.toDouble());
      road.speedLimit.fillRange(0, road.count, 13.4);
      final features = RoadFeatures(
        towns: [RoadRange(0, 800, name: 'San Francisco')],
      );

      expect(features.mediansFor(road).all, isEmpty);
      expect(hasBuriedWires(road.at(100), features), isTrue);
    });
  });

  group('California traffic signals and compliance', () {
    test('signal controller cycles Green -> Yellow -> All-Red -> Cross Green cleanly', () {
      final tile = _syntheticTile();
      final graph = StreetGraph.build(tile);
      expect(graph.signals.length, 1);
      final ix = graph.signals.first;

      // Sample across a full cycle and verify mutual exclusion (never both green!).
      var mainGreens = 0, crossGreens = 0, allReds = 0;
      for (var t = 0.0; t < SignalController.cycle; t += 0.5) {
        final a0 = SignalController.aspectFor(ix, 0, t);
        final a1 = SignalController.aspectFor(ix, 1, t);
        expect(
          !(a0 != SignalAspect.red && a1 != SignalAspect.red),
          isTrue,
          reason: 'Conflicting green/yellow at t=$t',
        );
        if (a0 == SignalAspect.green) mainGreens++;
        if (a1 == SignalAspect.green) crossGreens++;
        if (a0 == SignalAspect.red && a1 == SignalAspect.red) allReds++;
      }
      expect(mainGreens, greaterThan(10));
      expect(crossGreens, greaterThan(10));
      expect(allReds, greaterThanOrEqualTo(4));
    });

    test('highway traffic and player signal checks obey red lights', () {
      final tile = _syntheticTile();
      final graph = StreetGraph.build(tile);
      final ctrl = SignalController()..addTile(tile, graph.signals);
      final ix = graph.signals.first;

      // Find a time when axis 0 (main highway) is solid red.
      var redTime = 0.0;
      for (var t = 0.0; t < SignalController.cycle; t += 1.0) {
        if (SignalController.aspectFor(ix, 0, t) == SignalAspect.red) {
          redTime = t;
          break;
        }
      }

      // Approaching southbound along x=500 toward z=300 (heading = pi).
      final stopDist = ctrl.redStopDistance(
        const V3(500, 0, 260),
        math.pi,
        redTime,
        speed: 12,
        highwayOnly: true,
      );
      expect(stopDist, isNotNull);
      expect(stopDist!, greaterThan(20));
      expect(stopDist, lessThan(45));

      // Verify TrafficSystem stops behind a red stop line!
      final road = straight(count: 400);
      final traffic = TrafficSystem(road)
        ..density = 0.8
        ..teleport(200);
      final targetCar = traffic.cars.firstWhere((c) => c.southbound);
      final startPos = targetCar.position;
      // Place a synthetic red stop line 22 m ahead of this car.
      traffic.stopLineAhead = (pos, heading, speed) {
        final d = (startPos.z + 22.0) - pos.z;
        return d > -1.0 && d < 50.0 ? math.max(0.0, d) : null;
      };
      final dummyPlayer = CarState()..position = const V3(1000, 0, 0);
      for (var i = 0; i < 60; i++) {
        traffic.update(0.1, dummyPlayer, 200);
      }
      expect(targetCar.speed, lessThan(0.5));
      expect(targetCar.position.z, lessThan(startPos.z + 23.0));

      // Verify PlayerSignalCheck logs clean stop vs red-light violation.
      final checker = PlayerSignalCheck();
      expect(
        checker.update(ctrl, const V3(500, 0, 286), math.pi, 0.2, redTime),
        'signal_stop',
      );
      expect(checker.cleanStops, 1);

      checker.reset();
      checker.update(ctrl, const V3(500, 0, 285), math.pi, 14.0, redTime);
      expect(
        checker.update(ctrl, const V3(500, 0, 293), math.pi, 14.0, redTime),
        'red_light',
      );
      expect(checker.redLightViolations, 1);
    });

    test('crossing cars leave three seconds for through traffic', () {
      const path = PriorityPath(V3(500, 0, 225), V3(500, 0, 300), 2.6);
      expect(
        path.room(const V3(480, 0, 300), const V3(1, 0, 0), 2.4),
        inInclusiveRange(14, 15),
      );
      // The tram must stop earlier because its front extends 8.9 m.
      expect(
        path.room(const V3(488, 0, 300), const V3(1, 0, 0), 8.9),
        isNegative,
      );
      expect(path.covers(const V3(500, 0, 275), 2.4), isTrue);
      expect(path.covers(const V3(500, 10, 275), 2.4), isFalse);
      final graph = StreetGraph.build(_syntheticTile());
      for (final stopped in [true, false]) {
        final player = CarState()
          ..position = stopped ? const V3(405, 0, 300) : path.start
          ..velocity = stopped ? V3.zero : const V3(0, 0, 25);
        final highway = TrafficCar(99, 0, 0, 4.8)
          ..position = const V3(340, 0, 260)
          ..heading = math.pi
          ..speed = 16;
        final cross = CrossTraffic(maxCars: 15)..rebuild([graph]);
        final ctrl = SignalController()..addTile(graph, graph.signals);
        var seen = 0;
        for (var i = 0; i < 450; ++i) {
          cross.update(
            .1,
            player,
            i * .1,
            ctrl,
            (_, _) => const SurfaceHit(0, V3(0, 1, 0), SurfaceKind.asphalt),
            priority: PriorityPath.through(
              player,
              player.position,
              highway: [highway],
            ),
          );
          for (final c in cross.cars) {
            seen++;
            expect(xzDist(c.position, player.position), greaterThan(4));
            if (!stopped) expect(path.covers(c.position, 2.1), isFalse);
            expect((c.position.x - 340).abs(), greaterThan(4));
          }
        }
        expect(seen, greaterThan(100));
      }
    });

    test('cross traffic moves on side streets and stops for red signals', () {
      final tile = _syntheticTile();
      final graph = StreetGraph.build(tile);
      final ctrl = SignalController()..addTile(tile, graph.signals);
      final cross = CrossTraffic(maxCars: 6)..rebuild([graph]);
      final player = CarState()..position = const V3(420, 0, 300);

      final normal = const V3(.1, 1, -.05).unit;
      final hit = SurfaceHit(3.5, normal, SurfaceKind.asphalt);
      for (var i = 0; i < 30; i++) {
        cross.update(0.1, player, i * 0.1, ctrl, (_, _) => hit);
      }
      expect(cross.cars, isNotEmpty);
      for (final car in cross.cars) {
        final dir = V3(math.sin(car.heading), 0, -math.cos(car.heading));
        expect(car.position.y, hit.height);
        expect(math.tan(car.pitch), closeTo(-normal.dot(dir) / normal.y, 1e-6));
        expect(math.sin(car.roll), closeTo(normal.dot(xzRight(dir)), 1e-6));
      }
    });
  });

  group('Street solid collisions', () {
    test('extraPosts and parked-car blocks stop the player car', () {
      final road = straight(count: 400);
      final surface = DriveSurface([road], Flat());
      final spot = road.at(200).position;

      final collisions = Collisions(road, RoadFeatures(), []);
      // Put a traffic signal mast-arm pole 6 m ahead of the player.
      final poleOwner = Object();
      collisions.extraPosts.add(
        poleOwner,
        Post(spot.x, spot.z + 6.0, 0.22, spot.y - 2, spot.y + 8, Solid.pole),
      );

      final car = Car(surface)..reset(spot, math.pi, speed: 18);
      for (var i = 0; i < 15; i++) {
        collisions.step(car, 200, 0.05, const DriveInput(throttle: 0.4));
        if (collisions.hit == Solid.pole) break;
      }
      expect(collisions.hit, Solid.pole);
      expect(car.state.position.z, lessThan(spot.z + 6.0));

      // Dropping the tile owner removes its posts cleanly.
      collisions.extraPosts.drop(poleOwner);
      expect(collisions.extraPosts.length, 0);
    });

    test(
      'overpass streets (grade == 0) never drape onto ground or park cars',
      () {
        const stJson = '''{
        "v": 1,
        "streets": [
          {"n": "Overpass Blvd", "c": 4, "w": 12.0, "l": [2, 2], "one": 0, "park": [1, 1], "walk": [2, 2], "med": 0, "tram": 0, "grade": 0, "hw": 0, "p": [100, 200, 300, 200]},
          {"n": "Ground Ave", "c": 2, "w": 8.0, "l": [1, 1], "one": 0, "park": [1, 1], "walk": [2, 2], "med": 0, "tram": 0, "grade": 1, "hw": 0, "p": [100, 300, 300, 300]}
        ],
        "nodes": [], "things": [], "fences": []
      }''';
        final tile = StreetTile.parse(0, 0, stJson);
        expect(tile.streets[0].drivable, isFalse);
        expect(tile.streets[1].drivable, isTrue);
        final graph = StreetGraph.build(tile);
        expect(
          graph.segments.every((s) => s.street.name != 'Overpass Blvd'),
          isTrue,
        );
        expect(
          graph.parkedCars.every((c) => (c.position.z - 200).abs() > 20),
          isTrue,
        );
      },
    );
  });

  group('Real town sample tiles (SF & Half Moon Bay)', () {
    final routePath =
        Platform.environment['ROUTE'] ??
        (Directory('route_data').existsSync()
            ? 'route_data'
            : '${Platform.environment['HOME'] ?? ''}/highway1-route');
    final routeDir = Directory(routePath);
    final sampleDir = Directory('$routePath/town_sample').existsSync()
        ? Directory('$routePath/town_sample')
        : routeDir;
    final hasSample =
        File('${sampleDir.path}/towns.json').existsSync() &&
        File('${sampleDir.path}/n/44_-176.st').existsSync() &&
        File('${sampleDir.path}/n/48_-144.st').existsSync();
    final hasRoute =
        hasSample && File('${routeDir.path}/road.bin').existsSync();

    test('parses all 4 town sample tiles with real crossings, signals, garages and parked cars', () {
      final towns = TownInfo.parseList(
        File('${sampleDir.path}/towns.json').readAsStringSync(),
      );
      expect(towns.length, greaterThanOrEqualTo(20));

      for (final (ix, iz, expectedTown) in const [
        (44, -176, 'San Francisco'),
        (45, -176, 'San Francisco'),
        (48, -144, 'Half Moon Bay'),
        (49, -144, 'Half Moon Bay'),
      ]) {
        final st = File('${sampleDir.path}/n/${ix}_$iz.st').readAsStringSync();
        final bl = File('${sampleDir.path}/n/${ix}_$iz.bl').readAsBytesSync();
        final tile = StreetTile.parse(ix, iz, st, blBytes: bl, towns: towns);
        expect(tile.town?.name, expectedTown);

        final graph = StreetGraph.build(tile);
        expect(graph.segments, isNotEmpty);
        expect(graph.junctions, isNotEmpty);
        expect(graph.signals, isNotEmpty);
        expect(graph.parkedCars, isNotEmpty);

        // Invariant 1: no segment setbacks ever invert or overlap.
        for (final seg in graph.segments) {
          expect(
            seg.startSetback + seg.endSetback,
            lessThanOrEqualTo(seg.length),
          );
        }
        // Invariant 2: clustered signal intersections are cleanly deduplicated.
        for (var i = 0; i < graph.signals.length; i++) {
          for (var j = i + 1; j < graph.signals.length; j++) {
            expect(
              (graph.signals[i].center - graph.signals[j].center).length,
              greaterThan(18.0),
            );
          }
        }

        if (expectedTown == 'San Francisco') {
          expect(tile.hasBuriedWires, isTrue);
          expect(graph.tramRoutes, isNotEmpty);
          expect(graph.parkedCars.any((c) => c.inDriveway), isTrue);
        } else {
          expect(tile.hasBuriedWires, isFalse);
          if (ix == 49 && iz == -144) {
            expect(graph.parkedCars.any((c) => c.isDiagonal), isTrue);
          }
        }
      }

      // Featured zone scope: Zone A (0..51 mi) & Zone B (123..161 mi) only.
      bool featuredByName(String q) =>
          towns.firstWhere((t) => t.name.contains(q)).isFeatured;
      expect(featuredByName('San Francisco'), isTrue);
      expect(featuredByName('Pacifica'), isTrue);
      expect(featuredByName('Half Moon Bay'), isTrue);
      expect(featuredByName('Carmel'), isTrue);
      expect(featuredByName('Santa Cruz'), isFalse);
      expect(featuredByName('Monterey'), isFalse);
    }, skip: !hasSample);

    test('cuts Highway 1 sidewalks cleanly at real SF and Half Moon Bay cross streets', () {
      final about = jsonDecode(
        File('${routeDir.path}/road.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final south = RoadLine.parse(
        File('${routeDir.path}/road.bin').readAsBytesSync().buffer.asByteData(),
        about,
      );
      final norths = RoadLine.parseNorth(
        File('${routeDir.path}/north.bin')
            .readAsBytesSync()
            .buffer
            .asByteData(),
        about,
      );
      final towns = TownInfo.parseList(
        File('${sampleDir.path}/towns.json').readAsStringSync(),
      );

      final sfTile = StreetTile.parse(
        44,
        -176,
        File('${sampleDir.path}/n/44_-176.st').readAsStringSync(),
        blBytes: File('${sampleDir.path}/n/44_-176.bl').readAsBytesSync(),
        towns: towns,
      );
      final sfGraph = StreetGraph.build(sfTile, highways: [south, ...norths]);
      expect(sfGraph.highwayGaps, isNotEmpty);
      expect(
        sfGraph.highwayGaps.any((g) => g.streetName.contains('Judah')),
        isTrue,
      );
      expect(sfGraph.endCaps, isNotEmpty);
      expect(sfGraph.busStops, isNotEmpty);

      final hmbTile = StreetTile.parse(
        48,
        -144,
        File('${sampleDir.path}/n/48_-144.st').readAsStringSync(),
        blBytes: File('${sampleDir.path}/n/48_-144.bl').readAsBytesSync(),
        towns: towns,
      );
      final hmbGraph = StreetGraph.build(hmbTile, highways: [south, ...norths]);
      expect(hmbGraph.highwayGaps, isNotEmpty);
      expect(hmbGraph.signals.any((s) => s.isHighway), isTrue);
    }, skip: !hasRoute);
  });
}
