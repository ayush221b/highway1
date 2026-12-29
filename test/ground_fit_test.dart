@Tags(['route'])
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/road_line.dart';

import 'support/route_ground.dart';

export 'support/route_ground.dart';

void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  // The whole route in [parts] pieces, so they can run side by side.
  final parts = int.parse(Platform.environment['PARTS'] ?? '12');
  final only = int.tryParse(Platform.environment['PART'] ?? '');
  final step = double.parse(Platform.environment['STEP'] ?? '9');
  for (final part in only == null ? List.generate(parts, (i) => i) : [only]) {
    test(
      'wheels touch what is drawn, part ${part + 1} of $parts',
      () {
        final (south, norths) = loadRoads(dir);
        final roads = [south, ...norths];
        final ground = RealGround(dir, roads);
        final surface = DriveSurface(roads, ground);
        final worst = <(double, String)>[];
        var joint = 0.0;
        var checked = 0, buried = 0, off = 0;
        for (final (k, road) in roads.indexed) {
          final from = road.length * part / parts;
          final to = road.length * (part + 1) / parts;
          surface.lost();
          for (var s = from + 3; s < to - 3; s += step) {
            final p = road.at(s), pave = Pavement.of(p);
            if (p.kind == RoadKind.tunnel) continue;
            for (final f in const [.02, .2, .35, .5, .65, .8, .98]) {
              final o = pave.left + (pave.right - pave.left) * f;
              final x = p.position.x + p.right.x * o,
                  z = p.position.z + p.right.z * o;
              final top = DriveSurface.heightAcross(p, o);
              final g = ground.height(x, z);
              if (g == null) continue;
              checked++;
              final felt = surface.sample(x, z, top).height;
              var seen = math.max(top, g);
              for (final other in roads) {
                if (identical(other, road) || !other.passesNear(x, z)) continue;
                final q = other.at(other.project(x, z)), pv = Pavement.of(q);
                final dx = x - q.position.x, dz = z - q.position.z;
                final across = dx * q.right.x + dz * q.right.z;
                final along = dx * q.forward.x + dz * q.forward.z;
                final plane = DriveSurface.heightAcross(q, across);
                if (along.abs() > 1.4 || (plane - top).abs() > 1) continue;
                if (across < pv.left - .28 || across > pv.right + .28) continue;
                if (plane > seen) seen = plane;
                joint = math.max(joint, (plane - top).abs());
              }
              if (g > top + .01) buried++;
              final miss = felt - seen;
              if (miss.abs() > .05) {
                off++;
                worst.add((
                  miss.abs(),
                  'road $k km ${(s / 1000).toStringAsFixed(2)} across ${o.toStringAsFixed(1)}: wheel ${miss > 0 ? 'floats' : 'sinks'} ${(miss.abs() * 100).round()} cm (ground ${(g - top).toStringAsFixed(2)} over road) ${p.kind.name}',
                ));
              }
            }
          }
        }
        worst.sort((a, b) => b.$1.compareTo(a.$1));
        // ignore: avoid_print
        print(
          'checked $checked, ground over the road at $buried, wheel off by >5 cm at $off, tallest step between carriageways ${(joint * 100).round()} cm\n${worst.take(25).map((w) => w.$2).join('\n')}',
        );
        // A handful of points where two carriageways join may be a little off.
        expect(off, lessThan(6));
        expect(worst.isEmpty ? 0 : worst.first.$1, lessThan(.08));
      },
      timeout: const Timeout(Duration(minutes: 5)),
      skip: File('$dir/road.json').existsSync() ? false : 'needs route_data',
    );
  }
}
