/// Pure-Dart California traffic signal phase controller and stop-line queries
/// shared by visual signal heads, highway traffic, cross traffic, trams, and
/// player traffic compliance checks.
library;

import 'dart:math' as math;

import '../../core/contracts.dart';
import 'street_graph.dart';

enum SignalAspect { green, yellow, red }

/// Result of checking signals ahead along a vehicle's path.
class SignalAhead {
  const SignalAhead({
    required this.intersection,
    required this.approach,
    required this.distance,
    required this.aspect,
  });

  final SignalIntersection intersection;
  final StopApproach approach;
  final double distance;
  final SignalAspect aspect;
}

/// Manages active [SignalIntersection]s across all loaded town tiles.
class SignalController {
  static const mainGreen = 24.0;
  static const mainYellow = 4.0;
  static const allRed = 1.5;
  static const crossGreen = 14.0;
  static const crossYellow = 4.0;
  static const cycle =
      mainGreen + mainYellow + allRed + crossGreen + crossYellow + allRed;

  final _byTile = <Object, List<SignalIntersection>>{};
  final _all = <SignalIntersection>[];

  List<SignalIntersection> get intersections => _all;

  void addTile(Object owner, List<SignalIntersection> list) {
    removeTile(owner);
    if (list.isEmpty) return;
    _byTile[owner] = list;
    _rebuild();
  }

  void removeTile(Object owner) {
    if (_byTile.remove(owner) != null) _rebuild();
  }

  void _rebuild() {
    _all.clear();
    for (final list in _byTile.values) {
      _all.addAll(list);
    }
  }

  /// Green-wave offset along Highway 1 so a car moving ~13.4 m/s (30 mph)
  /// catches a smooth progression of lights while cross streets get regular
  /// green phases.
  static double phaseOffset(SignalIntersection ix) {
    final coord = ix.isHighway ? ix.center.z : (ix.center.x + ix.center.z);
    final raw = (coord / 14.5) % cycle;
    return raw < 0 ? raw + cycle : raw;
  }

  /// Current 3-aspect colour for [axis] (0 = main/highway, 1 = cross street).
  static SignalAspect aspectFor(SignalIntersection ix, int axis, double time) {
    var t = (time + phaseOffset(ix)) % cycle;
    if (t < 0) t += cycle;
    if (axis == 0) {
      if (t < mainGreen) return SignalAspect.green;
      if (t < mainGreen + mainYellow) return SignalAspect.yellow;
      return SignalAspect.red;
    }
    final crossStart = mainGreen + mainYellow + allRed;
    if (t < crossStart) return SignalAspect.red;
    if (t < crossStart + crossGreen) return SignalAspect.green;
    if (t < crossStart + crossGreen + crossYellow) return SignalAspect.yellow;
    return SignalAspect.red;
  }

  /// Aspect facing an approach travelling along [heading] radians.
  static SignalAspect aspectForHeading(
    SignalIntersection ix,
    double heading,
    double time,
  ) {
    final fwd = V3(math.sin(heading), 0, -math.cos(heading));
    final mainFwd = V3(math.sin(ix.mainHeading), 0, -math.cos(ix.mainHeading));
    final axis = fwd.dot(mainFwd).abs() >= 0.65 ? 0 : 1;
    return aspectFor(ix, axis, time);
  }

