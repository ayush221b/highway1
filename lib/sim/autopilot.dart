import 'dart:math' as math;

import '../core/contracts.dart';
import '../core/road_line.dart';

/// Drives the route by itself: behind the start screen, and in tests.
class Autopilot {
  Autopilot(this.road, {this.comfort = 2.6, this.pace = 1});
  final RoadLine road;

  /// Sideways acceleration it accepts in bends, m/s2.
  final double comfort;

  /// Multiplies the posted limit.
  final double pace;

  /// Optional signal check: returns distance to a red/yellow stop bar ahead.
  double? Function(V3 position, double heading, double speed)? stopLineAhead;

  /// The other cars it must not run into.
  Iterable<TrafficCar> Function()? others;

  /// Clear road to the nearest car ahead in the same lane, bumper to bumper,
  /// and how fast that car goes. Null when nothing is close.
  static (double gap, double speed)? leader(
    Iterable<TrafficCar> cars,
    CarState car, {
    double reach = 110,
    bool merging = false,
  }) {
    final fwd = forwardOf(car), right = fwd.cross(const V3(0, 1, 0)).unit;
    (double, double)? nearest;
    for (final other in cars) {
      if (!other.southbound) continue;
      final to = other.position - car.position;
      final along = to.dot(fwd);
      if (along <= 0 || along > reach) continue;
      // A car across the road takes up its length, and moves out of the way
      // rather than ahead.
      final same =
          (math.sin(other.heading) * fwd.x - math.cos(other.heading) * fwd.z)
              .clamp(-1.0, 1.0);
      final wide = (other.length / 2 - .95) * math.sqrt(1 - same * same);
      // Allow a little for the road bending away further ahead.
      final side = to.dot(right), room = 1.9 + wide + along * .012;
      // Where our lane ends, the cars in the one beside it come first.
      if (side > room || side < (merging && along < 60 ? -5.4 : -room)) {
        continue;
      }
      final gap = along - other.length / 2 - 2.25;
      final pace = other.speed * math.max(0, same);
      if (nearest == null || gap < nearest.$1) nearest = (gap, pace);
    }
    return nearest;
  }

  double _push = 0;

  /// Offset of the outside southbound lane's centre from the line.
  static double laneCentre(RoadPoint p) => p.rightLanes - p.laneWidth / 2;

  DriveInput update(double dt, CarState car, double s) {
    final speed = math.max(0.0, car.speed), here = road.at(s);
    // Look less far ahead in tight bends, or it cuts the corner.
    final ahead = 4 + speed * .62 / (1 + here.curvature.abs() * 22);
    final aim = road.at(math.min(s + ahead, road.length));
    final to = aim.position + aim.right * laneCentre(aim) - car.position;
    final fwd = forwardOf(car), right = fwd.cross(const V3(0, 1, 0)).unit;
    final side = to.dot(right), along = math.max(1.0, to.dot(fwd));
    final bend = 2 * side / (side * side + along * along);

    final wide =
        (car.position - here.position).dot(here.right) - laneCentre(here);
    final drift = (wide * .045).clamp(-.12, .12);

    var limit = here.speedLimit * pace;
    for (var d = 0.0; d < 40 + speed * 5; d += 8) {
      final p = road.at(math.min(s + d, road.length));
      final corner = math.sqrt(comfort / math.max(p.curvature.abs(), 1e-5));
      final want = math.min(corner, p.speedLimit * pace);
      limit = math.min(limit, math.sqrt(want * want + 2 * 2.2 * d));
    }
    if (stopLineAhead case final check?) {
      final heading = math.atan2(fwd.x, -fwd.z);
      final stopDist = check(car.position, heading, speed);
      if (stopDist != null) {
        final clear = math.max(0.0, stopDist - 3.2);
        limit = math.min(limit, clear < 0.8 ? 0.0 : math.sqrt(2 * 2.6 * clear));
      }
    }
    if (others case final cars?) {
      final ends =
          road.at(math.min(s + 90, road.length)).lanesSouth < here.lanesSouth ||
          here.lanesSouth < road.at(math.max(0, s - 30)).lanesSouth;
      if (leader(cars(), car, merging: ends) case (final room, final pace)) {
        final clear = math.max(0.0, room - 3 - speed * .5);
        limit = math.min(limit, math.sqrt(pace * pace + 2 * 2.4 * clear));
        if (room < 3) limit = 0;
      }
    }
    final gap = limit - speed;
    _push += (gap * .35 - _push) * math.min(1, dt * 4);
    return DriveInput(
      steer: (bend * 2.7 / .55 * (1 + speed * speed * .0011) - drift).clamp(
        -1.0,
        1.0,
      ),
      throttle: _push.clamp(0.0, .85),
      brake: (-_push - .12).clamp(0.0, .8),
    );
  }

  /// The way the car faces, level or not.
  static V3 forwardOf(CarState c) => rotate(c, const V3(0, 0, -1));

  static V3 rotate(CarState c, V3 v) {
    final q = V3(c.qx, c.qy, c.qz), t = q.cross(v) * 2;
    return v + t * c.qw + q.cross(t);
  }
}
