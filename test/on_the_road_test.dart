@Tags(['route'])
library;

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
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';

import 'ground_fit_test.dart' show RealGround, loadRoads;

/// Real road, real ground, real rails: where the tyres are drawn, and what
/// happens when the car leaves the lane.
void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  final skip = File('$dir/road.json').existsSync() ? false : 'needs route_data';
  late RoadLine south;
  late List<RoadLine> norths, roads;
  late RealGround ground;
  late RoadFeatures features;
  setUpAll(() {
    if (skip != false) return;
    (south, norths) = loadRoads(dir);
    roads = [south, ...norths];
    ground = RealGround(dir, roads);
    features = RoadFeatures.fromJson(
      jsonDecode(File('$dir/features.json').readAsStringSync())
          as Map<String, dynamic>,
      road: south,
    )..neighbours = norths;
  });

  test(
    'the Marin drive crosses one deck and both directions share MacArthur',
    () {
      final start = features.placeNamed('Vista Point');
      final mid = features.placeNamed('Golden Gate Bridge');
      final bridge = features.bridges.all.first;
      expect(bridge.start, start.s);
      expect(bridge.movableMedian, isTrue);
      expect(bridge.medianColor, 'yellow');
      expect(bridge.midspan, mid.s);
      expect(bridge.towers, hasLength(2));
      expect(bridge.towers.first + bridge.towers.last, 2 * mid.s);
      final deck = south.at(mid.s);
      expect(deck.divided, isFalse);
      expect((deck.lanesSouth, deck.lanesNorth), (3, 3));
      final pin = features.placeNamed('Alcatraz');
      final view = south.at(pin.s);
      expect(
        (pin.position! - view.position).dot(view.right).abs(),
        greaterThan(1000),
      );

      final tunnel = features.tunnels.all.first as RoadTunnel;
      final half = (tunnel.start + tunnel.end) / 2;
      final p = south.at(half);
      final other = norths.first;
      final q = other.at(other.project(p.position.x, p.position.z));
      expect((p.kind, q.kind), (RoadKind.tunnel, RoadKind.tunnel));
      expect((p.lanesSouth, q.lanesSouth), (2, 2));
      expect(
        (q.position - p.position).dot(p.right) / 2,
        closeTo(tunnel.centreOffset, .5),
      );
      expect(tunnel.end, lessThan(features.placeNamed('Lake Street').s));
    },
    skip: skip,
  );

  // The bottom of each tyre as player_car_view.dart places it.
  Iterable<V3> tyres(CarState c) sync* {
    const radius = .37043, track = .9478;
    for (var i = 0; i < 4; i++) {
      final hub = V3(
        i.isEven ? -track : track,
        -Car.comHeight + radius + c.wheels[i].compression - Car.droop,
        i < 2 ? -1.35 : 1.35,
      );
      yield c.position + Autopilot.rotate(c, hub) + const V3(0, -radius, 0);
    }
  }

  test(
    'tyres are drawn on the road while driving',
    () {
      final report = <String>[];
      for (final (place, offset) in const [
        ('Vista Point', 20.0),
        ('Golden Gate Bridge', 0.0),
        ('Presidio', -500.0),
        ('MacArthur Tunnel', -150.0),
        ('Lake Street', 300.0),
        ('Sharp Park', -4000.0),
        ('Pacifica', -1508.0),
        ('Half Moon Bay', 104.0),
        ('Santa Cruz', -816.0),
        ('Seaside', -3624.0),
        ('Rocky Creek Bridge', -456.0),
        ('McWay Falls', -8216.0),
        ('Gorda', 4580.0),
        ('Piedras Blancas', -3228.0),
      ]) {
        final from = features.placeNamed(place).s + offset;
        final surface = DriveSurface(roads, ground), car = Car(surface);
        final pilot = Autopilot(south);
        var s = from, high = 0.0, deep = 0.0, n = 0, bad = 0;
        final p = south.at(s);
        car.reset(
          p.position + p.right * Autopilot.laneCentre(p),
          p.heading,
          speed: 15,
        );
        final look = DriveSurface(roads, ground);
        for (var i = 0; i < 100 * 70; i++) {
          car.step(1 / 100, pilot.update(1 / 100, car.state, s));
          s = south.project(
            car.state.position.x,
            car.state.position.z,
            hint: s,
          );
          if (i < 100) continue;
          for (final t in tyres(car.drawn)) {
            final gap = t.y - look.sample(t.x, t.z, t.y).height;
            high = math.max(high, gap);
            deep = math.max(deep, -gap);
            n++;
            if (gap.abs() > .03) bad++;
          }
        }
        report.add(
          '$place: highest ${(high * 100).toStringAsFixed(1)} cm, deepest ${(deep * 100).toStringAsFixed(1)} cm, off by more than 3 cm ${(100 * bad / n).toStringAsFixed(2)}% of the time',
        );
        expect(high, lessThan(.08), reason: report.last);
        expect(deep, lessThan(.08), reason: report.last);
        expect(bad / n, lessThan(.01), reason: report.last);
      }
      // ignore: avoid_print
      print(report.join('\n'));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'swerving anywhere on the route ends at something solid or on the ground',
    () {
      final random = math.Random(4), seen = <Solid, int>{}, wrong = <String>[];
      var tries = 0, through = 0;
      for (var k = 0; k < 420; k++) {
        final s = 200 + (south.length - 600) * (k + random.nextDouble()) / 420;
        final p = south.at(s), side = k.isEven ? 1 : -1;
        final contacts = Collisions(
          south,
          features,
          [],
          others: [
            for (final n in norths) (n, RoadFeatures()..neighbours = roads),
          ],
        );
        final car = Car(DriveSurface(roads, ground));
        final angle = (8 + random.nextDouble() * 40) * math.pi / 180;
        car.reset(
          p.position + p.right * Autopilot.laneCentre(p),
          p.heading + side * angle,
          speed: 12 + random.nextDouble() * 30,
        );
        var at = s;
        Solid? first;
        tries++;
        for (var i = 0; i < 60 * 4; i++) {
          contacts.step(car, at, 1 / 60, const DriveInput(throttle: .3));
          at = south.project(
            car.state.position.x,
            car.state.position.z,
            hint: at,
          );
          if (contacts.hit != null) {
            seen[contacts.hit!] = (seen[contacts.hit!] ?? 0) + 1;
          }
          if (contacts.hit != null && contacts.hit != Solid.marker) {
            first ??= contacts.hit;
          }
          final c = car.state.position;
          final g = ground.height(c.x, c.z);
          final q = south.at(at), off = (c - q.position).dot(q.right);
          final deck = q.kind == RoadKind.bridge || q.kind == RoadKind.tunnel;
          if (!c.y.isFinite ||
              (!deck && g != null && c.y < g - .35 && off.abs() > 12)) {
            wrong.add(
              'km ${(s / 1000).toStringAsFixed(2)}: ${(g! - c.y).toStringAsFixed(1)} m under the ground',
            );
            break;
          }
          if (car.state.velocity.length > 75) {
            wrong.add(
              'km ${(s / 1000).toStringAsFixed(2)}: thrown at ${car.state.velocity.length.round()} m/s after $first',
            );
            break;
          }
          // Past a wall that stands here is a wall that was driven through.
          if (off * side > 0 && first == null && !deck) {
            final wide = side > 0 ? Pavement.of(q).right : -Pavement.of(q).left;
            final rail = features
                .railsFor(south)
                .within(at - .01, at + .01)
                .any((r) => r.side == side);
            if (rail &&
                off * side > wide + .6 &&
                off * side < wide + 1.4 &&
                (c.y - q.position.y).abs() < 1.2) {
              final before = features
                  .railsFor(south)
                  .within(at - 25, at - 24)
                  .any((r) => r.side == side);
              if (before) {
                through++;
                wrong.add(
                  'km ${(at / 1000).toStringAsFixed(2)}: through the rail',
                );
                break;
              }
            }
          }
        }
      }
      // ignore: avoid_print
      print(
        '$tries swerves, contacts by kind $seen, through a rail $through, wrong ${wrong.length}: ${wrong.take(8)}',
      );
      expect(wrong, isEmpty);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
