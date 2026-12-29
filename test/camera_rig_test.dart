import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/game/camera_rig.dart';

import 'core_test.dart' show straight;

void main() {
  final road = straight();
  test('chase camera has a valid up direction during a vertical fall', () {
    final car = CarState()
      ..position = road.at(100).position
      ..qx = math.sqrt(.5)
      ..qw = math.sqrt(.5);
    final rig = CameraRig();
    rig.update(.1, car, (_, _) => null, road, 100);
    expect((rig.target - rig.eye).cross(rig.up).length, greaterThan(1));
  });

  test('a camera cut does not carry free look across the route', () {
    final car = CarState()..position = road.at(100).position;
    final rig = CameraRig()
      ..turn = math.pi
      ..tilt = .4
      ..lookBack = true
      ..cut();
    rig.update(.01, car, (_, _) => null, road, 100);
    expect(rig.turn, 0);
    expect(rig.tilt, 0);
    expect(rig.lookBack, isFalse);
    expect(rig.eye.z, greaterThan(car.position.z));
  });
}
