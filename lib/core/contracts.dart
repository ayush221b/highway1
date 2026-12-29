/// Shared contracts. Every part of the game builds against these.
///
/// World frame: metres, double precision. x = UTM zone 10N easting - 500000,
/// z = -(UTM zone 10N northing - 4000000), y = height above sea level.
/// So +x is east, -z is north, and driving the route runs mostly towards +z.
/// Never store world positions in vector_math types: they are 32-bit.
library;

import 'dart:math' as math;

/// A double-precision vector.
class V3 {
  const V3(this.x, this.y, this.z);
  static const zero = V3(0, 0, 0);
  final double x, y, z;
  V3 operator +(V3 o) => V3(x + o.x, y + o.y, z + o.z);
  V3 operator -(V3 o) => V3(x - o.x, y - o.y, z - o.z);
  V3 operator *(double k) => V3(x * k, y * k, z * k);
  double dot(V3 o) => x * o.x + y * o.y + z * o.z;
  V3 cross(V3 o) => V3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);
  double get length => math.sqrt(dot(this));
  V3 get unit {
    final l = length;
    return l < 1e-12 ? zero : this * (1 / l);
  }

  @override
  String toString() => 'V3($x, $y, $z)';
}

/// What the road is at one place. Distances along it (`s`) are metres from the
/// San Francisco end, measured on the painted centre line, or on the
/// southbound carriageway's own centre where the road is divided.
class RoadPoint {
  const RoadPoint({
    required this.s,
    required this.position,
    required this.heading,
    required this.grade,
    required this.curvature,
    required this.bank,
    required this.lanesSouth,
    required this.lanesNorth,
    required this.laneWidth,
    required this.shoulder,
    required this.speedLimit,
    required this.kind,
    required this.divided,
    this.northbound = false,
    this.infill = 0,
    double? leftLanes,
    double? rightLanes,
  }) : leftLanes =
           leftLanes ??
           (divided ? -lanesSouth * laneWidth / 2 : -lanesNorth * laneWidth),
       rightLanes =
           rightLanes ??
           (divided ? lanesSouth * laneWidth / 2 : lanesSouth * laneWidth);

  final double s;
  final V3 position;

  /// Direction of travel southbound, radians: 0 = north (-z), pi/2 = east (+x).
  final double heading;

  /// Rise over run, southbound.
  final double grade;

  /// 1/radius in 1/m; positive bends right, southbound.
  final double curvature;

  /// Cross slope in radians; positive leans down to the right.
  final double bank;

  final int lanesSouth, lanesNorth;
  final double laneWidth, shoulder;

  /// Outer edges of the lanes, metres right of the line (left is negative).
  /// These taper where lanes begin and end, so use them, not lane counts, to
  /// find where the pavement stops.
  final double leftLanes, rightLanes;

  /// Posted limit in m/s.
  final double speedLimit;
  final RoadKind kind;

  /// Divided: northbound traffic runs on its own carriageway, not on this one,
  /// and lanesNorth is 0.
  final bool divided;

  /// On a separate northbound carriageway, stored in the southbound direction:
  /// its median is on the right.
  final bool northbound;

  /// Extra pavement on the median side, metres, where the other carriageway is
  /// too close for a barrier.
  final double infill;

  /// Which side the other carriageway is on, where [divided]: -1 left, 1 right.
  int get medianSide => northbound ? 1 : -1;

  /// A town street with kerbs. Faster town stretches are freeway or open road.
  bool get isStreet => kind == RoadKind.town && speedLimit < 21;

  bool get isFreeway => divided && speedLimit > 23;

  V3 get forward => V3(math.sin(heading), 0, -math.cos(heading));
  V3 get right => V3(math.cos(heading), 0, math.sin(heading));
}

enum RoadKind { open, bridge, tunnel, town }

abstract interface class RoadModel {
  double get length;
  RoadPoint at(double s);

  /// Nearest distance along the road. [hint] is the last known answer; the
  /// search stays local to it so this is cheap every frame.
  double project(double x, double z, {double? hint});
}

