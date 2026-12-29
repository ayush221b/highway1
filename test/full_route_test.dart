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
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';

/// No ground at all beside the road: leaving the pavement means falling.
class _Nothing implements OpenGround {
  @override
  double? height(double x, double z) => null;
  @override
  V3 normal(double x, double z) => const V3(0, 1, 0);
  @override
  SurfaceKind kind(double x, double z) => SurfaceKind.dirt;
}

void main() {
  final dir = Directory(Platform.environment['ROUTE'] ?? 'route_data');
  final about = File('${dir.path}/road.json');
  test(
    'the car drives itself from Vista Point to Hearst Castle',
    () {
      final json = jsonDecode(about.readAsStringSync()) as Map<String, dynamic>;
      final road = RoadLine.parse(
        File('${dir.path}/road.bin').readAsBytesSync().buffer.asByteData(),
        json,
      );
      final surface = DriveSurface([road], _Nothing());
      final car = Car(surface), pilot = Autopilot(road);
      final route = RoadFeatures.parse(
        File('${dir.path}/features.json').readAsStringSync(),
        road: road,
      );
      var s = route.placeNamed('Vista Point').s + 20,
          time = 0.0,
          stalls = 0.0,
          worst = 0.0,
          worstAt = 0.0;
      var bumps = 0, side = 0.0;
      final start = road.at(s);
      final at = start.position + start.right * Autopilot.laneCentre(start);
      car.reset(V3(at.x, at.y + .5, at.z), start.heading);
      const dt = 1 / 60;
      final problems = <String>[];
      while (s < road.length - 80 && time < 60000) {
        final input = pilot.update(dt, car.state, s);
        car.step(dt, input);
        s = road.project(car.state.position.x, car.state.position.z, hint: s);
        time += dt;
        final p = road.at(s);
        final off = (car.state.position - p.position).dot(p.right);
        final miss = (off - Autopilot.laneCentre(p)).abs();
        if (miss > worst) {
          worst = miss;
          worstAt = s;
        }
        side = math.max(
          side,
          car.state.speed * car.state.speed * p.curvature.abs(),
        );
        if (miss > 1.6 &&
            problems.length < 12 &&
            (problems.isEmpty ||
                !problems.last.endsWith(
                  'km ${(s / 1000).toStringAsFixed(1)}',
                ))) {
          problems.add(
            '${miss.toStringAsFixed(1)} m wide at ${(car.state.speed * 2.237).round()} mph, km ${(s / 1000).toStringAsFixed(1)}',
          );
        }
        if (!car.state.wheels.any((w) => w.grounded)) bumps++;
        stalls = car.state.speed < 1 ? stalls + dt : 0;
        final above = car.state.position.y - p.position.y;
        if (stalls > 20 || above.abs() > 6 || !car.state.position.y.isFinite) {
          fail(
            'stopped at ${(s / 1000).toStringAsFixed(2)} km: speed ${car.state.speed}, ${above.toStringAsFixed(1)} m above the road, $problems',
          );
        }
      }
      // ignore: avoid_print
      print(
        '${(s / 1609.34).toStringAsFixed(1)} miles in ${(time / 3600).toStringAsFixed(2)} h, widest ${worst.toStringAsFixed(2)} m at km ${(worstAt / 1000).toStringAsFixed(1)}, airborne ${(bumps / 60).toStringAsFixed(1)} s, side pull ${(side / 9.81).toStringAsFixed(2)} g\n${problems.join('\n')}',
      );
      expect(s, greaterThan(road.length - 100));
      expect(worst, lessThan(1.6));
      expect(bumps / 60, lessThan(2));
    },
    skip: about.existsSync() ? false : 'needs route_data',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
