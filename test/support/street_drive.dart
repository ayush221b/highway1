import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/game/collisions.dart';
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/world/cars/tyre_fit.dart';
import 'package:highway1/world/street/street_graph.dart';

import 'street_scene.dart';

const roads = {
  (44, -176): ['Irving Street', 'Kirkham Street'],
  (45, -173): ['Wawona Street', 'Vicente Street', 'Ocean Avenue'],
  (45, -174): [
    'Quintara Street',
    'Rivera Street',
    'Santiago Street',
    'Ulloa Street',
  ],
  (45, -175): ['Ortega Street', 'Pacheco Street'],
  (45, -178): [
    'California Street',
    'Clement Street',
    'Geary Boulevard',
    'Anza Street',
  ],
  (47, -145): ['Venice Boulevard'],
  (48, -143): ['Filbert Street', 'Poplar Street'],
  (48, -144): ['Kelly Avenue'],
  (48, -145): ['Grandview Boulevard', 'Spindrift Way', 'Kehoe Avenue'],
  (49, -141): ['Redondo Beach Road', 'Van Ness Avenue'],
  (49, -142): ['Wavecrest Road', 'Bernardo Avenue', 'Seymour Street'],
};

void main() {
  for (final hz in [120, 100, 60]) {
    driveAt(hz);
  }
}

void driveAt(int hz) {
  final scene = StreetScene(Platform.environment['ROUTE'] ?? 'route_data');
  final features = RoadFeatures.parse(
    File('${scene.dir}/features.json').readAsStringSync(),
    road: scene.roads.first,
  )..neighbours = scene.roads;
  final collisions = Collisions(
    scene.roads.first,
    features,
    [],
    others: [
      for (final r in scene.roads.skip(1))
        (r, RoadFeatures()..neighbours = scene.roads),
    ],
  );
  final asset = File('assets/world/cars/concept.bin').openSync();
  final size = ByteData.sublistView(asset.readSync(4))
      .getUint32(0, Endian.little);
  final header = jsonDecode(utf8.decode(asset.readSync(size)));
  asset.closeSync();
  final trips = <String, int>{};
  final failures = <String>[];
  final ends = <String>{};
  var crossings = 0, frames = 0, crests = 0;
  var jump = 0.0, sink = 0.0, travel = 0.0;
  void check(String name, Drive d) {
    frames += d.frames;
    crossings += d.fast;
    jump = math.max(jump, math.max(d.jump, d.body));
    sink = math.max(sink, d.under);
    travel = math.max(travel, d.travel);
    if (d.jump > .03 || d.body > .03 || d.under > .001 || d.hits.isNotEmpty) {
      failures.add(
        '$name: ${d.hits} step ${d.jump}, body ${d.body}, under ${d.under}, ${d.trace}',
      );
    }
  }

  for (final entry in roads.entries) {
    scene.load(entry.key);
    final graph = scene.graphs[entry.key]!;
    final r = scene.roads.first;
    for (final name in entry.value) {
      final side = name == 'Grandview Boulevard' || name == 'Spindrift Way'
          ? -1.0
          : 1.0;
      final options =
          <({V3 origin, V3 dir, double s, double width, double length})>[];
      for (final j in graph.tile.nodes) {
        if (!j.streetIndices.any(
          (i) =>
              i < graph.tile.streets.length && graph.tile.streets[i].isHighway,
        )) {
          continue;
        }
        final station = r.project(j.x, j.z);
        final p = r.at(station);
        if (xzDist(j.position, p.position) > 3) continue;
        for (final seg in graph.segments) {
          if (seg.street.name != name || seg.project(j.x, j.z).distSq > 2) {
            continue;
          }
          final along = side * seg.forward.dot(p.right);
          if (along.abs() < .4) continue;
          final dir = seg.forward * along.sign;
          final end = along > 0 ? seg.end : seg.start;
          final distance = (end - j.position).dot(dir);
          if (distance < 20) continue;
          options.add((
            origin: j.position,
            dir: dir,
            s: station,
            width: seg.street.halfWidth,
            length: distance,
          ));
        }
      }
      options.sort((a, b) => b.length.compareTo(a.length));
      if (options.isEmpty) {
        throw StateError("Missing Highway 1 turn into $name");
      }
      final path = options.first;
      final d = Drive(
        scene,
        collisions,
        path.origin,
        path.dir,
        path.s,
        header['track'],
        header['radius'],
        hz,
      );
      d.run(name, path.length, path.width);
      check(name, d);
      final town = graph.tile.town!.name;
      trips[town] = (trips[town] ?? 0) + 1;
    }
    for (final cap in graph.endCaps) {
      if (cap.kind != EndCapKind.turnaround) continue;
      for (final seg in graph.segments) {
        final name = seg.street.name;
        if ((name != 'Moraga Street' && name != 'Marie Court') ||
            xzDist(seg.pointAt(seg.length - 4), cap.position) > .01) {
          continue;
        }
        final d = Drive(
          scene,
          collisions,
          cap.position,
          seg.forward,
          r.project(cap.position.x, cap.position.z),
          header['track'],
          header['radius'],
          hz,
        );
        d.deadEnd(seg.street.halfWidth);
        check(name, d);
        ends.add(name);
      }
    }
    for (final j in graph.junctions) {
      if (!j.streetNames.contains('15th Avenue')) continue;
      for (final name in ['Santiago Street', 'Ulloa Street']) {
        if (!j.streetNames.contains(name)) continue;
        for (final arm in j.arms.where((a) => a.segment.street.name == name)) {
          final d = Drive(
            scene,
            collisions,
            j.center,
            arm.outDir,
            r.project(j.center.x, j.center.z),
            header['track'],
            header['radius'],
            hz,
          );
          d.crest(name);
          check('$name at 15th', d);
          crests++;
        }
      }
    }
  }
  stdout.writeln(
    '$hz Hz, $trips, ${ends.length} dead ends, $crests crest passes, '
    '$frames frames, $crossings kerb crossings at speed. '
    'Max non-kerb vertical travel ${(travel * 100).toStringAsFixed(2)} cm, '
    'jump ${(jump * 100).toStringAsFixed(2)} cm, '
    'tyre below surface ${(sink * 100).toStringAsFixed(3)} cm.',
  );
  if ((trips['San Francisco'] ?? 0) < 12 ||
      (trips['Half Moon Bay'] ?? 0) < 12 ||
      ends.length < 2 ||
      crests < 4 ||
      crossings < 12) {
    failures.add('Insufficient coverage');
  }
  if (failures.isNotEmpty) throw StateError(failures.join('\n'));
}

