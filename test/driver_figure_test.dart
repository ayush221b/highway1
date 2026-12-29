import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/cars/driver_figure.dart';
import 'package:vector_math/vector_math.dart' as vm;

Map directory(Uint8List bytes) {
  final size = ByteData.sublistView(bytes).getUint32(0, Endian.little);
  return jsonDecode(utf8.decode(bytes.sublist(4, 4 + size))) as Map;
}

void main() {
  final bytes = File('assets/world/cars/driver.bin').readAsBytesSync();
  final header = directory(bytes);
  final car = directory(
    File('assets/world/cars/concept.bin').readAsBytesSync(),
  );
  final column = vm.Matrix4.translation(
    vm.Vector3.array(List<double>.from(car['steering'])),
  )..rotateX(-(car['rake'] as double));
  late DriverFigure driver;
  setUp(() => driver = DriverFigure.rig(header));

  vm.Matrix4 transform(String name) =>
      driver.node.children.singleWhere((n) => n.name == name).localTransform;

  final offsets = <String, int>{};
  var end = 4 + ByteData.sublistView(bytes).getUint32(0, Endian.little);
  for (final p in header['parts']) {
    offsets[p['name']] = end;
    end =
        (end + (p['vertices'] as int) * 60 + (p['indices'] as int) * 2 + 3) &
        ~3;
  }

  Iterable<vm.Vector3> points(String name) sync* {
    final part = (header['parts'] as List).singleWhere(
      (p) => p['name'] == name,
    );
    final data = Float32List.sublistView(bytes, offsets[name]!);
    for (var i = 0; i < part['vertices']; i++) {
      yield vm.Vector3.array(data, i * 15);
    }
  }

  test(
    'one shared skin, aligned streams, unit weights and full asset budget',
    () {
      expect(header['steering'], car['steering']);
      expect(header['rake'], car['rake']);
      expect(end, bytes.length);
      final bones = (header['bones'] as Map).keys.toList();
      final meshes = driver.node.children.where((n) => n.skin != null);
      expect(meshes.map((n) => n.skin).toSet(), hasLength(1));
      final skin = meshes.first.skin!;
      expect(skin.joints.map((n) => n!.name), bones);
      for (var i = 0; i < bones.length; i++) {
        final pose = transform(bones[i]) * skin.inverseBindMatrices[i];
        expect(
          pose.absoluteError(vm.Matrix4.identity()),
          lessThan(.00001),
          reason: bones[i],
        );
      }
      var count = 0, inside = 0;
      final blended = <String>{};
      for (final p in header['parts']) {
        final n = p['vertices'] as int, size = p['indices'] as int;
        final offset = offsets[p['name']]!;
        final vertices = Float32List.sublistView(
          bytes,
          offset,
          offset + n * 60,
        );
        for (var i = 0; i < n; i++) {
          final at = offset + i * 60;
          if (!vertices[i * 15].isFinite ||
              vm.Vector3.array(vertices, i * 15 + 3).length < .98) {
            fail("Invalid position or normal on ${p['name']} vertex $i");
          }
          var sum = 0;
          for (var j = 0; j < 4; j++) {
            final index = bytes[at + 52 + j], weight = bytes[at + 56 + j];
            if (index >= bones.length) fail('Unknown joint $index');
            sum += weight;
            if (weight > 10 && weight < 245) blended.add(bones[index]);
          }
          if (sum != 255) fail('Weight sum $sum');
        }
        final start = offset + n * 60;
        expect(
          Uint16List.sublistView(
            bytes,
            start,
            start + size * 2,
          ).reduce(math.max),
          lessThan(n),
        );
        count += size ~/ 3;
        inside += (p['inside'] as int) ~/ 3;
      }
      for (final id in ['L', 'R']) {
        for (final part in [
          'Collar',
          'Upper',
          'Fore',
          'Twist',
          'Hand',
          'Fingers',
        ]) {
          expect(blended, contains('$part$id'));
        }
      }
      var total = bytes.length;
      for (final name in ['denim', 'weave']) {
        final map = File('assets/world/cars/driver_$name.png')
            .readAsBytesSync();
        total += map.length;
        expect(ByteData.sublistView(map).getUint32(16), 1024);
        expect(ByteData.sublistView(map).getUint32(20), 1024);
      }
      expect(total, lessThan(3000000));
      expect(count, lessThan(30000));
      expect(driver.triangles, lessThan(count));
      driver.hat = true;
      expect(driver.triangles, count);
      driver.update(0, CarState(), inside: true);
      expect(driver.triangles, inside);
      expect(driver.meshCount, 3);
      expect(
        meshes.where((n) => n.visible).map((n) => n.name),
        unorderedEquals(['Denim', 'Skin', 'Trousers']),
      );
      driver.update(0, CarState(), inside: false);
      expect(driver.triangles, count);
    },
  );

  test('at nine and three the palm, pads and thumb surround the rim', () {
    for (final side in [-1, 1]) {
      var nearest = 1.0;
      final quadrants = <int>{};
      for (final p in points('Skin')) {
        if (p.z > -.69 || p.x * side < .05) continue;
        final q = vm.Matrix4.inverted(column).transform3(p);
        final r = math.sqrt(q.x * q.x + q.y * q.y) - .148;
        final z = q.z - .241 - .034 * q.y;
        final distance = math.sqrt(r * r + z * z);
        nearest = math.min(nearest, distance);
        if (distance < .023) quadrants.add((r < 0 ? 1 : 0) + (z < 0 ? 2 : 0));
      }
      expect(nearest, inInclusiveRange(.014, .0185));
      expect(quadrants, hasLength(4));
    }
  });

  test('low elbows and connected wrists through both shuffles and braking', () {
    final c = CarState()..speed = 16;
    for (final direction in [-1, 1]) {
      driver = DriverFigure.rig(header);
      final last = <String, vm.Vector3>{};
      var released = false;
      for (var i = 0; i <= 550; i++) {
        c
          ..steer = direction * math.min(1, i / 480)
          ..acceleration = V3(direction * 10, 0, 0)
          ..brake = math.min(1, i / 480);
        driver.update(1 / 120, c, inside: true);
        for (final (id, side) in [('L', -1.0), ('R', 1.0)]) {
          final hand = transform('Hand$id'),
              fore = transform('Fore$id'),
              upper = transform('Upper$id');
          final wrist = hand.transform3(vm.Vector3(.022 * side, -.012, .079));
          final cuff = fore.transform3(vm.Vector3(0, 0, .251));
          final elbow = upper.transform3(vm.Vector3(0, 0, .282));
          expect(
            wrist.distanceTo(cuff),
            lessThan(.0001),
            reason: 'wrist at $i $id',
          );
          expect(elbow.distanceTo(fore.getTranslation()), lessThan(.0001));
          expect(elbow.x * side, greaterThan(.16));
          expect(elbow.y, lessThan(upper.getTranslation().y));
          if (i == 0) {
            final angle =
                (upper.getTranslation() - elbow).angleTo(wrist - elbow) *
                180 /
                math.pi;
            expect(angle, inInclusiveRange(100, 120));
          }
          final grip = hand.getTranslation();
          if (last[id] case final prior?) {
            expect(
              grip.distanceTo(prior),
              lessThan(.025),
              reason: 'jump at $i $id',
            );
          }
          last[id] = grip;
          final relative = vm.Matrix4.inverted(hand) * transform('Fingers$id');
          if (relative.right.z.abs() > .7) released = true;
          if (i < 75 || i == 550) {
            final angle =
                -4.4 * c.steer - (i == 550 ? -direction * math.pi : 0);
            final target = (column.clone()..rotateZ(angle + side * .105))
                .transform3(
                  vm.Vector3(side * .148, 0, i == 550 ? .24045 : .2415),
                );
            expect(grip.distanceTo(target), lessThan(.0001));
            expect(relative.right.z.abs(), lessThan(.001));
          }
        }
      }
      expect(released, isTrue);
    }
  });

  test('a fast reversal keeps one grip and limits hand travel per frame', () {
    final c = CarState();
    final last = <String, vm.Vector3>{};
    for (var i = 0; i < 240; i++) {
      c.steer = i < 55
          ? 1
          : i < 120
          ? -1
          : 0;
      driver.update(1 / 120, c, inside: true);
      var planted = 0;
      for (final id in ['L', 'R']) {
        final hand = transform('Hand$id');
        final relative = vm.Matrix4.inverted(hand) * transform('Fingers$id');
        if (relative.right.z.abs() < .001) planted++;
        final grip = hand.getTranslation();
        if (last[id] case final p?) {
          expect(grip.distanceTo(p), lessThan(.03));
        }
        last[id] = grip;
        if (i == 239) {
          final rest = vm.Matrix4.fromList(
            List<double>.from(header['bones']['Hand$id']),
          );
          expect(grip.distanceTo(rest.getTranslation()), lessThan(.0001));
        }
      }
      expect(planted, greaterThan(0));
    }
  });

  test(
    'glances alternate and a single impact settles without retriggering',
    () {
      final c = CarState()..speed = 24;
      vm.Vector3 look(double dt) {
        driver.update(dt, c, inside: false);
        return transform('Head').rotate3(vm.Vector3(0, 0, -1));
      }

      expect(look(8).x, greaterThan(.3));
      expect(look(1).x, closeTo(0, .01));
      expect(look(10.5).x, lessThan(-.3));
      c.impact = 11;
      expect(look(.05).y, lessThan(-.1));
      expect(look(1).y, closeTo(0, .01));
    },
  );

  test('hair and cap stay below the headliner under load and on impact', () {
    final top = {
      for (final name in ['Hair', 'Hat']) name: points(name).toList(),
    };
    final c = CarState()..speed = 26;
    for (final hat in [false, true]) {
      driver.hat = hat;
      var high = 0.0;
      for (var i = 0; i < 300; i++) {
        c
          ..brake = i % 150 < 75 ? 1 : 0
          ..steer = math.sin(i * .03)
          ..impact = i % 75 == 0 ? 14 : 0
          ..acceleration = V3(c.steer * 10, 0, 0);
        driver.update(1 / 60, c, inside: false);
        final head =
            transform('Head') *
            vm.Matrix4.inverted(
              vm.Matrix4.fromList(List<double>.from(header['bones']['Head'])),
            );
        for (final v in top[hat ? 'Hat' : 'Hair']!) {
          high = math.max(
            high,
            head.entry(1, 0) * v.x +
                head.entry(1, 1) * v.y +
                head.entry(1, 2) * v.z +
                head.entry(1, 3),
          );
        }
      }
      expect(high, lessThan(1.008), reason: 'hat $hat');
    }
  });

  test(
    'the same corner and brake application settle alike at 30 and 144 Hz',
    () {
      final c = CarState()
        ..steer = .16
        ..acceleration = const V3(7, 0, 6)
        ..speed = 20
        ..brake = .8;
      vm.Matrix4 sample(int hz) {
        driver = DriverFigure.rig(header);
        for (var i = 0; i < hz; i++) {
          driver.update(1 / hz, c, inside: false);
        }
        return transform('Head');
      }

      final slow = sample(30), fast = sample(144);
      for (var i = 0; i < 16; i++) {
        expect(slow[i], closeTo(fast[i], .001));
      }
      final forward = slow.rotate3(vm.Vector3(0, 0, -1));
      expect(forward.x, greaterThan(.15));
      expect(forward.y, lessThan(-.05));
    },
  );
}
