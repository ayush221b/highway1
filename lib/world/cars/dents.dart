part of 'player_car_view.dart';

/// One smooth displacement field for every piece of the shell, including
/// vertices shared across material seams. Always start at factory geometry.
class DentShape {
  DentShape(Dent dent) : hit = dent.hit, severity = math.sqrt(dent.energy) {
    final at = hit.at;
    end = hit.end;
    final square = end && !hit.narrow && hit.push.z.abs() > .96;
    // Collision corners sit outside the rounded bumper. A square wall
    // engages the whole crossmember, a post leaves a narrow bite.
    along = end
        ? at.x.clamp(-.82, .82) * (square ? 1 - severity * .91 : 1)
        : at.z.clamp(-1.96, 1.72);
    face = switch (hit.side) {
      Side.front => -2.16,
      Side.rear => 1.88,
      Side.left => -1.02,
      Side.right => 1.02,
    };
    height = (Car.comHeight + at.y).clamp(.28, .82);
    spread = hit.narrow
        ? .35 + .46 * severity
        : end
        ? .58 + (square ? 1.28 : .64) * severity
        : 1.22 + .62 * severity;
    depth = (end ? .55 : .36) + .46 * severity;
  }

  final Blow hit;
  final double severity;
  late final bool end;
  late final double along, face, height, spread, depth;

  double weight(double x, double y, double z) {
    final a = ((end ? x : z) - along) / spread;
    final b = ((end ? z : x) - face) / depth;
    final c = (y - height) / (.34 + severity * .57);
    final d = 1 - a * a - b * b - c * c;
    return d <= 0 ? 0 : d * d * (3 - 2 * d) * severity;
  }

  bool breaks(bool front, bool left) {
    if (severity < .64) return false;
    if (!end) return (face < 0) == left && (front ? along < -1.2 : along > 1.1);
    return (face < 0) == front &&
        ((left ? -.63 : .63) - along).abs() < spread * .8;
  }

  // Hold the passenger cell and the swept volumes of the tyres fixed.
  // Taper to those boundaries so a crease never cuts through an arch.
  void bend(Float32List p, int i, double crushWeight) {
    final x = p[i], y = p[i + 1], z = p[i + 2];
    final axle = (z.abs() - 1.35).abs();
    final side = ((x.abs() - .44) / .20).clamp(0.0, 1.0);
    final arch = ((axle - .44) / .46).clamp(0.0, 1.0);
    final above = ((y - .8) / .16).clamp(0.0, 1.0);
    final room = 1 - side * (1 - arch) * (1 - above);
    final cell = end
        ? ((z.abs() - 1.1) / .86).clamp(0.0, 1.0)
        : ((x.abs() - .59) / .38).clamp(0.0, 1.0);
    final crush = crushWeight * cell * room;
    if (crush == 0) return;
    final u = end ? x : z, v = end ? z : x;
    // Carry one broad crease across the rail, broken up by shorter folds.
    final crease = math.sin(7 * u - 4 * v + y * 5);
    final fold =
        math.sin(u * 9 + y * 19 + v * 7 + crease * 1.55) * .62 +
        math.sin(v * 21 - u * 5 - y * 12) * .38;
    final inset = crush * ((end ? .415 : .235) + fold * .055);
    p[i] += hit.push.x * inset;
    // Even at full lock the compressed panel must stop outside the tyre.
    final travel = hit.push.z * inset;
    final limit = math.max(0.0, axle - .44);
    p[i + 2] += x.abs() > .62 && y < .8 ? travel.clamp(-limit, limit) : travel;
    // The bonnet buckles above the crushed beam. Lower folds hang down.
    final ridge = end ? ((y - .4) * 4).clamp(-.4, 1.0) : .0;
    p[i + 1] +=
        crush *
        ((end ? .053 : .035) * fold +
            ridge * (.115 + .072 * math.sin(v * 19 + u * 2 + crease)));
  }
}

bool _bendAt(List<DentShape> hits, Float32List p, int i) {
  var best = 0.0;
  DentShape? strongest;
  for (var k = 0; k < hits.length; k++) {
    final h = hits[k];
    final w = h.weight(p[i], p[i + 1], p[i + 2]);
    if (w > best) {
      strongest = h;
      best = w;
    }
  }
  if (strongest == null) return false;
  strongest.bend(p, i, best);
  return true;
}

/// Move the face and its backing together, relative to the factory mount.
class PlateMount {
  PlateMount(this._node) : _rest = _node.localTransform.clone();

  final Node _node;
  final vm.Matrix4 _rest;