class Drive {
  Drive(
    this.scene,
    this.collisions,
    this.origin,
    this.dir,
    this.station,
    this.track,
    this.radius,
    this.hz,
  );
  final int hz;
  final StreetScene scene;
  final Collisions collisions;
  final V3 origin, dir;
  final double station, track, radius;
  late final right = xzRight(dir);
  late final road = scene.roads.first;
  late final h = road.at(station);
  late final start = road.at(station - 20);
  late final car = Car(
    scene.surface,
    position: start.position,
    heading: start.heading,
  )..reset(start.position, start.heading, speed: 8.8);
  late final state = car.state;
  double get along => (state.position - origin).dot(dir);
  double get across => (state.position - origin).dot(right);
  V3 get heading => Autopilot.forwardOf(state);
  double get angle => math.atan2(heading.dot(right), heading.dot(dir));
  int frames = 0, kerbs = 0, fast = 0;
  double jump = 0, under = 0, hover = 0, body = 0, steep = 0;
  double travel = 0;
  final hits = <String>{};
  final last = List<V3?>.filled(4, null);
  String trace = '';
  bool onCrest = false;
  double halfWidth = 0;
  double drawnHeight(V3 p) {
    final ground = scene.ground.height(p.x, p.z);
    if (ground == null) throw StateError('Unloaded ground at $p');
    final st = scene.street(p.x, p.z), hw = scene.highway.top(p.x, p.z);
    return math.max(
      ground,
      math.max(
        st?.$1 ?? double.negativeInfinity,
        hw?.$1 ?? double.negativeInfinity,
      ),
    );
  }

