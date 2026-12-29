import '../../core/contracts.dart';
import '../../sim/autopilot.dart';
import '../../sim/car/car.dart';

/// The hubs on the model sit farther out than the suspension rays. On a
/// kerb they can be on opposite sides of a step. Recheck the patch directly
/// below the visible hub at render time, after pose interpolation.
V3 tyreHub(
  CarState car,
  int i,
  double track,
  double radius,
  DrivableSurface? surface,
) {
  final wheel = car.wheels[i];
  final hub = V3(
    i.isEven ? -track : track,
    -Car.comHeight + radius + wheel.compression - Car.droop,
    (i < 2 ? -.5 : .5) * Car.wheelbase,
  );
  if (surface == null) return hub;
  final point = car.position + Autopilot.rotate(car, hub);
  final y = point.y - radius;
  final delta = surface.sample(point.x, point.z, y).height - y;
  // World up expressed in the car frame keeps the patch fixed in XZ on
  // banks. Leave an airborne or overturned wheel on its suspension.
  final x = car.qx, yaw = car.qy, z = car.qz, w = car.qw;
  final up = V3(
    2 * (x * yaw + z * w),
    1 - 2 * (x * x + z * z),
    2 * (yaw * z - x * w),
  );
  if (up.y < .5 || (!wheel.grounded && delta < 0)) return hub;
  return hub + up * delta.clamp(-wheel.compression, Car.droop + Car.bump);
}
