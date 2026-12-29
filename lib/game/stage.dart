import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../core/contracts.dart';
import 'stage_sign.dart';

/// For filming: a script in the page drives the car and holds the camera. Only
/// there when the page defines `stage` before the game starts, which the tools
/// in tool/trailer do. Everything filmed is the game itself: the same car,
/// road and light, with a stunt driver.
class Stage {
  Stage._(this._script);
  final JSObject _script;

  static Stage? find() {
    final script = globalContext['stage'];
    return script.isA<JSObject>() ? Stage._(script as JSObject) : null;
  }

  Map<String, double>? _ask(String part, List<double> now) {
    final said = _script.callMethod<JSAny?>(
      part.toJS,
      [for (final v in now) v.toJS].toJS,
    );
    if (said == null || !said.isA<JSObject>()) return null;
    final out = <String, double>{};
    (said.dartify() as Map).forEach((k, v) {
      if (v is num) out['$k'] = v.toDouble();
    });
    return out;
  }

  static List<double> _now(CarState c, double time, double dt, double s) => [
    time, dt, s, //
    c.position.x, c.position.y, c.position.z,
    c.velocity.x, c.velocity.y, c.velocity.z,
    c.qx, c.qy, c.qz, c.qw,
    c.speed, c.rpm, c.gear.toDouble(), c.wade,
  ];

  /// A sign over the road, when the script has one: `picture` (the file's
  /// bytes), `x y z heading width height bottom`.
  Future<StageSign?> sign() async {
    final sign = _script['sign'];
    if (!sign.isA<JSObject>()) return null;
    final about = sign as JSObject;
    double of(String key) => (about[key] as JSNumber).toDartDouble;
    return StageSign.raise(
      (about['picture'] as JSUint8Array).toDart,
      V3(of('x'), of('y'), of('z')),
      heading: of('heading'),
      width: of('width'),
      height: of('height'),
      bottom: of('bottom'),
    );
  }

  /// What the driver does: steer, throttle, brake, handbrake. `x z heading
  /// speed` puts the car somewhere, `push lift slide yaw` add metres (and
  /// radians) a second to it, for stunts.
  Map<String, double> drive(CarState car, double time, double dt, double s) =>
      _ask('drive', _now(car, time, dt, s)) ?? const {};

  /// Where the camera is and what the day is like. Null leaves the camera to
  /// the game.
  Map<String, double>? look(CarState car, double time, double dt, double s) =>
      _ask('look', _now(car, time, dt, s));
}