enum SurfaceKind {
  asphalt,
  concrete,
  paint,
  gravel,
  dirt,
  grass,
  sand,
  wetSand,
  rock,
  water,
}

/// What a wheel touches.
class SurfaceHit {
  const SurfaceHit(this.height, this.normal, this.kind);
  final double height;
  final V3 normal;
  final SurfaceKind kind;
}

abstract interface class DrivableSurface {
  /// The ground under (x, z). [nearY] picks the deck over the creek bed on a
  /// bridge, and the roadway over the hilltop in a tunnel.
  SurfaceHit sample(double x, double z, double nearY);
}

/// Water that things can stand in, float on and sink in.
abstract interface class WaterBody {
  /// Height of the surface at (x, z) now, with its waves, or null where there
  /// is no water. It may lie below dry ground.
  double? waterAt(double x, double z);
}

/// What the driver is asking for.
class DriveInput {
  const DriveInput({
    this.steer = 0,
    this.throttle = 0,
    this.brake = 0,
    this.handbrake = 0,
    this.shiftUp = false,
    this.shiftDown = false,
  });

  /// -1 full left .. 1 full right, already smoothed for the input device.
  final double steer;
  final double throttle, brake, handbrake;
  final bool shiftUp, shiftDown;
}

class WheelState {
  double steerAngle = 0, spin = 0, spinRate = 0, compression = 0;
  double slipRatio = 0, slipAngle = 0, load = 0;
  bool grounded = false;
  SurfaceKind surface = SurfaceKind.asphalt;
}

/// The car, as every other part sees it. Wheels: front left, front right,
/// rear left, rear right.
class CarState {
  V3 position = V3.zero, velocity = V3.zero, angularVelocity = V3.zero;

  /// Orientation as a unit quaternion (x, y, z, w). Identity faces north (-z)
  /// with +x to the driver's right.
  double qx = 0, qy = 0, qz = 0, qw = 1;
  final wheels = List.generate(4, (_) => WheelState());
  double rpm = 0, throttle = 0, brake = 0, steer = 0;

  /// -1 reverse, 0 neutral, 1.. forward.
  int gear = 0;
  V3 acceleration = V3.zero;

  /// Forward speed in m/s; negative when rolling back.
  double speed = 0;

  /// How far up the tyres and doors the water stands, metres. 0 when dry.
  double wade = 0;

  /// How much water has got in: 0 dry, 1 full.
  double flooded = 0;

  /// Largest recent impact in m/s, decaying. Drives camera shake and sound.
  double impact = 0;
}

/// Another car on the road.
class TrafficCar {
  TrafficCar(this.id, this.model, this.color, this.length);
  final int id, model, color;
  final double length;
  V3 position = V3.zero;
  double heading = 0, pitch = 0, roll = 0, speed = 0, steer = 0;
  bool braking = false, southbound = true;

  /// Velocity from being knocked, on top of [speed] along [heading].
  V3 drift = V3.zero;
}

enum Weather { clear, highCloud, marineLayer, rain }

/// Light and weather, shared by drawing, grip and sound.
class Conditions {
  double hour = 16.5;
  Weather weather = Weather.clear;

  /// 0 dry .. 1 standing water.
  double wetness = 0;

  /// Metres until something fades to half contrast.
  double visibility = 14000;
}

/// Everything sound needs for one frame.
class AudioFrame {
  double rpm = 900, throttle = 0, speed = 0, tireSlip = 0, impact = 0;

  /// 0..1 closeness of the sea, and whether the road is in a tunnel.
  double surf = 0, tunnel = 0, rain = 0, offRoad = 0;

  /// 0..1 rolling on sand, pushing through water, and how far under water
  /// the car is.
  double sand = 0, wading = 0, under = 0;

  /// The engine is swallowing water.
  bool coughing = false;

  /// Set for the one frame the car hits the water, 0..1.
  double splash = 0;
  double masterVolume = 1;
  bool insideCar = false, paused = false;
}

/// Records what players do, on this device only. See lib/core/game_log.dart.
abstract interface class GameLog {
  void event(String name, [Map<String, Object?> details = const {}]);
}