  void update(CarDamage? damage, List<DentShape> hits) {
    final centre = _rest.getTranslation();
    final front = centre.z < 0;
    _node.visible = !front || (damage?.front ?? 0) <= .6;
    final pose = _rest.clone();
    if (damage == null ||
        !_node.visible ||
        (front ? damage.front : damage.rear) == 0) {
      _node.localTransform = pose;
      return;
    }
    if (!front) {
      // Let the fixing on the struck side sag.
      var tilt = 0.0;
      for (final h in hits) {
        if (h.hit.side == Side.rear && h.severity > tilt.abs()) {
          tilt = h.hit.at.x < 0 ? h.severity : -h.severity;
        }
      }
      pose.rotateZ(tilt * .40);
      centre.y -= .035 * tilt.abs();
      pose.setTranslation(centre);
    }

    // Seat a rigid plate on the least crushed part of the bumper.
    var inset = double.infinity;
    for (final x in const [-.16, .0, .16]) {
      for (final y in const [-.085, .085]) {
        final point = pose.transform3(vm.Vector3(x, y, 0));
        final z = point.z;
        _bendAt(hits, point.storage, 0);
        inset = math.min(inset, (point.z - z).abs());
      }
    }
    centre.z -= centre.z.sign * inset;
    pose.setTranslation(centre);
    _node.localTransform = pose;
  }
}

class _Dents {
  _Dents(Node plates) : _plates = plates.children.map(PlateMount.new).toList();

  final List<PlateMount> _plates;
  final parts = <_Panel>[];
  final _broken = _finish(.013, .012, .011, .76);
  final _lights =
      <({MeshPrimitive part, Material lit, bool front, bool left})>[];
  final out = [false, false];
  final _budget = Stopwatch();
  Iterator<void>? _pending;
  bool get busy => _pending != null;
  int _revision = 0;
  CarDamage? _shown;

  /// Split only the small lamp index lists, so each corner can go dark.
  Mesh lamp(String slot, _Panel panel, Material lit) {
    final primitives = <MeshPrimitive>[];
    final ix = panel.indices, p = panel.rest;
    for (final left in [true, false]) {
      final half = <int>[];
      for (var i = 0; i < ix.length; i += 3) {
        final x = p[3 * ix[i]] + p[3 * ix[i + 1]] + p[3 * ix[i + 2]];
        if ((x < 0) == left) half.addAll([ix[i], ix[i + 1], ix[i + 2]]);
      }
      final primitive = MeshPrimitive(panel.geometry(half), lit);
      primitives.add(primitive);
      _lights.add((
        part: primitive,
        lit: lit,
        front: slot == 'head',
        left: left,
      ));
    }
    return Mesh.primitives(primitives: primitives);
  }

  void update(CarDamage? damage) {
    // Finish the current pass during a long scrape, then coalesce all
    // intervening contacts. Repair always cancels unfinished work.
    final revision = damage?.revision ?? 0;
    if (damage != _shown ||
        (revision != _revision && _pending == null) ||
        (revision != _revision && damage?.total == 0)) {
      _shown = damage;
      _revision = revision;
      final hits = [
        for (final d in damage?.dents ?? const <Dent>[]) DentShape(d),
      ];
      for (final plate in _plates) {
        plate.update(damage, hits);
      }
      for (final lamp in _lights) {
        final off = hits.any((h) => h.breaks(lamp.front, lamp.left));
        lamp.part.material = off ? _broken : lamp.lit;
        if (lamp.front) out[lamp.left ? 0 : 1] = off;
      }
      _pending = _apply(hits).iterator;
    }
    if (_pending == null) return;
    _budget
      ..reset()
      ..start();
    while (_budget.elapsedMicroseconds < 800) {
      if (!_pending!.moveNext()) {
        _pending = null;
        break;
      }
    }
    _budget.stop();
  }

  Iterable<void> _apply(List<DentShape> hits) sync* {
    for (final part in parts) {
      yield* part.apply(hits);
    }
  }
}

class _Panel {
  _Panel(this.rest, this.normals, this.indices, {this.mark});
  final Float32List rest, normals;
  final Uint32List indices;
  final _Mark? mark;
  final _meshes = <MeshGeometry>[];
  late final _positions = Float32List.fromList(rest);
  late final _uploaded = Float32List.fromList(rest);
  late final _normals = Float32List(rest.length);
  bool _bent = false;

  MeshGeometry geometry(
    List<int> triangles, {
    Float32List? uv,
    Float32List? tangents,
  }) {
    final mesh = MeshGeometry.fromArrays(
      positions: rest,
      normals: normals,
      indices: triangles,
      texCoords: uv,
      tangents: tangents,
      storage: GeometryStorage.updatable,
    );
    _meshes.add(mesh);
    return mesh;
  }

