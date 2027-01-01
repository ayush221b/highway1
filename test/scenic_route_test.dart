@Tags(['route'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/game/collisions.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/game/oncoming.dart';
import 'package:highway1/game/scenic.dart';
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/traffic/traffic_system.dart';

import 'ground_fit_test.dart' show loadRoads, RealGround;

void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  final there = File('$dir/road.json').existsSync();
  final drives = scenicDrives(
    there
        ? RoadFeatures.parse(File('$dir/features.json').readAsStringSync())
        : previewRoute,
  );
  group('Scenic drives on Highway 1', () {
    late RoadLine road;
    late RoadFeatures features;
    late List<RoadLine> roads;
    late RealGround ground;
    setUpAll(() {
      final (south, norths) = loadRoads(dir);
      road = south;
      roads = [road, ...norths];
      ground = RealGround(dir, roads);
      features = RoadFeatures.parse(
        File('$dir/features.json').readAsStringSync(),
        road: road,
      )..neighbours = norths;
    });

    test('each lies on the road, in order, and takes 3 to 12 minutes', () {
      var before = 0.0, all = 0.0;
      for (final d in drives) {
        expect(d.start, greaterThanOrEqualTo(before), reason: d.title);
        expect(d.length, inInclusiveRange(2400, 15000), reason: d.title);
        final seconds = 60.0 * d.minutes;
        expect(seconds, inInclusiveRange(120, 720), reason: d.title);
        all += seconds;
        before = d.end;
      }
      // About the best hour, and room to roll on after the last one.
      expect(before, lessThan(road.length - 300));
      expect(all, closeTo(3600, 300));
      expect({for (final d in drives) d.slug}, hasLength(drives.length));
    });

    for (final (i, drive) in drives.indexed) {
      test('autopilot drives ${drive.title}', () {
        final scenic = Scenic(features)..start(i, how: 'list', all: false);
        final car = Car(DriveSurface(roads, ground));
        final pilot = Autopilot(road);
        final traffic = TrafficSystem(TrafficRoad(road))
          ..density = .5
          ..teleport(drive.start);
        final contacts = Collisions(road, features, [traffic]);
        var s = drive.start, still = 0.0, longest = 0.0;
        final p = road.at(s);
        car.reset(p.position + p.right * Autopilot.laneCentre(p), p.heading);
        const dt = 1 / 60;
        while (!scenic.passed && scenic.seconds < 1000) {
          contacts.step(car, s, dt, pilot.update(dt, car.state, s));
          final state = car.state;
          s = road.project(state.position.x, state.position.z, hint: s);
          traffic.update(dt, state, s);
          scenic.tick(dt, s);
          still = state.speed.abs() < .5 ? still + dt : 0;
          if (still > longest) longest = still;
        }
        expect(scenic.passed, isTrue, reason: 'still at $s');
        expect(longest, lessThan(30), reason: 'stood still on the way');
        // The time in the list is one an easy driver really needs.
        final said = 60.0 * drive.minutes;
        // ignore: avoid_print
        print(
          '${drive.title}: ${(drive.length / 1000).toStringAsFixed(1)} km, '
          '${scenic.seconds.round()} s driven, ${said.round()} s in the list',
        );
        expect(scenic.seconds, closeTo(said, 40));
      });
    }
  }, skip: there ? false : 'needs route_data');
}