  /// Finds the nearest signalized stop bar ahead of [pos] travelling along
  /// [heading], within [lookAhead] metres (or up to [allowPast] metres behind).
  SignalAhead? ahead(
    V3 pos,
    double heading,
    double time, {
    double lookAhead = 70.0,
    double allowPast = 1.5,
    bool highwayOnly = false,
  }) {
    if (_all.isEmpty) return null;
    final fwd = V3(math.sin(heading), 0, -math.cos(heading));
    final right = xzRight(fwd);
    SignalAhead? best;

    for (final ix in _all) {
      if (highwayOnly && !ix.isHighway) continue;
      final dx = ix.center.x - pos.x, dz = ix.center.z - pos.z;
      if (dx * dx + dz * dz > (lookAhead + 35) * (lookAhead + 35)) continue;

      for (final app in ix.stopLines) {
        if (highwayOnly && !app.isHighway) continue;
        // Must be travelling roughly in the same direction as this approach.
        if (fwd.dot(app.approachDir) < 0.78) continue;
        final toStop = app.stopPos - pos;
        final along = toStop.dot(fwd);
        if (along < -allowPast || along > lookAhead) continue;
        final lateral = toStop.dot(right).abs();
        if (lateral > app.halfWidth + 4.5) continue;

        if (best == null || along < best.distance) {
          best = SignalAhead(
            intersection: ix,
            approach: app,
            distance: along,
            aspect: aspectFor(ix, app.axis, time),
          );
        }
      }
    }
    return best;
  }

  /// Whether a signal at [at] keeps the highway stopped for the next
  /// [seconds]. True where there is no signal: then only the gaps count.
  bool holdsHighway(V3 at, double time, double seconds) {
    for (final ix in _all) {
      if (!ix.isHighway || xzDist(ix.center, at) > 35) continue;
      return aspectFor(ix, 0, time) == SignalAspect.red &&
          aspectFor(ix, 0, time + seconds) == SignalAspect.red;
    }
    return true;
  }

  /// Distance in metres to a RED (or non-clearable YELLOW) stop bar ahead,
  /// or `null` if the way ahead is green/clear.
  double? redStopDistance(
    V3 pos,
    double heading,
    double time, {
    double speed = 0,
    double lookAhead = 70.0,
    bool highwayOnly = false,
  }) {
    final s = ahead(
      pos,
      heading,
      time,
      lookAhead: lookAhead,
      highwayOnly: highwayOnly,
    );
    if (s == null) return null;
    if (s.aspect == SignalAspect.green) return null;
    // On yellow, if already too close to stop comfortably (< 1.2 s), proceed
    // through cleanly instead of slamming on brakes inside the crosswalk.
    if (s.aspect == SignalAspect.yellow && s.distance < speed * 1.15 + 2.5) {
      return null;
    }
    return math.max(0.0, s.distance);
  }
}

/// Monitors the player's car at signalized intersections so traffic checks
/// notice red-light violations and clean stops at red lights.
class PlayerSignalCheck {
  int redLightViolations = 0;
  int cleanStops = 0;

  final _lastAlong = <int, double>{};
  final _stoppedAt = <int>{};
  SignalAhead? activeSignal;

  /// Updates compliance state for one frame. Returns `'red_light'` or
  /// `'signal_stop'` when an event triggers, else `null`.
  String? update(
    SignalController controller,
    V3 pos,
    double heading,
    double speed,
    double time,
  ) {
    final next = controller.ahead(
      pos,
      heading,
      time,
      lookAhead: 55.0,
      allowPast: 6.0,
    );
    activeSignal = next;
    if (next == null) return null;

    final key =
        next.intersection.id * 8 +
        next.intersection.stopLines.indexOf(next.approach);
    final prev = _lastAlong[key];
    _lastAlong[key] = next.distance;

    // Clean stop: came nearly to a halt within 10 m before a red light.
    if (next.aspect == SignalAspect.red &&
        next.distance > 0.2 &&
        next.distance < 10.0 &&
        speed.abs() < 1.0 &&
        _stoppedAt.add(key)) {
      cleanStops++;
      return 'signal_stop';
    }
    if (next.aspect == SignalAspect.green) {
      _stoppedAt.remove(key);
    }

    // Red-light violation: crossed from before the stop line (> 0.5 m) to past
    // it (<= 0.5 m) at speed while the light was solid red.
    if (prev != null &&
        prev > 0.5 &&
        next.distance <= 0.5 &&
        next.aspect == SignalAspect.red &&
        speed > 3.5) {
      redLightViolations++;
      _lastAlong.remove(key);
      return 'red_light';
    }
    return null;
  }

  void reset() {
    _lastAlong.clear();
    _stoppedAt.clear();
    activeSignal = null;
  }
}