  Iterable<void> apply(List<DentShape> hits) sync* {
    if (hits.isEmpty && !_bent && mark?.node.visible != true) return;
    final p = _positions, n = _normals;
    p.setAll(0, rest);
    var touched = false;
    if (hits.isNotEmpty) {
      for (var i = 0; i < p.length; i += 3) {
        if (i % 6144 == 0) yield null;
        if (!_bendAt(hits, p, i)) continue;
        if (p[i] != rest[i] ||
            p[i + 1] != rest[i + 1] ||
            p[i + 2] != rest[i + 2]) {
          touched = true;
        }
      }
    }
    // A second knock on the nose need not re-upload an earlier bent tail.
    var first = 0, last = p.length - 1;
    if (touched || _bent) {
      while (first <= last && p[first] == _uploaded[first]) {
        first++;
      }
      while (last >= first && p[last] == _uploaded[last]) {
        last--;
      }
    }
    if ((touched || _bent) && first <= last) {
      if (touched) {
        yield* _recalculate();
      } else {
        n.setAll(0, normals);
      }
      yield null;
      for (final mesh in _meshes) {
        mesh
          ..updatePositions(
            p,
            dirtyStart: first ~/ 3,
            dirtyCount: last ~/ 3 - first ~/ 3 + 1,
          )
          ..updateNormals(n);
      }
      _uploaded.setRange(first, last + 1, p, first);
      _bent = touched;
    }
    if (mark != null) {
      yield* mark!.project(this, hits);
    }
    yield null;
  }

  // Area-weighted face normals on the moved vertices and their neighbours.
  // Keep authored normals on every untouched face, including hard seams.
  Iterable<void> _recalculate() sync* {
    final p = _positions, n = _normals;
    n.fillRange(0, n.length, 0);
    final dirty = Uint8List(p.length ~/ 3);
    bool moved(int i) =>
        p[i] != rest[i] || p[i + 1] != rest[i + 1] || p[i + 2] != rest[i + 2];
    for (var i = 0; i < indices.length; i += 3) {
      if (i % 12288 == 0) yield null;
      final a = indices[i] * 3, b = indices[i + 1] * 3, c = indices[i + 2] * 3;
      final ux = p[b] - p[a],
          uy = p[b + 1] - p[a + 1],
          uz = p[b + 2] - p[a + 2];
      final vx = p[c] - p[a],
          vy = p[c + 1] - p[a + 1],
          vz = p[c + 2] - p[a + 2];
      final x = uy * vz - uz * vy, y = uz * vx - ux * vz, z = ux * vy - uy * vx;
      final changed = moved(a) || moved(b) || moved(c);
      for (var k = i; k < i + 3; k++) {
        final j = indices[k] * 3;
        if (changed) dirty[indices[k]] = 1;
        n[j] += x;
        n[j + 1] += y;
        n[j + 2] += z;
      }
    }
    for (var i = 0; i < n.length; i += 3) {
      if (i % 12288 == 0) yield null;
      final x = n[i], y = n[i + 1], z = n[i + 2];
      final l = x * x + y * y + z * z;
      if (dirty[i ~/ 3] == 0 || l < 1e-20) {
        n[i] = normals[i];
        n[i + 1] = normals[i + 1];
        n[i + 2] = normals[i + 2];
      } else {
        final scale = 1 / math.sqrt(l);
        n[i] *= scale;
        n[i + 1] *= scale;
        n[i + 2] *= scale;
      }
    }
  }
}

/// A thin layer on the actual bent triangles. Only this patch of paint
/// loses its clear coat; the factory paint and flake outside it stay intact.
class _Mark {
  _Mark(this.glass);
  final bool glass;
  final _mesh = MeshGeometry.fromArrays(
    positions: Float32List(0),
    indices: const [],
    storage: GeometryStorage.updatable,
  );
  late final node =
      Node(
          name: glass ? 'Fractures' : 'Scuffed primer',
          mesh: Mesh(
            _mesh,
            _finish(1, 1, 1, glass ? .28 : .81)
              ..doubleSided = true
              ..alphaMode = AlphaMode.blend
              ..baseColorTexture = _texture(glass),
          ),
        )
        ..visible = false
        ..shadowCastingMode = ShadowCastingMode.off;

