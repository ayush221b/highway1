import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/sim/car/car.dart';

class _Lot implements DrivableSurface {
  @override
  SurfaceHit sample(double x, double z, double nearY) =>
      const SurfaceHit(0, V3(0, 1, 0), SurfaceKind.asphalt);
}

void main() {
  test('backs up when asked at a standstill, then drives forward again', () {
    final car = Car(_Lot(), position: const V3(0, .5, 0));
    void run(double seconds, DriveInput i) {
      for (var t = 0.0; t < seconds; t += 1 / 60) {
        car.step(1 / 60, i);
      }
    }

    run(1, const DriveInput());
    car.reverse = true;
    run(3, const DriveInput(throttle: .6));
    expect(car.state.gear, -1);
    expect(car.state.speed, lessThan(-2));
    car.reverse = false;
    run(2, const DriveInput(brake: 1));
    run(2, const DriveInput(throttle: .6));
    expect(car.state.gear, greaterThan(0));
    expect(car.state.speed, greaterThan(3));
  });
}