  void crest(String name) {
    onCrest = true;
    final position = origin - dir * 22 + right;
    car.reset(
      V3(position.x, drawnHeight(position), position.z),
      xzHeading(dir),
      speed: 12.9,
    );
    while (along < 22 && frames < 800) {
      aim(origin + dir * (along + 6) + right, 12.9);
    }
    if (along < 22 || steep < .05 || hover > .04 || kerbs != 0) {
      hits.add('crest');
    }
    stdout.writeln(
      '$name at 15th, grade component $steep, hover $hover, step $jump',
    );
  }

  // Check raw steps at 120 and 100 Hz. At 60 Hz, continuous
  // travel along a steep hill alone can exceed 3 cm. Check the remaining
  // discontinuity after accounting for the slope and body velocity.
  void tick(double steer, double target) {
    final prev = car.drawn.position;
    final rise = hz == 60 ? state.velocity.y / hz : 0.0;
    final dv = target - state.speed.abs();
    final input = DriveInput(
      steer: steer,
      throttle: (.11 + dv * .55).clamp(0.0, 1.0),
      brake: target == 0 ? 1 : (-dv * .3).clamp(0.0, 1.0),
    );
    collisions.step(car, station, 1 / hz, input);
    if (collisions.hit != null) hits.add(collisions.hit!.name);
    frames++;
    final c = car.drawn;
    final dy = c.position.y - prev.y;
    final step = (dy - rise).abs();
    // A sill can ride a kerb before either axle gets there. Only excuse a
    // chassis step if an actual contact corner crossed a raised edge.
    var kerb = false;
    if (dy.abs() > .03 || step > .03 || onCrest) {
      for (final x in [-.87, .87]) {
        for (final z in [-2.08, 2.08]) {
          final sill = c.position + Autopilot.rotate(c, V3(x, -.32, z));
          if (scene.atKerb(sill.x, sill.z, .10)) kerb = true;
          if (onCrest && sill.y - drawnHeight(sill) < .01) hits.add('scrape');
        }
      }
    }
    if (!kerb) {
      body = math.max(body, step);
      travel = math.max(travel, dy.abs());
    }
    if (!step.isFinite || !state.wheels.any((w) => w.grounded)) {
      hits.add('lost contact');
    }
    for (var i = 0; i < 4; i++) {
      final hub = tyreHub(c, i, track, radius, scene.surface);
      final tyre = c.position + Autopilot.rotate(c, hub) - V3(0, radius, 0);
      final x = tyre.x, z = tyre.z;
      final st = scene.street(x, z), hw = scene.highway.top(x, z);
      final y = drawnHeight(tyre);
      // On an unkerbed single-lane road a wide turn can use the grass.
      // Inside the mouth the wheels must stay over continuous paving.
      final local = tyre - origin;
      if ((onCrest ||
              (local.dot(dir).abs() < 12 &&
                  local.dot(right).abs() < halfWidth)) &&
          st == null &&
          hw == null) {
        hits.add('gap');
      }
      final hit = scene.surface.sample(x, z, tyre.y);
      if ((hit.height - y).abs() > .04) hits.add('fit');
      final prev = last[i];
      if (prev != null) {
        final dy = (prev.y - y).abs();
        final curb = scene.atKerb(
          (x + prev.x) / 2,
          (z + prev.z) / 2,
          xzDist(prev, tyre) / 2 + .001,
        );
        if (curb && dy > .03) {
          kerbs++;
          if (state.speed >= 15 * .44704 && state.speed <= 30 * .44704) fast++;
        }
        var change = dy;
        if (!curb) {
          travel = math.max(travel, dy);
          if (hz == 60) {
            final m = (prev + tyre) * .5;
            final n = scene.surface.sample(m.x, m.z, m.y).normal;
            final grade = -((x - prev.x) * n.x + (z - prev.z) * n.z) / n.y;
            change = (y - prev.y - grade).abs();
          }
        }
        if (!change.isFinite) hits.add('invalid slope');
        if (!curb && change > jump) {
          jump = change;
          trace =
              'at ${along.toStringAsFixed(2)}/${across.toStringAsFixed(2)} ${st?.$2?.name} (${x.toStringAsFixed(2)},${z.toStringAsFixed(2)})';
        }
      }
      last[i] = V3(x, y, z);
      under = math.max(under, y - tyre.y);
      hover = math.max(hover, tyre.y - y);
      steep = math.max(steep, hit.normal.dot(dir).abs());
    }
  }

