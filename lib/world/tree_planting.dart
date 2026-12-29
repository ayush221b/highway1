import 'dart:math' as math;

import '../core/contracts.dart';
import '../core/solids.dart';
import '../core/road_bed.dart';
import 'regions.dart';
import 'town_cover.dart';
import 'clearance.dart';
import 'tree_data.dart';

/// Bounds in model space for both variants and both mesh levels. A leaning
/// cypress can reach much farther to one side than half its mapped width.
class TreeBounds {
  static const _steps = 32;
  final _radii = [for (final _ in TreeModel.values) List.filled(_steps, 0.0)];
  final _root = List.filled(TreeModel.values.length, 0.0);
  final _top = List.filled(TreeModel.values.length, 1.0);

  void include(TreeMesh mesh) {
    final id = mesh.model.index, profile = _radii[id];
    final p = mesh.positions, ix = mesh.indices;
    // Include the entire triangle in the lowest band it touches. A branch
    // can slope into the lane between the measured heights of its ends.
    for (var i = 0; i < ix.length; i += 3) {
      var bottom = 1.0, r2 = 0.0;
      for (var j = 0; j < 3; j++) {
        final v = ix[i + j] * 3;
        final x = p[v], y = p[v + 1], z = p[v + 2];
        bottom = math.min(bottom, y);
        _top[id] = math.max(_top[id], y);
        r2 = math.max(r2, x * x + z * z);
      }
      _root[id] = math.max(_root[id], -bottom);
      final band = (bottom * _steps).floor().clamp(0, _steps - 1);
      profile[band] = math.max(profile[band], math.sqrt(r2));
    }
    for (var i = 1; i < _steps; i++) {
      profile[i] = math.max(profile[i], profile[i - 1]);
    }
  }

  Footprint footprint(
    TreeModel model,
    V3 foot,
    double height,
    double width, {
    double? depth,
    double well = 0,
  }) {
    final id = model.index, profile = _radii[id];
    final shrub = model == TreeModel.shrub;
    // grove.fmat scales stems by height and crowns by measured width. The
    // portrait faces the camera. Allow for the shader's 5 cm wind movement.
    final spread = math.max(width, depth ?? width) / model.width;
    final scale = shrub ? spread : math.max(height, spread);
    final crown = math.max(width * .5, profile.last * scale) + .055;
    final band = (2.25 * _steps / math.max(height, .01)).floor().clamp(
      0,
      _steps - 1,
    );
    final low = math.max(profile[band] * scale + .055, model.radius(height));
    // A well is a 1.25 m square. Its diagonal must also fit the sidewalk.
    final radius = shrub ? crown : math.max(low, .885 * well);
    final sink = math.max(
      .3,
      _root[id] * height * (model == TreeModel.redwood ? 2.7 : 1),
    );
    return Footprint(
      foot - V3(0, sink, 0),
      radius,
      _top[id] * height + sink,
      crown: shrub ? 0 : crown,
    );
  }
}

/// Shared by the live stand and the pure Dart route audit. Only an approved
/// tree gets a picture, near meshes, a well or a finite collision post.
abstract class TreePlanting {
  TreePlanting(this.bounds, this.clearance);
  final TreeBounds bounds;
  final Clearance? clearance;

  Post? inventory(TownCover town, int i, int ix, double x, double y, double z) {
    final tr = town.trees[i];
    final region = RegionSample.at(x, z, y);
    final seed = i * 131 + ix * 17;
    final sp = tr.kind == '0' && town.inGoldenGatePark(tr.x, tr.z)
        ? TreeSpecies.parkTree(0, seed)
        : TreeSpecies.fromTag(tr.kind, region, seed);
    final angle = ((i * 59) % 360) * math.pi / 180;
    final model = TreeModel.of(sp);
    final tall = tr.height;
    final width = tr.crown > 0 ? tr.crown : tall * model.width;
    return plant(model, x, y, z, tall, angle, width, 1, (i % 19) / 19, 0);
  }

  void hedge(
    HeightGrid t,
    double ax,
    double az,
    double bx,
    double bz,
    double height,
    math.Random rng,
  ) {
    final dx = bx - ax, dz = bz - az;
    final len = math.sqrt(dx * dx + dz * dz);
    if (len < .01) return;
    final steps = (len / 1.4).ceil().clamp(1, 1024);
    final yaw = math.atan2(-dz, dx);
    for (var k = 0; k < steps; k++) {
      final u = (k + 0.5) / steps;
      final hx = ax + dx * u, hz = az + dz * u;
      if (hx < t.x0 ||
          hx >= t.x0 + t.size ||
          hz < t.z0 ||
          hz >= t.z0 + t.size) {
        continue;
      }
      final scale = .97 + .06 * rng.nextDouble();
      plant(
        TreeModel.shrub,
        hx,
        t.height(hx, hz),
        hz,
        height * scale,
        yaw + (k.isOdd ? math.pi : 0),
        len / steps * 1.38,
        .92,
        rng.nextDouble(),
        0,
        depth: .88,
        kind: 'hedge',
      );
    }
  }

  Post? plant(
    TreeModel model,
    double x,
    double y,
    double z,
    double height,
    double yaw,
    double width,
    double shade,
    double hue,
    double warm, {
    double? depth,
    bool river = false,
    double well = 0,
    GroundHeight? ground,
    bool Function(V3)? suitable,
    String? kind,
  }) {
    final solid = model != TreeModel.shrub;
    final foot = V3(x, y, z);
    final shape = bounds.footprint(
      model,
      foot,
      height,
      width,
      depth: depth,
      well: well,
    );
    final sink = y - shape.base.y;
    var base = shape.base;
    if (clearance case final rule?) {
      final placed = rule.place(
        kind ?? (solid ? 'tree' : 'shrub'),
        shape,
        solid: solid,
        ground: ground == null ? null : (x, z) => ground(x, z) - sink,
        suitable: suitable,
      );
      if (placed == null) return null;
      base = placed.base;
    }
    drawTree(
      model,
      base.x,
      base.y + sink,
      base.z,
      height,
      yaw,
      width,
      shade,
      hue,
      warm,
      depth: depth,
      river: river,
    );
    if (!solid) return null;
    return Post(
      base.x,
      base.z,
      model.radius(height),
      base.y,
      base.y + shape.height,
      Solid.tree,
    );
  }

  void drawTree(
    TreeModel model,
    double x,
    double y,
    double z,
    double height,
    double yaw,
    double width,
    double shade,
    double hue,
    double warm, {
    double? depth,
    bool river = false,
  });
}
