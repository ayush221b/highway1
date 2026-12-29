import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart' show Node;
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/solids.dart';
import 'package:highway1/sim/car/damage.dart';
import 'package:highway1/world/cars/player_car_view.dart';
import 'package:vector_math/vector_math.dart' as vm;

DentShape shape(V3 at, V3 push, Solid material, [double speed = 27]) {
  final damage = CarDamage()..take(Blow(at, push, speed, material));
  return DentShape(damage.dents.single);
}

void main() {
  const forwardHit = V3(0, 0, 1), corner = V3(-.95, 0, -2.25);
  final wall = shape(corner, forwardHit, Solid.building);
  final pole = shape(const V3(-.49, 0, -2.25), forwardHit, Solid.pole, 19);
  final left = shape(const V3(-.96, 0, 0), const V3(1, 0, 0), Solid.rail);
  final rear = shape(const V3(.95, 0, 2.15), const V3(0, 0, -1), Solid.bridge);

  test('a post catches one headlight, a square wall catches both', () {
    expect(pole.breaks(true, true), isTrue);
    expect(pole.breaks(true, false), isFalse);
    for (final side in [true, false]) {
      expect(wall.breaks(true, side), isTrue);
      expect(wall.breaks(false, side), isFalse);
      expect(rear.breaks(false, side), isTrue);
      expect(left.breaks(true, side), isFalse);
    }
    expect(pole.weight(.6, .58, -2), 0);
    expect(wall.weight(.6, .58, -2), greaterThan(.6));
    expect(
      shape(corner, forwardHit, Solid.rail, 10).breaks(true, true),
      isFalse,
    );
  });

  test('the rear plate hangs down on the struck side until repaired', () {
    final rest = vm.Matrix4.translationValues(0, .302, 1.957)..rotateX(-.05);
    final rear = Node(localTransform: rest.clone());
    final mount = PlateMount(rear);
    for (final x in [-.5, .5]) {
      final damage = CarDamage()
        ..take(Blow(V3(x, 0, 2.15), const V3(0, 0, -1), 22, Solid.building));
      final hits = damage.dents.map(DentShape.new).toList();
      mount.update(damage, hits);
      final bent = rear.localTransform.clone();
      expect(rear.visible, isTrue);
      expect(rear.position.z, lessThan(1.85));
      expect(bent.entry(1, 0) * x.sign, lessThan(-.2));
      mount.update(damage, hits);
      expect(rear.localTransform, bent);
      damage.repair();
      mount.update(damage, []);
      expect(rear.localTransform, rest);
    }
  });

  test('the front plate leaves above 60% and returns with Off or repair', () {
    final rest = vm.Matrix4.translationValues(0, .335, -2.262)
      ..rotateY(math.pi)
      ..rotateX(-.10);
    final front = Node(localTransform: rest.clone());
    final mount = PlateMount(front);
    final damage = CarDamage.load(
      '[["building",19.6,-0.95,0,-2.25,0,0,1,0.6]]',
    );
    void showDamage() =>
        mount.update(damage, damage.dents.map(DentShape.new).toList());
    showDamage();
    expect(front.visible, isTrue);
    expect(front.position.z, greaterThan(-2.2));
    damage.take(const Blow(corner, forwardHit, 4, Solid.rail));
    showDamage();
    expect(front.visible, isFalse);
    mount.update(null, []);
    expect(front.visible, isTrue);
    expect(front.localTransform, rest);
    showDamage();
    expect(front.visible, isFalse);
    damage.repair();
    showDamage();
    expect(front.visible, isTrue);
    expect(front.localTransform, rest);
  });

  test('even a wreck keeps the wheel arches and passenger cell clear', () {
    final bytes = File('assets/world/cars/concept.bin').readAsBytesSync();
    final size = ByteData.sublistView(bytes).getUint32(0, Endian.little);
    final header = jsonDecode(utf8.decoder.convert(bytes, 4, 4 + size)) as Map;
    var offset = size + 4;
    final moved = <String>{};
    for (final part in header['parts']) {
      final name = part['name'] as String;
      final count = part['vertices'] as int;
      final points = Float32List.sublistView(
        bytes,
        offset,
        offset + count * 12,
      );
      offset +=
          count * ((part['textured'] as bool) ? 48 : 24) +
          (part['indices'] as int) * 4;
      if (!name.startsWith('body/')) continue;
      for (final dent in [wall, pole, left, rear]) {
        final drawn = Float32List.fromList(points);
        for (var i = 0; i < points.length; i += 3) {
          final x = points[i], y = points[i + 1], z = points[i + 2];
          final w = dent.weight(x, y, z);
          if (w == 0) continue;
          dent.bend(drawn, i, w);
          final delta = V3(drawn[i] - x, drawn[i + 1] - y, drawn[i + 2] - z);
          if (delta.length == 0) continue;
          moved.add(name);
          if (delta.length > .6 || delta.dot(dent.hit.push) < 0) {
            fail('Unbounded or outward displacement on $name at $x,$y,$z');
          }
          if (x.abs() < .59 && z.abs() < 1.1) fail('Cabin moved on $name');
          if (x.abs() >= .65 && y <= .8 && (z.abs() - 1.35).abs() < .44) {
            fail('Wheel arch moved on $name');
          }
        }
      }
    }
    expect(
      moved,
      containsAll([
        'body/paint',
        'body/trim',
        'body/graphite',
        'body/head',
        'body/glass',
        'body/stop',
      ]),
    );
  });
}
