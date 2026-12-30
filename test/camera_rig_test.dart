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

  test('a harder stop brings the car closer to the camera', () {
    double behind(double g) {
      final p = road.at(100);
      final car = CarState()
        ..position = p.position
        ..velocity = const V3(0, 0, -50)
        ..acceleration = V3(0, 0, g * 9.81);
      final rig = CameraRig();
      for (var i = 0; i < 90; i++) {
        rig.update(1 / 60, car, (_, _) => null, road, 100);
      }
      return rig.eye.z - car.position.z;
    }

    expect(behind(0) - behind(.8), inInclusiveRange(.3, .6));
    expect(behind(.8) - behind(2), inInclusiveRange(.5, .9));
  });
}
