import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/lamps.dart';
import 'package:highway1/world/cars/wheel_marks.dart';
import 'package:highway1/world/landmarks.dart';
import 'package:highway1/world/roadside/placement.dart';
import 'package:highway1/world/roadside/tunnel.dart';

import 'ground_fit_test.dart' show loadRoads;

/// Lamps on both sides of a street towards +z, side streets with their own,
/// and houses' width between them.
List<Lamp> town() => [
  for (var z = -400.0; z < 1600; z += 35) ...[
    Lamp(V3(9, 8.8, z), LampKind.post),
    Lamp(V3(-9, 8.8, z + 11), LampKind.post),
    Lamp(V3(70, 8.8, z + 5), LampKind.post),
  ],
];

void main() {
  const ahead = V3(0, -.1, 1);

  test('the nearest lamps ahead are chosen, and no more than asked for', () {
    final field = LampField()..add('town', town());
    final pick = LampPick(12)
      ..choose(field.near(0, 100, LampPick.reach), const V3(0, 2, 100), ahead);
    expect(pick.length, 12);
    expect(pick.level(0), 1);
    for (var i = 1; i < pick.length; i++) {
      expect(pick.level(i), lessThanOrEqualTo(pick.level(i - 1)));
    }
    final along = [for (var i = 0; i < 12; i++) pick[i].at.z - 100];
    expect(along.reduce(math.max), greaterThan(90));
    expect(along.reduce(math.min), greaterThan(-60));
    expect(
      [for (var i = 0; i < 12; i++) pick[i].at.x].where((x) => x < 20).length,
      greaterThan(7),
    );
  });

  for (final (name, pick) in [
    ('lamp', LampPick(12)),
    ('streak on a wet road', LampPick(8, behind: 5, beside: 1.8)),
  ]) {
    test('driving and turning never makes a $name jump', () {
      final field = LampField()..add('town', town());
      Map<Lamp, double> shine(V3 eye, V3 look) {
        pick.choose(field.near(eye.x, eye.z, LampPick.reach), eye, look);
        return {for (var i = 0; i < pick.length; i++) pick[i]: pick.level(i)};
      }

      var worst = 0.0, changes = 0;
      var last = shine(const V3(0, 2, 0), ahead);
      // 45 mph and a slow bend, 60 frames a second.
      for (var i = 1; i < 2400; i++) {
        final a = math.sin(i / 300) * .5;
        final now = shine(
          V3(math.sin(i / 200) * 3, 2, i * .335),
          V3(math.sin(a), 0, math.cos(a)),
        );
        for (final lamp in {...last.keys, ...now.keys}) {
          worst = math.max(worst, ((now[lamp] ?? 0) - (last[lamp] ?? 0)).abs());
        }
        if (now.keys.any((l) => !last.containsKey(l))) changes++;
        last = now;
      }
      expect(changes, greaterThan(20));
      // From dark to bright takes a lamp 25 frames or more, a streak 12.
      expect(worst, lessThan(pick.most == 12 ? .04 : .08));
    });
  }

  test('fewer lamps than places all shine, and fade in from afar', () {
    final lamp = Lamp(const V3(0, 9, 300), LampKind.bridge);
    final pick = LampPick(12);
    double at(double z) {
      pick.choose([lamp], V3(0, 2, z), ahead);
      return pick.length == 0 ? 0 : pick.level(0);
    }

    expect(at(0), 0);
    expect(at(45), inExclusiveRange(0, .01));
    expect(at(100), inExclusiveRange(.3, 1));
    expect(at(250), 1);
  });

  test('lamps go with the ground they stand on', () {
    final field = LampField()
      ..add('a', town())
      ..add('b', [Lamp(const V3(1, 9, 1), LampKind.lantern)]);
    field.drop('a');
    expect(field.near(0, 0, 200).single.kind, LampKind.lantern);
    field
      ..drop('a')
      ..drop('b');
    expect(field.near(0, 0, 200), isEmpty);
  });

  test('the light of sparks fades and does not go out at once', () {
    var shine = 1.0, frames = 0, step = 0.0;
    while (shine > 0) {
      final next = WheelMarks.afterglow(shine, 0, 1 / 60);
      step = math.max(step, shine - next);
      shine = next;
      frames++;
    }
    expect(frames, inInclusiveRange(15, 40));
    expect(step, lessThan(.12));
    expect(WheelMarks.afterglow(.2, 1.1, 1 / 60), 1.1);
  });

  final data = Platform.environment['ROUTE'] ?? 'route_data';
  final skip = File('$data/road.json').existsSync()
      ? false
      : 'needs route_data';

  test(
    'the light in a tunnel comes from where its lamps hang',
    () {
      final (south, norths) = loadRoads(data);
      final features = RoadFeatures.fromJson(
        jsonDecode(File('$data/features.json').readAsStringSync()),
        road: south,
      );
      for (final tunnel in features.tunnels.all) {
        final lamps = tunnelLamps(tunnel, south, norths);
        final rows = lamps.rows(0, south.length).toList();
        expect(rows.first, tunnel.start + 3);
        expect(rows.last, lessThan(tunnel.end));
        expect(rows.length, ((tunnel.end - tunnel.start - 3) / 6).ceil());
        expect(lamps.high, lessThan(tunnelCeiling(tunnel, south)));
        expect(lamps.aside, lessThan(lamps.radius));
        // The pavement's pattern starts again every 4096 m. A tunnel across
        // that seam would lose its light behind it.
        expect(tunnel.start % 4096 + tunnel.end - tunnel.start, lessThan(4096));
        if (lamps.north case (final s, final middle)?) {
          expect(middle.abs(), lessThan(lamps.radius));
          expect(s % 4096 + tunnel.end - tunnel.start, lessThan(4096));
        }
      }
      // Both directions share one bore under the Presidio.
      final short = features.tunnels.all.first;
      expect(tunnelLamps(short, south, norths).north, isNotNull);
    },
    tags: 'route',
    skip: skip,
  );

  test(
    'each direction at Devil\'s Slide drives through a bore of its own',
    () {
      final (south, norths) = loadRoads(data);
      final features = RoadFeatures.fromJson(
        jsonDecode(File('$data/features.json').readAsStringSync()),
        road: south,
      );
      final [shared, twin] = features.tunnels.all.toList();
      expect(otherBore(shared, south, norths), isNull);
      final (line, own) = otherBore(twin, south, norths)!;
      expect(own.end - own.start, closeTo(twin.end - twin.start, 30));
      // Hill on every side of it, and the other road well clear of it.
      final (:centre, :radius, rise: _, :pair) = tunnelBore(own, line);
      expect(pair, isTrue);
      for (var s = own.start; s < own.end; s += 20) {
        final p = line.at(s), at = p.position;
        expect(p.kind, RoadKind.tunnel, reason: 'at $s');
        expect(p.edge(-1), greaterThan(centre - radius), reason: 'at $s');
        expect(p.edge(1), lessThan(centre + radius), reason: 'at $s');
        final q = south.at(south.project(at.x, at.z)).position;
        expect((q - at).length, greaterThan(2 * radius + 3), reason: 'at $s');
      }
      final lamps = tunnelLamps(twin, south, norths);
      expect(lamps.north, (own.start, centre));
    },
    tags: 'route',
    skip: skip,
  );

  test(
    'the bridge has its lamps above both edges of the road',
    () {
      final (south, _) = loadRoads(data);
      final site = (jsonDecode(
        File('assets/world/landmarks/sites.json').readAsStringSync(),
      ) as Map<String, dynamic>)['gate'];
      final gate = GateAlignment(
        south,
        V3((site['x'] as num).toDouble(), 0, (site['z'] as num).toDouble()),
      );
      final lamps = gate.lamps.toList();
      expect(lamps.length, 88);
      for (final lamp in lamps) {
        final p = south.at(south.project(lamp.at.x, lamp.at.z));
        expect(lamp.at.y - p.position.y, inInclusiveRange(6, 10));
        expect((lamp.at - p.position).dot(p.right).abs(), lessThan(14));
      }
    },
    tags: 'route',
    skip: skip,
  );
}
