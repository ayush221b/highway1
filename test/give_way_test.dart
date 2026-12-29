import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/world/clearance.dart';
import 'package:highway1/world/street/cross_traffic.dart';
import 'package:highway1/world/street/signal_controller.dart';
import 'package:highway1/world/street/street_graph.dart';

import 'support/street_scene.dart';

/// Side roads at real places, with through traffic at full speed both ways
/// that never brakes. On a first drive to Pigeon Point a car stood with its
/// nose in the lane, where the map ends the side road.
void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  final have = File('$dir/towns.json').existsSync();
  final places = {
    'Pigeon Point': (79490.0, true),
    'Pigeon Point Road': (80842.0, true),
    'Half Moon Bay': (48300.0, false),
    '19th Avenue': (9300.0, false),
    'Carmel': (198530.0, false),
    'Pacifica': (27520.0, false),
  };
  late final scene = StreetScene(dir);

  for (final MapEntry(key: name, value: (at, rural)) in places.entries) {
    test('side roads give way: $name', () {
      final road = scene.roads.first, p = road.at(at).position;
      scene.load(((p.x / 1024).floor(), (p.z / 1024).floor()));
      final signals = SignalController();
      for (final g in scene.graphs.values) {
        signals.addTile(g.tile, g.signals);
      }
      final clearance = scene.clearance;
      bool inLane(TrafficCar c) {
        final dir = V3(math.sin(c.heading), 0, -math.cos(c.heading));
        return [-.5, 0.0, .5].any(
          (k) => !clearance.canStand(
            Footprint(c.position + dir * (c.length * k), .5, 1.2),
            highwayOnly: true,
          ),
        );
      }

      var stood = 0.0, longest = 0.0, crossed = 0, hits = 0, seen = 0;
      for (var seed = 1; seed <= 6; seed++) {
        final rng = math.Random(seed);
        final cross = CrossTraffic(maxCars: 18, seed: seed)
          ..highwayClear = ((p, r) =>
              clearance.canStand(Footprint(p, r, 1.2), highwayOnly: true))
          ..rebuild(scene.graphs.values);
        final highway = <(TrafficCar, double, int)>[];
        var next = [0.0, 0.0];
        final waits = <int, double>{};
        final inside = <int>{};
        for (var i = 0; i < 90 * 20; i++) {
          final t = i * .05;
          for (final side in [0, 1]) {
            if (t < next[side]) continue;
            next[side] = t + 3 + rng.nextDouble() * 14;
            highway.add((TrafficCar(i * 2 + side, 0, 0, 4.7), t, side));
          }
          highway.removeWhere((h) => t - h.$2 > 26);
          for (final (car, since, side) in highway) {
            final south = side == 0, s = at + (south ? -1 : 1) * 280;
            _put(car, road, s + (south ? 1 : -1) * 22 * (t - since), south);
          }
          final cars = [for (final h in highway) h.$1];
          final player = CarState()..position = p + const V3(0, 400, 0);
          cross.update(
            .05,
            player,
            t,
            signals,
            (x, z) =>
                scene.surface.sample(x, z, scene.ground.height(x, z) ?? 0),
            focus: p,
            highway: cars,
            priority: PriorityPath.through(player, p, highway: cars),
          );
          for (final c in cross.cars) {
            seen++;
            if (inLane(c)) {
              inside.add(c.id);
              if (c.speed < .4) {
                stood += .05;
                final w = waits[c.id] = (waits[c.id] ?? 0) + .05;
                longest = math.max(longest, w);
              }
            } else {
              if (inside.remove(c.id)) crossed++;
              waits.remove(c.id);
            }
            for (final h in cars) {
              // Signals hold real traffic. This traffic only tests give-way.
              if (rural && xzDist(h.position, c.position) < 2.4) hits++;
            }
          }
        }
      }
      // ignore: avoid_print
      print(
        '$name: seen $seen, crossed $crossed, stood in a lane '
        '${stood.toStringAsFixed(1)} s, longest ${longest.toStringAsFixed(1)} s, hits $hits',
      );
      expect(seen, greaterThan(100));
      expect(longest, lessThan(.7), reason: 'standing in the highway');
      expect(hits, 0);
    }, skip: have ? null : 'needs route_data/');
  }

  test('nobody drives round the yard on the cliff at the tunnel', () {
    final road = scene.roads.first, p = road.at(32700).position;
    scene.load(((p.x / 1024).floor(), (p.z / 1024).floor()));
    final clearance = scene.clearance;
    final cross = CrossTraffic(maxCars: 18, seed: 1)
      ..highwayClear = ((p, r) =>
          clearance.canStand(Footprint(p, r, 1.2), highwayOnly: true))
      ..rebuild(scene.graphs.values);
    for (var i = 0; i < 600; i++) {
      cross.update(
        .05,
        CarState()..position = p + const V3(0, 400, 0),
        i * .05,
        SignalController(),
        (x, z) => scene.surface.sample(x, z, scene.ground.height(x, z) ?? 0),
        focus: p,
      );
      expect(cross.cars.where((c) => xzDist(c.position, p) < 120), isEmpty);
    }
  }, skip: have ? null : 'needs route_data/');
}

void _put(TrafficCar car, RoadLine road, double s, bool south) {
  final p = road.at(s.clamp(0, road.length));
  final x = south
      ? p.rightLanes - p.laneWidth / 2
      : p.leftLanes + p.laneWidth / 2;
  car
    ..position = p.position + p.right * x
    ..heading = p.heading + (south ? 0 : math.pi)
    ..speed = 22
    ..southbound = south;
}
