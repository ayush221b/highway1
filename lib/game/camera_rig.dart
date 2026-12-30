import 'dart:math' as math;

import '../core/contracts.dart';
import '../sim/autopilot.dart';

enum View { chase, near, inside, bonnet, roadside }

/// Where the picture is taken from.
class CameraRig {
  View view = View.chase;
  double distance = 6, fieldOfView = 65;

  /// Free look, radians, easing back when the mouse is let go.
  double turn = 0, tilt = 0;
  bool held = false, lookBack = false;

  V3 eye = V3.zero, target = V3.zero, up = const V3(0, 1, 0);
  double fov = 60;
  V3 _trail = const V3(0, 0, -1);
  double _lift = 0, _lean = 0, _shake = 0, _stretch = 0, _loss = 0;

  /// The car is going down. Stay above the water and draw back.
  bool sinking = false;
  var _fresh = true;
  V3? _post;

  /// The driver's eyes relative to the centre of mass: right, up, back.
  V3 driverEye = const V3(-.36, .66, .28);

  void cut() {
    _fresh = true;
    _post = null;
    turn = tilt = _shake = _lean = _stretch = _loss = 0;
    sinking = false;
    lookBack = false;
  }

  void next() {
    view = View.values[(view.index + 1) % (View.values.length - 1)];
    cut();
  }

  void update(
    double dt,
    CarState car,
    double? Function(double x, double z) ground,
    RoadModel road,
    double s, {
    double? Function(double x, double z)? water,
  }) {
    final fwd = Autopilot.forwardOf(car);
    final horizontal = V3(fwd.x, 0, fwd.z);
    final flat = horizontal.length < 1e-6 ? _trail : horizontal.unit;
    if (!held) {
      final ease = math.exp(-dt * 2.2);
      turn *= ease;
      tilt *= ease;
    }
    _shake = math.max(_shake * math.exp(-dt * 6), math.min(1, car.impact / 9));
    final speed = car.velocity.length;
    _loss += ((sinking ? 1 : 0) - _loss) * (1 - math.exp(-dt * .9));
    // From inside there would be nothing to see but the sea floor.
    switch (sinking && view.index > View.near.index ? View.chase : view) {
      case View.chase || View.near:
        // Follow where the car is going, not every twitch of its nose.
        final going = V3(car.velocity.x, 0, car.velocity.z);
        final want = speed > 4 && going.dot(flat) > 0
            ? (going.unit * .55 + flat * .45).unit
            : flat;
        final follow = _fresh ? 1.0 : 1 - math.exp(-dt * (2.0 + speed * .035));
        final trail = _trail + (want - _trail) * follow;
        _trail = trail.length < 1e-6 ? want : trail.unit;
        _lift = _fresh
            ? car.position.y
            : _lift + (car.position.y - _lift) * (1 - math.exp(-dt * 12));
        // The car pulls away from the camera and is caught up under braking.
        // A full stop from high speed is over 2 g, and has to look like it.
        final push = (car.acceleration.dot(fwd) * .06).clamp(-1.2, .5);
        final quick = push < _stretch && push < 0 ? 4.5 : 3.0;
        _stretch += (push - _stretch) * (1 - math.exp(-dt * quick));
        final d =
            (view == View.chase ? distance : distance * .72) +
            _stretch +
            _loss * 3.2 +
            math.min(1.5, speed * .018);
        final a = turn + (lookBack ? math.pi : 0),
            c = math.cos(a),
            n = math.sin(a);
        final dir = V3(
          _trail.x * c - _trail.z * n,
          0,
          _trail.x * n + _trail.z * c,
        );
        final h = (view == View.chase ? 1.45 : 1.05) + d * .11 + tilt * d;
        final top = water?.call(car.position.x, car.position.z);
        final base = V3(
          car.position.x,
          top == null ? _lift : _lift + math.max(0, top - .3 - _lift) * _loss,
          car.position.z,
        );
        eye = base - dir * d + V3(0, h + _loss * 1.3, 0);
        // Waves would otherwise roll over the lens.
        if (water?.call(eye.x, eye.z) case final sea? when eye.y < sea + .7) {
          eye = V3(eye.x, sea + .7, eye.z);
        }
        final g = ground(eye.x, eye.z);
        if (g != null && eye.y < g + .5 && g - base.y < 8) {
          eye = V3(eye.x, g + .5, eye.z);
        }
        target = base + dir * (4.5 - _loss * 4.2) + V3(0, .72 - _loss * .5, 0);
        up = const V3(0, 1, 0);
        fov = fieldOfView * .86 + math.min(7, speed * .11);
      case View.inside || View.bonnet:
        final right = Autopilot.rotate(car, const V3(1, 0, 0));
        final top = Autopilot.rotate(car, const V3(0, 1, 0));
        final at = view == View.inside ? driverEye : const V3(0, .50, -1.35);
        eye = car.position + right * at.x + top * at.y - fwd * at.z;
        // The head leans a little against the bend and dips under braking.
        final side = car.acceleration.dot(right).clamp(-12.0, 12.0);
        _lean += (side * .0022 - _lean) * math.min(1, dt * 5);
        eye = eye - right * (_lean * .9);
        final a = turn + (lookBack ? math.pi : 0), t = tilt - .035;
        final dir =
            fwd * (math.cos(a) * math.cos(t)) +
            right * (math.sin(a) * math.cos(t)) +
            top * math.sin(t);
        target = eye + dir * 10;
        up = (top + right * _lean).unit;
        fov = fieldOfView;
      case View.roadside:
        // A camera left by the road that pans as the car goes by.
        final post = _post;
        final gone = post == null ? 1e9 : (post - car.position).length;
        if (post == null || gone > 95) {
          final p = road.at(math.min(s + 62, road.length));
          final sea = (s ~/ 173).isEven ? 1.0 : -1.0;
          final off = p.right * (sea * (p.laneWidth * 1.6 + p.shoulder + 2.5));
          final x = p.position.x + off.x, z = p.position.z + off.z;
          final g = ground(x, z) ?? p.position.y;
          _post = V3(
            x,
            math.max(g, p.position.y - 1.5) + 1.3 + (s ~/ 97 % 3) * 1.1,
            z,
          );
        }
        eye = _post!;
        target = car.position + const V3(0, .3, 0);
        up = const V3(0, 1, 0);
        fov =
            (2 *
                    math.atan(4.2 / math.max(7, (eye - target).length)) *
                    180 /
                    math.pi)
                .clamp(16.0, 62.0);
    }
    if (_shake > .01 || speed > 45) {
      final t = DateTime.now().microsecondsSinceEpoch / 1e6;
      final k = _shake * .10 + math.max(0, speed - 45) * .00012;
      eye =
          eye +
          V3(
            math.sin(t * 61) * k,
            math.sin(t * 73 + 1) * k,
            math.sin(t * 67 + 2) * k,
          );
    }
    _fresh = false;
  }
}