  void aim(V3 point, double target) {
    final to = point - state.position;
    final lateral = to.dot(xzRight(heading));
    final forward = math.max(to.x * heading.x + to.z * heading.z, .5);
    tick(
      2 *
          lateral *
          Car.wheelbase /
          Car.maxSteer /
          (lateral * lateral + forward * forward),
      target,
    );
  }

  void deadEnd(double width) {
    halfWidth = width;
    final position = origin - dir * 30 + right;
    car.reset(
      V3(position.x, drawnHeight(position), position.z),
      xzHeading(dir),
      speed: 8.8,
    );
    while (along < -4 && frames < 1000) {
      aim(
        origin + dir * (along + 5) + right,
        math.min(8.8, math.sqrt(6 * (-4 - along) + 5)),
      );
    }
    if (along < -4) hits.add('blocked approach');
    turnAround();
    while (along > -25 && frames < 3500) {
      aim(origin + dir * (along - 5) - right, 8);
    }
    if (along > -25) hits.add('blocked return');
  }

  void turnAround() {
    // Three point turn in the road, without moving or resetting the car.
    for (final reverse in [false, true]) {
      car.reverse = reverse;
      final turn = reverse ? 1.0 : -1.0;
      for (var n = 0; n < 750 && angle > (reverse ? -2.1 : -.95); n++) {
        tick(turn, 2.3);
      }
      for (var n = 0; n < 90 && state.speed.abs() > .05; n++) {
        tick(turn, 0);
      }
    }
    car.reverse = false;
    for (var n = 0; n < 650 && angle < 0 && angle > -2.9; n++) {
      tick(-1, 3);
    }
    if (heading.dot(dir) > -.9) hits.add('turnaround');
  }

  void run(String name, double length, double width) {
    halfWidth = width;
    final forward = h.forward;
    final end = (length - 9).clamp(18.0, 87.0);
    final lane = math.min(1.35, width * .38);
    final startTurn = origin + right * lane - forward * 10;
    final finishTurn = origin + dir * 10 + right * lane;
    V3 line(double at) {
      final excursion = end >= 56 && width >= 3
          ? math.pow(math.sin(math.pi * ((at - 17) / 32).clamp(0.0, 1.0)), 2) *
                (width - lane - .4)
          : 0.0;
      return finishTurn + dir * (at - 10) + right * excursion;
    }

    final path = [
      for (var i = 0; i <= 40; i++) startTurn + forward * ((i - 40) * .5),
      for (var i = 1; i < 41; i++)
        startTurn * math.pow(1 - i / 40, 2).toDouble() +
            (origin + right * lane) * (2 * (i / 40) * (1 - i / 40)) +
            finishTurn * math.pow(i / 40, 2).toDouble(),
      for (var i = 1; i < 200; i++) line(10 + i * .5),
    ];
    var k = 0;
    double? entrySpeed;
    while (along < end && frames < 3400) {
      while (k + 1 < path.length &&
          xzDist(path[k + 1], state.position) <
              xzDist(path[k], state.position)) {
        k++;
      }
      if (along >= 5 && entrySpeed == null) entrySpeed = state.velocity.length;
      final speed = math.min(8.8, math.sqrt(6 * (end - along) + 5));
      aim(path[math.min(k + 9, path.length - 1)], speed);
    }
    final out = along;
    if (out < end ||
        entrySpeed == null ||
        entrySpeed < 15 * .44704 ||
        entrySpeed > 30 * .44704) {
      hits.add('exit at $entrySpeed');
    }
    if (scene.street(state.position.x, state.position.z) == null) {
      hits.add('missing street');
    }
    turnAround();
    while (along > 1 && frames < 6500) {
      // Geary has a lamp post on the south side of the mouth.
      final offset = name == 'Geary Boulevard' ? 1.25 : -lane;
      aim(origin + dir * (along - 4.5) + right * offset, 8);
    }
    if (along > 1 ||
        scene.highway.top(state.position.x, state.position.z) == null) {
      hits.add('return');
    }
  }
}
