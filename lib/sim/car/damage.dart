import 'dart:convert';
import 'dart:math' as math;

import '../../core/contracts.dart';
import '../../core/solids.dart';

/// One knock, in the car's own frame: right, up, back, metres from the centre
/// of mass.
class Blow {
  const Blow(this.at, this.push, this.speed, this.into);
  final V3 at;

  /// Unit direction the bodywork is pushed in.
  final V3 push;

  /// Closing speed, m/s.
  final double speed;
  final Solid into;
}

enum Side { front, rear, left, right }

extension Impact on Blow {
  // Wall contacts are reported at the corners. The normal distinguishes
  // sliding along the wall from driving straight into it.
  Side get side => push.z.abs() > push.x.abs()
      ? (push.z > 0 ? Side.front : Side.rear)
      : (push.x > 0 ? Side.left : Side.right);

  bool get end => side == Side.front || side == Side.rear;
  bool get narrow =>
      into == Solid.pole || into == Solid.sign || into == Solid.tree;

  double get energy {
    if (speed <= 3 || !speed.isFinite) return 0;
    // Kinetic energy above the bumper's elastic range. Traffic already
    // shares the change in speed with us in the collision solver.
    final scale = switch (into) {
      Solid.marker => 0.0,
      Solid.sign => .38,
      Solid.car => .8,
      Solid.rail => .86,
      Solid.pole => .94,
      Solid.tree => 1.12,
      _ => 1.0,
    };
    return scale * (speed * speed - 9) / 625;
  }
}

typedef Dent = ({Blow hit, double energy});

/// Keep the strongest contact in each panel and the energy absorbed there.
/// Even a whole drive spent rubbing a rail takes at most 16 records.
class CarDamage {
  double front = 0, rear = 0, left = 0, right = 0;
  final _panels = <(Side, int), Dent>{};
  Iterable<Dent> get dents => _panels.values;
  int revision = 0;

  double get total => 1 - (1 - front) * (1 - rear) * (1 - left) * (1 - right);

  /// Beyond driving. The engine is gone until the car is repaired.
  bool get wrecked =>
      total >= .97 || [front, rear, left, right].any((side) => side >= .94);

  void take(Blow blow) {
    if (blow.energy > 0) _add(blow, blow.energy);
  }

  void _add(Blow hit, double energy) {
    final panel = hit.end
        ? hit.at.x.round().clamp(-1, 1)
        : hit.at.z.round().clamp(-2, 2);
    final key = (hit.side, panel);
    final old = _panels[key];
    final amount = math.min(energy, 1 - (old?.energy ?? 0.0));
    if (amount <= 0) return;
    _panels[key] = (
      hit: old != null && old.hit.energy >= hit.energy ? old.hit : hit,
      energy: (old?.energy ?? 0) + amount,
    );
    switch (hit.side) {
      case Side.front:
        front = math.min(1, front + amount);
      case Side.rear:
        rear = math.min(1, rear + amount);
      case Side.left:
        left = math.min(1, left + amount);
      case Side.right:
        right = math.min(1, right + amount);
    }
    revision++;
  }

  void repair() {
    front = rear = left = right = 0;
    _panels.clear();
    revision++;
  }

  String save() => jsonEncode([
    for (final d in dents)
      [
        d.hit.into.name,
        d.hit.speed,
        d.hit.at.x,
        d.hit.at.y,
        d.hit.at.z,
        d.hit.push.x,
        d.hit.push.y,
        d.hit.push.z,
        d.energy,
      ],
  ]);

  /// Parse into a fresh car so a truncated save can't apply half a repair.
  static CarDamage load(String saved) {
    final damage = CarDamage();
    final rows = jsonDecode(saved);
    if (rows is! List || rows.length > 16) {
      throw const FormatException('Invalid panels');
    }
    for (final row in rows) {
      if (row case [
        String name,
        num speed,
        num x,
        num y,
        num z,
        num a,
        num b,
        num c,
        num energy,
      ]) {
        final solid = Solid.values.asNameMap()[name];
        final at = V3(x.toDouble(), y.toDouble(), z.toDouble());
        final push = V3(a.toDouble(), b.toDouble(), c.toDouble());
        if (solid != null &&
            solid != Solid.marker &&
            speed > 3 &&
            speed.isFinite &&
            at.length <= 5 &&
            (push.length - 1).abs() < .01 &&
            energy > 0 &&
            energy <= 1) {
          damage._add(
            Blow(at, push, speed.toDouble(), solid),
            energy.toDouble(),
          );
          continue;
        }
      }
      throw const FormatException('Invalid impact');
    }
    return damage;
  }
}
