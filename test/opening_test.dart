@Tags(['route'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/game/opening.dart';
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/world/regions.dart';

import 'ground_fit_test.dart' show RealGround, loadRoads;

void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  test('the opening can be filmed on the real coast', () {
    final (south, norths) = loadRoads(dir);
    final roads = [south, ...norths];
    final ground = RealGround(dir, roads);
    final features = RoadFeatures.fromJson(
      jsonDecode(File('$dir/features.json').readAsStringSync())
          as Map<String, dynamic>,
      road: south,
    );
    final bridge = features.bridges.all.firstWhere(
      (b) => b.name.contains('Bixby'),
    );
    final film = Opening(south, features);

    expect(Opening.length, inInclusiveRange(50.0, 60.0));
    expect(Opening.cuts.length, 19);
    expect(Opening.places.length, Opening.cuts.length);
    expect(Opening.places.toSet().length, 7);
    final redwoodDur = Opening.cuts[13] - Opening.cuts[12];
    expect(redwoodDur, inInclusiveRange(2.5, 4.0));

    final surface = DriveSurface(roads, ground), car = Car(surface);
    final pilot = Autopilot(south), wrong = <String>[], notes = <String>[];
    final visited = <int>{};
    final shotDistances = <int, double>{};
    var s = 0.0, shot = -1, clearest = double.infinity, prevHour = -1.0;
    V3? eye, moved;
    const dt = 1 / 60;
    for (var i = 0; i * dt < Opening.length; i++) {
      final t = i * dt;
      if (film.advance(t) case (final at, final speed)?) {
        s = at;
        final p = south.at(s);
        surface.lost();
        car.reset(
          p.position + p.right * Autopilot.laneCentre(p),
          p.heading,
          speed: speed,
        );
        eye = moved = null;
      }
      car.step(dt, pilot.update(dt, car.state, s));
      s = south.project(car.state.position.x, car.state.position.z, hint: s);
      final now = film.shot(car.drawn), n = film.shotAt(t);
      visited.add(n);
      void bad(String what) {
        if (wrong.length < 20) {
          wrong.add('${t.toStringAsFixed(2)} s, shot $n: $what');
        }
      }

      // 0. Time of day runs monotonically forward from dawn to dusk.
      if (now.hour < prevHour - 1e-6) {
        bad(
          'time of day jumped backward (${prevHour.toStringAsFixed(2)} -> ${now.hour.toStringAsFixed(2)})',
        );
      }
      prevHour = now.hour;

      // 1. Ground loaded under car and camera.
      final carG = ground.height(car.state.position.x, car.state.position.z);
      final eyeG = ground.height(now.eye.x, now.eye.z);
      if (carG == null) bad('ground not loaded under car');
      if (eyeG == null) bad('ground not loaded under camera');

      // 2. Car stays on the road.
      final roadPt = south.at(s);
      final lateral = (car.state.position - roadPt.position).dot(roadPt.right);
      if (lateral < -roadPt.laneWidth - roadPt.shoulder - 2 ||
          lateral > roadPt.rightLanes + roadPt.shoulder + 1.5) {
        bad('car off road (${lateral.toStringAsFixed(2)} m)');
      }

      // 3. Camera above ground (allowing bridge decks & tunnel interiors).
      final g = math.max(0.0, eyeG ?? 0.0);
      final eyeRoad = south.at(south.project(now.eye.x, now.eye.z, hint: s));
      final overDeck =
          eyeRoad.kind == RoadKind.bridge &&
          (now.eye - eyeRoad.position).dot(eyeRoad.right).abs() < 16;
      final inTunnel =
          eyeRoad.kind == RoadKind.tunnel &&
          (now.eye - eyeRoad.position).dot(eyeRoad.right).abs() < 8;
      if (inTunnel) {
        if (now.eye.y < eyeRoad.position.y + .15 ||
            now.eye.y > eyeRoad.position.y + 6.8) {
          bad(
            'camera ${(now.eye.y - eyeRoad.position.y).toStringAsFixed(2)} m above tunnel floor',
          );
        }
      } else if (!overDeck) {
        clearest = math.min(clearest, now.eye.y - g);
        if (now.eye.y < g + .12) {
          bad('camera ${(now.eye.y - g).toStringAsFixed(2)} m over the ground');
        }
      } else if (now.eye.y < eyeRoad.position.y + .15) {
        bad(
          'camera ${(now.eye.y - eyeRoad.position.y).toStringAsFixed(2)} m over bridge deck',
        );
      }

      // 4. Camera outside the car unless it is an interior shot.
      final dist = (now.eye - car.state.position).length;
      if (now.inside) {
        if (dist > 1.2) {
          bad(
            'interior camera too far from car (${dist.toStringAsFixed(2)} m)',
          );
        }
      } else if (dist < 1.2) {
        bad('camera inside the car (${dist.toStringAsFixed(2)} m)');
      }

      // 5. Smooth camera movement without jolts.
      if (eye != null) {
        final step = (now.eye - eye) * (1 / dt);
        if (moved != null && (step - moved).length > 3.5) {
          bad('camera jolts ${(step - moved).length.toStringAsFixed(1)} m/s');
        }
        moved = step;
      }
      eye = now.eye;

      // 6. Nothing solid between the lens and what it films.
      if (n > 0 && !now.inside) {
        for (var k = .08; k < .9; k += .04) {
          final v = now.eye + (now.target - now.eye) * k;
          final h = ground.height(v.x, v.z);
          final p = south.at(south.project(v.x, v.z, hint: s));
          final deck =
              p.kind == RoadKind.bridge &&
              (v - p.position).dot(p.right).abs() < 16;
          final portal =
              p.kind == RoadKind.tunnel ||
              (p.s > film.tunnelEnd - 40 && p.s < film.tunnelEnd + 20);
          if (h != null && !deck && !portal && v.y < h - .05) {
            bad(
              'ground ${(h - v.y).toStringAsFixed(1)} m in the way at ${(k * 100).round()}%',
            );
            break;
          }
        }
      }

      if (n == 12) {
        final r = RegionSample.at(now.eye.x, now.eye.z, now.eye.y);
        if (r.redwoodCanyon < 0.9) {
          bad(
            'redwood shot outside redwood canyon (${r.redwoodCanyon.toStringAsFixed(2)})',
          );
        }
        if (eyeG != null && now.eye.y - eyeG > 3.5) {
          bad(
            'redwood camera too high (${(now.eye.y - eyeG).toStringAsFixed(2)} m)',
          );
        }
      }

      if (n != shot) {
        shot = n;
        shotDistances[n] = dist;
        notes.add(
          'shot ${n.toString().padLeft(2)} (place ${Opening.places[n]}): '
          'car ${s.toStringAsFixed(0)}, eye ${now.eye.y.toStringAsFixed(1)} up, '
          '${dist.toStringAsFixed(1)} m from car, fov ${now.fov.toStringAsFixed(0)}',
        );
      }
      if ((t - Opening.titleAt).abs() < dt / 2) {
        notes.add(
          'title: car at ${s.toStringAsFixed(1)}, bridge ${bridge.start} to ${bridge.end}, '
          '${(car.state.speed * 2.237).round()} mph',
        );
        expect(s, inInclusiveRange(bridge.start + 10, bridge.end - 25));
      }
    }
    for (var i = 1; i < Opening.cuts.length; i++) {
      final a = shotDistances[i - 1]!, b = shotDistances[i]!;
      final ratio = math.max(a, b) / math.max(0.1, math.min(a, b));
      if (ratio < 1.8) {
        wrong.add(
          'shots ${i - 1} and $i too close in scale (${a.toStringAsFixed(1)} m vs ${b.toStringAsFixed(1)} m)',
        );
      }
    }
    // ignore: avoid_print
    print(
      '${notes.join('\n')}\nlowest camera ${clearest.toStringAsFixed(2)} m\n${wrong.join('\n')}',
    );
    expect(visited.length, Opening.cuts.length);
    expect(wrong, isEmpty);
    expect(film.over, isFalse);
    film.advance(Opening.length);
    expect(film.over, isTrue);
    expect(film.black, 1);
  }, skip: File('$dir/road.json').existsSync() ? false : 'needs route_data');
}