  Iterable<void> project(_Panel part, List<DentShape> hits) sync* {
    final rest = part.rest, idx = part.indices;
    final p = part._positions, n = part._bent ? part._normals : part.normals;
    final pos = <double>[],
        norm = <double>[],
        uv = <double>[],
        triangles = <int>[];
    for (final h in hits) {
      if (glass && h.severity < .68) continue;
      final end = h.end;
      final centre = glass
          ? h.along.clamp(end ? -.48 : -.55, end ? .48 : .6)
          : h.along;
      final width = glass
          ? 1.3
          : h.spread *
                (h.hit.narrow
                    ? 1.05
                    : end
                    ? 1.18
                    : 1.62);
      final height = glass ? (end ? 1.16 : .55) : .16 + .38 * h.severity;
      final map = Int32List(rest.length ~/ 3);
      for (var i = 0; i < rest.length; i += 3) {
        if (i % 12288 == 0) yield null;
        final x = rest[i], y = rest[i + 1], z = rest[i + 2];
        final across = end ? x : z;
        final depth = (end ? z : x) * h.face.sign;
        if (depth < (glass ? .38 : h.face.abs() - .52)) continue;
        final a = (across - centre) / width;
        if (a.abs() > .7) continue;
        final b = glass
            ? (end ? (1.08 - depth) : y - .94) / height
            : (y - h.height + .28 * (h.face.abs() - depth)) / height + .065 * a;
        if (b.abs() > .76) continue;
        map[i ~/ 3] = 1 + pos.length ~/ 3;
        uv
          ..add(.5 + a)
          ..add(.5 + b);
        for (var k = i; k < i + 3; k++) {
          pos.add(p[k] + .0016 * n[k]);
          norm.add(n[k]);
        }
      }
      for (var i = 0; i < idx.length; i += 3) {
        if (i % 24576 == 0) yield null;
        final a = map[idx[i]], b = map[idx[i + 1]], c = map[idx[i + 2]];
        if (a == 0 || b == 0 || c == 0) continue;
        triangles
          ..add(a - 1)
          ..add(b - 1)
          ..add(c - 1);
      }
    }
    if (triangles.isEmpty) {
      node.visible = false;
      return;
    }
    yield null;
    _mesh.rebuild(
      positions: Float32List.fromList(pos),
      normals: Float32List.fromList(norm),
      texCoords: Float32List.fromList(uv),
      indices: triangles,
    );
    node.visible = true;
  }

  // Prepare the torn streaks and a branching impact star once at load time.
  static Texture2D _texture(bool glass) {
    const size = 256;
    final pixels = Uint8List(size * size * 4);
    final rand = math.Random(712);
    double noise() => rand.nextDouble() - .5;
    void dot(int x, int y, int gray, int alpha) {
      if (x < 1 || x >= size - 1 || y < 1 || y >= size - 1) return;
      final i = (x + y * size) * 4;
      pixels[i] = gray;
      pixels[i + 1] = gray;
      pixels[i + 2] = gray + 5;
      pixels[i + 3] = alpha;
    }

    if (glass) {
      void ray(double x, double y, double angle, int steps) {
        for (var i = 0; i < steps; i++) {
          if (i % 7 == 0) angle += noise() * .78;
          if (steps > 60 && i % 27 == 10) {
            ray(x, y, angle + noise() * 2.9, 18 + rand.nextInt(31));
          }
          x += math.cos(angle);
          y += math.sin(angle);
          dot(x.round(), y.round(), 228, 75 + rand.nextInt(134));
        }
      }

      for (var i = 0; i < 22; i++) {
        ray(128, 128, i * .286 + noise() * .2, 32 + rand.nextInt(96));
      }
    } else {
      for (var y = 1; y < 255; y++) {
        final line = noise();
        for (var x = 1; x < 255; x++) {
          final a = (x - 128) / 121, b = (y - 128) / 100;
          final wear = (1 - a * a - b * b + line * .23 + noise() * .15).clamp(
            0.0,
            1.0,
          );
          if (wear > 0) {
            dot(
              x,
              y,
              (85 + line * 36 + noise() * 40).round(),
              (193 * wear).round(),
            );
          }
        }
      }
      for (var i = 0; i < 79; i++) {
        final y = 128 + noise() * 146, length = 18 + rand.nextInt(174);
        final start = 128 + noise() * (230 - length) - length * .5;
        final tone = rand.nextBool() ? 38 : 132 + rand.nextInt(70);
        final slope = noise() * .09;
        for (var j = 0; j < length; j++) {
          if (noise() > .33) continue;
          final w = (math.sin(j * math.pi / length) * (i % 6 == 0 ? 2.7 : 1.05))
              .ceil();
          for (var k = 0; k < w; k++) {
            dot(
              (start + j).round(),
              (y + slope * j + noise()).round() + k,
              tone,
              160 + rand.nextInt(94),
            );
          }
        }
      }
    }
    return Texture2D.fromPixels(
      pixels,
      size,
      size,
      sampling: TextureSampling.data,
    );
  }
}
