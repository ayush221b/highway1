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
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/car/damage.dart';
import 'package:highway1/sim/traffic/traffic_system.dart';

import 'ground_fit_test.dart' show loadRoads, RealGround;

void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  final about = File('$dir/road.json');
  final route = about.existsSync()
      ? RoadFeatures.parse(File('$dir/features.json').readAsStringSync())
      : previewRoute;
  final legs = chapters(route);
  group('Story mode on Highway 1', () {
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

    test(
      'each leg uses the right stretch and takes 3–6 minutes at the limit',
      () {
        double place(String name) =>
            features.places.firstWhere((p) => p.name == name).s;
        expect(legs.first.end, place('Pacifica'));
        expect(legs[1].start, legs.first.end);
        final tunnel = features.tunnels.all.singleWhere(
          (t) => t.name.contains('Lantos'),
        );
        expect(tunnel.start, greaterThan(legs[1].start));
        expect(tunnel.end, lessThan(legs[1].end));
        expect(legs[2].start, place('El Granada'));
        expect(legs[2].end, place('Half Moon Bay'));
        expect(legs[3].end, place('Pigeon Point'));
        expect(legs[4].end, place('Santa Cruz'));
        expect(legs[5].start, place('Moss Landing'));
        expect(legs[5].end, place('Castroville'));
        expect(legs[5].end, lessThan(place('Monterey')));
        expect(legs[6].start, place('Garrapata Creek Bridge'));
        expect(legs[6].end, place('Bixby Creek Bridge'));
        final bixby = features.bridges.all.singleWhere(
          (b) => b.name.contains('Bixby'),
        );
        expect(bixby.start, greaterThan(legs[6].end));
        expect(bixby.end, legs[6].photoHere);
        expect(legs[7].end, place('Big Sur Village'));
        expect(legs[8].end, place('Ragged Point'));
        expect(legs.last.end, place('Hearst Castle Road') - 100);
        expect(legs.last.end, lessThan(road.length - 70));
        var previous = 0.0;
        var totalSeconds = 0.0;
        for (final leg in legs) {
          expect(leg.start, greaterThanOrEqualTo(previous));
          previous = leg.end;
          var seconds = 0.0;
          for (var s = leg.start; s < leg.end; s += road.step) {
            seconds += road.step / road.at(s).speedLimit;
          }
          expect(seconds, inInclusiveRange(180, 360), reason: leg.title);
          totalSeconds += seconds;
        }
        // Allow time for each animated connection and both photo stops.
        expect(totalSeconds + legs.length * 3 + 120, lessThan(3600));
      },
    );

    for (final (i, leg) in legs.indexed) {
      test('autopilot drives ${leg.title}', () {
        final journey = Journey(route: route, times: List.filled(i, 300.0))
          ..start(i);
        final car = Car(DriveSurface(roads, ground));
        final pilot = Autopilot(road);
        final traffic = TrafficSystem(TrafficRoad(road))
          ..density = .5
          ..teleport(leg.start);
        final contacts = Collisions(road, features, [traffic]);
        final damage = CarDamage();
        var s = leg.start;
        final p = road.at(s);
        car.reset(p.position + p.right * Autopilot.laneCentre(p), p.heading);
        const dt = 1 / 60;
        while (s < leg.end &&
            journey.state == LegState.running &&
            journey.seconds < 420) {
          contacts.step(car, s, dt, pilot.update(dt, car.state, s));
          contacts.blows.forEach(damage.take);
          final state = car.state;
          s = road.project(state.position.x, state.position.z, hint: s);
          traffic.update(dt, state, s);
          journey.tick(
            dt,
            s: s,
            speed: state.speed,
            hour: leg.hourAt(journey.seconds + dt),
            damage: damage.total,
            hit: contacts.hit == null ? null : state.impact,
          );
        }
        expect(
          journey.state,
          leg.photoHere == null ? LegState.done : LegState.running,
          reason: 'at $s after ${journey.seconds}s: ${journey.reason}',
        );
        expect(s, greaterThanOrEqualTo(leg.end));
        // ignore: avoid_print
        print('${leg.title} took ${journey.seconds.round()} seconds');
      });
    }
  }, skip: about.existsSync() ? false : 'needs route_data');
}
