@Tags(['route'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/core/solids.dart';
import 'package:highway1/game/collisions.dart';
import 'package:highway1/world/landmark_blocks.dart';
import 'package:highway1/world/clearance.dart';
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/car/driver_assist.dart';

import 'ground_fit_test.dart' show RealGround, loadRoads;

void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  if (!File('$dir/road.json').existsSync()) {
    test('the first seconds of a drive', () {}, skip: 'needs route_data');
    return;
  }
  final (south, norths) = loadRoads(dir);
  final roads = [south, ...norths];
  final surface = DriveSurface(roads, RealGround(dir, roads));
  final features = RoadFeatures.parse(
    File('$dir/features.json').readAsStringSync(),
    road: south,
  )..neighbours = norths;
  final contacts = Collisions(
    south,
    features,
    [],
    others: [for (final r in norths) (r, RoadFeatures()..neighbours = roads)],
  );
  const assets = 'assets/world/landmarks';
  final site = jsonDecode(
    File('$assets/sites.json').readAsStringSync(),
  )['gate'];
  final gate = GateAlignment(south, V3(site['x'], 0, site['z']));
  final stream = LandmarkBlocks(
    ByteData.sublistView(File('$assets/gate0.bin').readAsBytesSync()),
  );
  for (final block in stream.read(
    gate.place,
    gate: gate,
    features: features,
    clearance: Clearance(roads, features),
  )) {
    contacts.buildings.add(gate, block);
  }
  final start = features.placeNamed('Vista Point').s;
  test('someone new who only presses the accelerator stays on the road', () {
    expect(contacts.buildings.length, greaterThan(0));
    for (final offset in [8.0, 40.0, 80.0, 120.0]) {
      final from = start + offset;
      final car = Car(surface), p = south.at(from), assist = DriverAssist();
      car.reset(p.position + p.right * Autopilot.laneCentre(p), p.heading);
      var s = from;
      for (var i = 0; i < 60 * 10; i++) {
        final at = south.at(s);
        contacts.step(
          car,
          s,
          1 / 60,
          assist.update(
            1 / 60,
            const DriveInput(throttle: 1),
            car.state,
            road: at,
          ),
        );
        contacts.blows.forEach(car.damage.take);
        expect(car.damage.total, 0, reason: '$from at $s: ${contacts.hit}');
        s = south.project(car.state.position.x, car.state.position.z, hint: s);
        final here = south.at(s);
        final off =
            (car.state.position - here.position).dot(here.right) -
            Autopilot.laneCentre(here);
        // Fast, hands off the wheel: it may run wide, but not off the road.
        final edge = here.rightLanes - Autopilot.laneCentre(here);
        final at5 = i < 60 * 5;
        expect(off.abs(), lessThan(at5 ? 1 : edge + 2.2), reason: '$from, $i');
      }
    }
  });

  test('scraping concrete or steel never catches a joint', () {
    final barrier = features
        .mediansFor(south)
        .all
        .firstWhere((r) => r.length > 140);
    final rail = features
        .railsFor(south)
        .all
        .firstWhere(
          (r) =>
              r.length > 160 &&
              !south.at(r.start + 60).divided &&
              south.at(r.start + 60).kind == RoadKind.open,
        );
    final tunnel = features.tunnels.all.firstWhere(
      (r) => r.name.contains('Lantos'),
    );
    final bixby = features.bridges.all.firstWhere(
      (r) => r.name.contains('Bixby'),
    );
    for (final (begin, side, kind) in [
      (start + 68, 1, Solid.bridge),
      (bixby.start + 20, 1, Solid.bridge),
      (tunnel.start + 40, -1, Solid.tunnel),
      (barrier.start + 24, -1, Solid.divider),
      (rail.start + 30, rail.side, Solid.rail),
    ]) {
      for (final mph in [20, 40, 60, 80]) {
        for (var from = begin; from < begin + 75; from += 3) {
          final p = south.at(from), pave = Pavement.of(p);
          final face =
              (side < 0 ? -pave.left : pave.right) +
              (kind == Solid.tunnel
                  ? .8
                  : kind == Solid.bridge
                  ? .02
                  : 0);
          final speed = mph * .44704;
          final car = Car(surface)
            ..reset(
              p.position + p.right * (side * (face - 1.02)),
              p.heading + side * .052,
              speed: speed,
            );
          var s = from, hit = false;
          for (var i = 0; i < 18; i++) {
            final before = car.state.velocity;
            contacts.step(car, s, 1 / 60, const DriveInput(throttle: .25));
            contacts.blows.forEach(car.damage.take);
            hit |= contacts.hit == kind;
            final pos = car.state.position;
            s = south.project(pos.x, pos.z, hint: s);
            final here = south.at(s);
            final why = '$kind $mph mph at $s, ${contacts.hit}';
            expect(car.damage.total, 0, reason: why);
            expect(car.state.speed, greaterThan(speed * .70), reason: why);
            // The road can turn away after contact. Test the impulse itself.
            if (contacts.hit != null) {
              final away = -here.right.dot(car.state.velocity) * side;
              expect(away, lessThan(1.5), reason: why);
              expect(
                (before - car.state.velocity).length,
                lessThan(3),
                reason: why,
              );
            }
          }
          expect(hit, isTrue, reason: '$kind at $from');
        }
      }
    }
  });
}
