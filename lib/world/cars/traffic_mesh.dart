part of 'traffic_view.dart';

// Order matches traffic.fmat. Each surface shares vertices only with its
// own neighbours, keeping shut lines crisp and the stamped panels smooth.
enum _Surface {
  paint,
  glass,
  trim,
  alloy,
  stop,
  head,
  ivory,
  rubber,
  amber,
  steel,
}

typedef _Point = vm.Vector3;
final _up = _Point(0, 1, 0), _right = _Point(1, 0, 0), _back = _Point(0, 0, 1);

class _Mesh {
  final _positions = <double>[], _normals = <double>[], _uv = <double>[];
  final _indices = <int>[];
  int get triangles => _indices.length ~/ 3;

  _Point form(_Point p) => p;

  /// Loft a grid between ordered sections. Normals are area weighted.
  void patch(
    _Surface surface,
    int columns,
    int rows,
    _Point outward,
    _Point Function(int i, int j) at, {
    _Point Function(int i, int j)? normalAt,
    double Function(int i)? doorCoord,
  }) {
    final base = _positions.length ~/ 3;
    final verts = <_Point>[], normals = <_Point>[];
    for (var j = 0; j <= rows; ++j) {
      for (var i = 0; i <= columns; ++i) {
        verts.add(form(at(i, j)));
        normals.add(_Point.zero());
      }
    }
    void face(int a, int b, int c) {
      final normal = (verts[b] - verts[a]).cross(verts[c] - verts[a]);
      if (normal.length2 < 1e-16) return;
      final flip = normal.dot(outward) < 0;
      if (flip) normal.negate();
      _indices.addAll([base + a, base + (flip ? c : b), base + (flip ? b : c)]);
      for (final k in [a, b, c]) {
        normals[k].add(normal);
      }
    }

    for (var j = 0; j < rows; ++j) {
      for (var i = 0; i < columns; ++i) {
        final a = j * (columns + 1) + i, b = a + columns + 1;
        face(a, a + 1, b);
        face(b, a + 1, b + 1);
      }
    }
    for (var k = 0; k < verts.length; ++k) {
      _positions.addAll(verts[k].storage);
      final normal =
          normalAt?.call(k % (columns + 1), k ~/ (columns + 1)) ?? normals[k];
      _normals.addAll((normal..normalize()).storage);
      _uv.addAll([
        surface.index.toDouble(),
        doorCoord?.call(k % (columns + 1)) ?? 4.0,
      ]);
    }
  }

  // Rounded horizontal outline with two rolled edges, for mirror housings,
  // roof pods, beds and freight boxes. Dimensions are full extents.
  void shell(_Surface s, _Point p, double w, double h, double l, double bevel) {
    final r = math.min(bevel, math.min(w, math.min(h, l)) * .47);
    final rings = [
      (-h / 2, r),
      (-h / 2 + r, 0.0),
      (h / 2 - r, 0.0),
      (h / 2, r),
    ];
    _Point vertex(int k, int j) {
      final (y, b) = rings[j];
      final a = ((k % 12) ~/ 3 + (k % 3) / 4) * math.pi / 2;
      final sx = k % 12 < 3 || k % 12 >= 9 ? 1 : -1;
      final sz = k % 12 < 6 ? 1 : -1;
      return p +
          _Point(
            sx * (w / 2 - r) + math.cos(a) * (r - b * .8),
            y,
            sz * (l / 2 - r) + math.sin(a) * (r - b * .8),
          );
    }

    for (var k = 0; k < 12; k++) {
      final dir = (vertex(k, 1) + vertex(k + 1, 1)) * .5 - p;
      dir.y = 0;
      patch(s, 1, 3, dir, (i, j) => vertex(k + i, j));
    }
    for (final j in [0, 3]) {
      final center = p + _up * rings[j].$1;
      patch(
        s,
        12,
        1,
        j == 0 ? -_up : _up,
        (i, b) => b == 0 ? center : vertex(i, j),
      );
    }
  }

  MeshGeometry build() => MeshGeometry.fromArrays(
    positions: Float32List.fromList(_positions),
    normals: Float32List.fromList(_normals),
    texCoords: Float32List.fromList(_uv),
    indices: _indices,
    retainCpuData: false,
  );
}

/// A unit-radius wheel, with the axle along X and the outer face towards +X.
/// Revolve a section through the beads and sidewall, then add five swept spokes.
_Mesh _wheelMesh() {
  final m = _Mesh();
  const steps = 24;
  _Point circle(double x, double r, double t) =>
      _Point(x, r * math.cos(t), r * math.sin(t));
  void band(_Surface s, double x0, double r0, double x1, double r1) {
    for (var i = 0; i < steps; i++) {
      final angle = (i + .5) * 2 * math.pi / steps;
      final normal = circle(r1 - r0, x0 - x1, angle);
      m.patch(
        s,
        1,
        1,
        normal,
        (a, b) => circle(
          b == 0 ? x0 : x1,
          b == 0 ? r0 : r1,
          (i + a) * 2 * math.pi / steps,
        ),
        normalAt: (a, b) =>
            circle(r1 - r0, x0 - x1, (i + a) * 2 * math.pi / steps),
      );
    }
  }

  const rubber = _Surface.rubber;
  // Sidewall shoulder and a thin machined rim lip catch oblique sun.
  band(rubber, .31, .66, .35, .77);
  band(rubber, .35, .77, .355, .795);
  band(rubber, .355, .795, .35, .83);
  band(rubber, .35, .83, .27, .98);
  band(rubber, .27, .98, .20, 1);
  band(rubber, .20, 1, -.23, 1);
  band(rubber, -.23, 1, -.32, .91);
  band(rubber, -.32, .91, -.32, 0);
  band(_Surface.alloy, .32, .6, .31, .66);
  band(_Surface.steel, .23, 0, .23, .6);
  band(_Surface.trim, .23, .6, .32, .6);
  band(_Surface.alloy, .36, 0, .36, .18);
  band(_Surface.steel, .36, .18, .24, .18);
  for (var i = 0; i < 5; i++) {
    final t = i * 2 * math.pi / 5;
    m.patch(_Surface.alloy, 3, 1, _right, (j, k) {
      final bevel = j == 0 || j == 3;
      return circle(
        (bevel ? .24 : .345) - k * .022,
        k == 0 ? .14 : .635,
        t + (j - 1.5) * (k == 0 ? .24 : .071) + k * .15,
      );
    });
  }
  return m;
}

// Distances from the axle midpoint are in metres. The cabin is defined by
// separate glass and roof stations so its rake and overhang vary by type.
enum _Body {
  saloon(4.76, 1.84, 1.43, .327, 2.78, .91, -1.32, -.43, .68, 1.64),
  hatchback(4.10, 1.78, 1.49, .309, 2.55, .89, -1.27, -.53, 1.34, 1.87),
  suv(4.86, 1.97, 1.77, .378, 2.88, 1.08, -1.42, -.65, 1.76, 2.24),
  pickup(5.48, 2.03, 1.84, .394, 3.35, 1.17, -1.31, -.61, .69, .89),
  camper(5.67, 2.04, 2.43, .37, 3.57, 1.13, -2.43, -1.75, 2.43, 2.65),
  wagon(4.68, 1.84, 1.54, .332, 2.74, .93, -1.34, -.48, 1.62, 2.08),
  coupe(4.52, 1.86, 1.34, .322, 2.68, .88, -1.25, -.30, .58, 1.58),
  boxTruck(6.62, 2.09, 2.29, .406, 4.02, 1.19, -3.01, -2.65, -1.33, -1.18);

  const _Body(
    this.length,
    this.width,
    this.height,
    this.radius,
    this.wheelbase,
    this.belt,
    this.cowl,
    this.frontRoof,
    this.rearRoof,
    this.deck,
  );
  final double length,
      width,
      height,
      radius,
      wheelbase,
      belt,
      cowl,
      frontRoof,
      rearRoof,
      deck;
}

double _mix(double a, double b, double t) => a + (b - a) * t;

class _Coachwork extends _Mesh {
  _Coachwork(this.type) {
    _lower();
    _cabin();
    _fascia(-1);
    _fascia(1);
    _details();
  }
  final _Body type;
  double get w => type.width / 2;
  double get l => type.length / 2;
  double get r => type.radius;
  double get sill => r * .55;
  double get belt => type.belt;
  double get axle => type.wheelbase / 2;

  double _end(double z) => ((z.abs() - l + .29) / .29).clamp(0.0, 1.0);
  double _width(double z) =>
      w - .029 * math.pow(z / l, 2) - .118 * math.pow(_end(z), 3);
  double _line(double z) =>
      belt + .025 * z / l - (z < 0 ? .099 : .043) * math.pow(_end(z), 2);
  double _crown(double z, double x) => _line(z) + .047 * (1 - x * x);
  double get _gap => r + .056;

  static const _levels = [0.0, .09, .35, .73, .90, 1.0];
  double _panelWidth(double z, int row) {
    final bulge = math.exp(-math.pow((z.abs() - axle) / .55, 2));
    return _width(z) +
        const [0.0, .009, .015, .022, .018, -.045][row] +
        .025 * bulge * (1 - row / 5);
  }

  // Sweep the extremities in plan view, then roll the bumper underneath
  // and the leading edge of the bonnet back. Apply this to the fittings too.
  @override
  _Point form(_Point p) {
    final front = p.z < 0;
    final flatRear =
        type == _Body.pickup || type == _Body.camper || type == _Body.boxTruck;
    if (!front && flatRear) return p;
    final t = ((p.z.abs() - l + .63) / .63).clamp(0.0, 1.0);
    if (t == 0) return p;
    final roll = math.max(0.0, p.y - belt * .62);
    final lip = math.max(0.0, .45 - p.y);
    final sweep = front ? .29 : .16;
    final offset =
        .08 -
        sweep * math.pow((p.x / w).abs(), 3) -
        (front ? 1.3 : .6) * roll * roll -
        1.72 * lip * lip;
    p.z += p.z.sign * t * t * (3 - 2 * t) * offset;
    return p;
  }

  List<double> get _dividers => switch (type) {
    _Body.boxTruck => [0.0, .06, .89, 1.0],
    _Body.pickup => [0.0, .05, .54, .595, .91, 1.0],
    _Body.camper => [0.0, .04, .243, .28, .55, .59, .88, 1.0],
    _Body.suv || _Body.wagon => [0.0, .045, .38, .42, .694, .725, .917, 1.0],
    _Body.coupe => [0.0, .05, .58, .625, .91, 1.0],
    _ => [0.0, .045, .463, .504, .889, 1.0],
  };

  // A coordinate measured in door lengths. The two reveals at 0 and 1
  // are filtered in the material, even when narrower than a pixel.
  void _lower() {
    final pillars = _dividers;
    final doorStart = _mix(type.cowl, type.deck, pillars[2]);
    final doorEnd = pillars.length > 4
        ? _mix(type.cowl, type.deck, pillars[4])
        : l + 1;
    const paint = _Surface.paint;
    final sections = <(double, double)>[];
    void flat(double a, double b, int n) {
      for (var i = 0; i < n; i++) {
        sections.add((_mix(a, b, i / n), sill));
      }
    }

    var start = -l;
    for (final z in [-axle, axle]) {
      flat(start, z - _gap - .028, 6);
      sections.add((z - _gap - .028, sill));
      for (var i = 0; i <= 16; ++i) {
        final t = i * math.pi / 16;
        sections.add((z - _gap * math.cos(t), r + _gap * math.sin(t)));
      }
      start = z + _gap + .028;
    }
    flat(start, l, 6);
    sections.add((l, sill));

    for (final side in [-1.0, 1.0]) {
      final outward = _right * side;
      _Point panel(int i, int j) {
        final (z, base) = sections[i];
        return _Point(
          side * _panelWidth(z, j),
          _mix(base, _line(z), _levels[j]),
          z,
        );
      }

      patch(
        paint,
        sections.length - 1,
        5,
        outward,
        panel,
        doorCoord: (i) => (sections[i].$1 - doorStart) / (doorEnd - doorStart),
        normalAt: (i, j) {
          final z = sections[i].$1;
          final tangent =
              form(
                _Point(side * _panelWidth(z + .005, j), _line(z), z + .005),
              ) -
              form(_Point(side * _panelWidth(z - .005, j), _line(z), z - .005));
          return _Point(
            side * math.max(.1, tangent.z / .01),
            const [-.27, -.09, -.035, .018, .29, 1.75][j],
            -side * tangent.x / .01,
          );
        },
      );
      // Return the stamping around the wheel cutouts and close the wells.
      patch(_Surface.trim, sections.length - 1, 1, -_up, (i, j) {
        final p = panel(i, 0);
        return j == 0 ? p : _Point(side * (w - .39), p.y, p.z);
      });
      patch(_Surface.trim, sections.length - 1, 1, outward, (i, j) {
        final (z, y) = sections[i];
        return _Point(side * (w - .39), j == 0 ? sill : y, z);
      });
      for (final z in [-axle, axle]) {
        final rugged =
            type == _Body.suv ||
            type == _Body.pickup ||
            type == _Body.camper ||
            type == _Body.boxTruck ||
            type == _Body.wagon;
        patch(rugged ? _Surface.trim : paint, 16, 2, outward, (i, j) {
          final a = i * math.pi / 16, rad = _gap + j * .013;
          final q = z - rad * math.cos(a);
          final x =
              _width(q) + .025 * math.exp(-math.pow((q.abs() - axle) / .55, 2));
          return _Point(
            side * (x + [.002, .014, .008][j]),
            r + rad * math.sin(a),
            q,
          );
        });
      }
      shell(
        _Surface.trim,
        _Point(side * (w - .03), sill + .006, 0),
        .08,
        .096,
        2 * (axle - _gap) - .02,
        .024,
      );
    }
    // Hood and deck follow the same shoulder curve as the side panels.
    final zs = sections.map((s) => s.$1).toSet().toList();
    patch(paint, 10, zs.length - 1, _up, (i, j) {
      final t = i / 5 - 1, z = zs[j];
      return _Point(
        t * _panelWidth(z, 5),
        _crown(z, t),
        z + z.sign * .058 * (1 - t * t) * _end(z),
      );
    });
    patch(
      _Surface.trim,
      1,
      1,
      -_up,
      (i, j) => _Point((i * 2 - 1) * (w - .39), sill, (j * 2 - 1) * l),
    );
  }

  // The cabin is one continuous skin. Trim, glazing and pillars occupy
  // adjacent faces of the same lattice, without decals hovering over it.
  void _cabin() {
    const paint = _Surface.paint, trim = _Surface.trim, glass = _Surface.glass;
    final van = type == _Body.camper || type == _Body.boxTruck;
    final h = type.height;
    final rows = [0.0, .08, .105, .48, .83, .9, 1.0];
    double zAt(double u, double v) => _mix(
      _mix(type.cowl, type.deck, u),
      _mix(type.frontRoof, type.rearRoof, u),
      v,
    );
    _Point point(double u, double v, double x) {
      final z = zAt(u, v);
      final arch = math.sin(u * math.pi);
      final roll = math.pow(v, 6).toDouble();
      final width =
          _mix(_width(z) - .058, w - (van ? .121 : .228), v) +
          .028 * math.sin(v * math.pi) +
          .026 * arch -
          .05 * roll;
      final y =
          _mix(_line(z) - .021, h - .081, v) +
          .049 * (1 - x * x) +
          (.029 + .037 * arch) * v -
          .014 * roll;
      final curve = (2 * u - 1) * (1 - x * x) * (van ? .056 : .115);
      return _Point(x * width, y, z + curve + (1 - 2 * u) * .085 * roll);
    }

    // Share the curved window normals across paint, rubber and glass.
    _Point normal(double u, double v, double x, bool sidePane) {
      _Point at(double a, double b, double c) => form(point(a, b, c));
      final vertical = at(u, v + .001, x) - at(u, v - .001, x);
      if (sidePane) {
        return vertical.cross(at(u + .001, v, x) - at(u - .001, v, x)) * x;
      }
      final across = at(u, v, x + .001) - at(u, v, x - .001);
      return across.cross(vertical) * (u == 0 ? -1 : 1);
    }

    const across = [-1.0, -.92, -.885, -.6, -.3, 0.0, .3, .6, .885, .92, 1.0];
    final dividers = _dividers;
    for (final side in [-1.0, 1.0]) {
      for (var k = 0; k < dividers.length - 1; k++) {
        final a = dividers[k], b = dividers[k + 1];
        final pillar = k.isEven;
        for (var j = 0; j < rows.length - 1; j++) {
          final mat = j == 0 || j == 5
              ? paint
              : j == 1 && !pillar
              ? _Surface.alloy
              : pillar
              ? (k == 0 || k == dividers.length - 2 ? paint : trim)
              : glass;
          patch(
            mat,
            2,
            1,
            _right * side,
            (x, y) => point(_mix(a, b, x / 2), rows[j + y], side),
            normalAt: (x, y) =>
                normal(_mix(a, b, x / 2), rows[j + y], side, true),
          );
        }
      }
      final u = side < 0 ? 0.0 : 1.0;

      for (var k = 0; k < across.length - 1; k++) {
        for (var j = 0; j < rows.length - 1; j++) {
          final border = k == 0 || k == 9 || j == 0 || j == 5;
          final gasket = k == 1 || k == 8 || j == 1 || j == 4;
          patch(
            border
                ? paint
                : gasket
                ? trim
                : glass,
            1,
            1,
            _back * side,
            (x, y) => point(u, rows[j + y], across[k + x]),
            normalAt: (x, y) => normal(u, rows[j + y], across[k + x], false),
          );
        }
      }
      final mirror = point(.09, .24, side);
      shell(trim, mirror + _Point(side * .091, 0, 0), .24, .068, .094, .024);
      shell(
        paint,
        mirror + _Point(side * .205, .035, -.004),
        .184,
        .112,
        .145,
        .048,
      );
      shell(
        _Surface.steel,
        mirror + _Point(side * .205, .038, .061),
        .15,
        .079,
        .023,
        .01,
      );
      // Handles follow the same pillars as the door reveals.
      for (final d in [dividers[2], if (dividers.length > 4) dividers[4]]) {
        final z = zAt(d, 0);
        final y = _line(z) - .104;
        final bulge = math.exp(-math.pow((z.abs() - axle) / .55, 2));
        shell(
          _Surface.steel,
          _Point(side * (_width(z) + .018 + .008 * bulge), y, z - .14),
          .033,
          .034,
          .177,
          .012,
        );
      }
    }
    // Use the same longitudinal and lateral knots as the glass so even
    // the curved roof corners meet without T-junctions.
    final along = <double>[
      for (var i = 0; i < dividers.length - 1; ++i) ...[
        dividers[i],
        (dividers[i] + dividers[i + 1]) * .5,
      ],
      1.0,
    ];
    patch(
      paint,
      across.length - 1,
      along.length - 1,
      _up,
      (i, j) => point(along[j], 1, across[i]),
    );
  }

  void _fascia(double sign) {
    const paint = _Surface.paint, trim = _Surface.trim, alloy = _Surface.alloy;
    final front = sign < 0, z = sign * l, width = _width(z);
    final tall =
            type == _Body.suv ||
            type == _Body.pickup ||
            type == _Body.camper ||
            type == _Body.boxTruck,
        pickup = type == _Body.pickup;
    final dir = _back * sign;
    // All overlays follow the bumper curvature. Offsets are measured from
    // the sheet metal, including the surround behind a lamp or plate.
    _Point face(double x, double y, double depth) =>
        _Point(width * x, y, z + sign * (depth + .058 * (1 - x * x)));
    void band(
      _Surface s,
      double a,
      double b,
      double bottom,
      double top,
      double depth, {
      double slope = 0,
      int n = 6,
    }) {
      patch(s, n, 1, dir, (i, j) {
        final x = _mix(a, b, i / n);
        return face(x, (j == 0 ? bottom : top) + slope * x.abs(), depth);
      });
    }

    patch(paint, 10, 5, dir, (i, j) {
      final x = i / 5 - 1;
      return _Point(
        _panelWidth(z, j) * x,
        _mix(sill, _crown(z, x), _levels[j]),
        z + sign * .058 * (1 - x * x),
      );
    });
    final bumper = sill + (tall ? .148 : .097);
    band(trim, -.99, .99, sill, bumper, .008, n: 12);
    band(
      tall ? alloy : paint,
      -.97,
      .97,
      bumper - .046,
      bumper - .031,
      .014,
      n: 12,
    );
    final y = _line(z);
    if (front) {
      final high = y - (tall ? .04 : .064);
      final low = high - (tall ? .32 : .156);
      final widthTop = type == _Body.hatchback ? .39 : .51;
      final widthBase = tall
          ? .45
          : type == _Body.hatchback
          ? .49
          : .32;
      void grille(_Surface mat, double margin, double depth) {
        patch(mat, 10, 2, dir, (i, j) {
          final t = j / 2;
          final u = i / 5 - 1;
          return face(
            u * (_mix(widthBase, widthTop, t) - margin),
            _mix(low + margin, high - margin, t) + .014 * u * u,
            depth,
          );
        });
      }

      grille(alloy, 0, .014);
      grille(trim, .016, .021);
      for (var i = 1; i <= 4; ++i) {
        final q = _mix(low, high, i / 5),
            w = _mix(widthBase, widthTop, i / 5) - .034;
        band(
          pickup ? alloy : _Surface.steel,
          -w,
          w,
          q,
          q + .009,
          .029,
          slope: .02,
          n: 10,
        );
      }
      band(
        trim,
        -.66,
        .66,
        bumper + .026,
        bumper + (tall ? .096 : .121),
        .012,
        n: 12,
      );
    } else {
      band(_Surface.steel, -.92, .92, y - .181, y - .168, .012);
      band(alloy, -.58, .58, y - .16, y - .14, .015);
    }
    for (final side in [-1.0, 1.0]) {
      final edge = front
          ? type == _Body.hatchback
                ? .435
                : .505
          : pickup
          ? .744
          : .51;
      final base =
          y -
          (front
              ? tall
                    ? .222
                    : .168
              : pickup
              ? .397
              : .19);
      // Tapered lamp buckets with a separate light pipe and reflector.
      void lens(
        _Surface finish,
        double left,
        double right,
        double bottom,
        double top,
        double depth,
      ) {
        patch(finish, 6, 1, dir, (i, j) {
          final u = _mix(left, right, i / 6), v = j == 0 ? bottom : top;
          final x = _mix(edge, .953, u) + (v - .5) * (front ? .061 : .027);
          final slope = tall
              ? .043
              : type == _Body.hatchback
              ? .115
              : .078;
          final curve = (1 - (2 * u - 1) * (2 * u - 1)) * .019;
          final yl = base + u * slope - .012 * math.sin(u * math.pi);
          final yh = y - .064 + (u - .25) * slope * .68 + curve;
          return face(side * x, _mix(yl, yh, v), depth);
        });
      }

      lens(trim, 0, 1, 0, 1, .015);
      lens(front ? _Surface.steel : _Surface.stop, .038, .962, .10, .89, .026);
      lens(front ? _Surface.head : _Surface.ivory, .09, .85, .59, .785, .036);
      lens(front ? _Surface.amber : _Surface.stop, .838, .927, .22, .58, .041);
      if (front) {
        lens(_Surface.head, .19, .39, .22, .53, .04);
        lens(_Surface.head, .48, .68, .22, .53, .04);
      } else {
        // Leave a dark lip between the LED bar and the segmented lens.
        lens(trim, .10, .81, .44, .51, .036);
        for (final x in [.22, .41, .60]) {
          lens(_Surface.steel, x, x + .022, .14, .43, .035);
        }
        band(
          _Surface.stop,
          side * .68,
          side * .87,
          bumper - .03,
          bumper,
          .024,
          n: 2,
        );
      }
      if (front) {
        band(
          trim,
          side * .72,
          side * .91,
          bumper + .024,
          bumper + .084,
          .014,
          n: 2,
        );
        band(
          alloy,
          side * .75,
          side * .878,
          bumper + .042,
          bumper + .058,
          .021,
          n: 2,
        );
      }
    }
    final py = bumper + .046;
    band(trim, -.218, .218, py - .012, py + .158, .026);
    band(_Surface.ivory, -.203, .203, py, py + .147, .031);
    band(_Surface.steel, -.193, .193, py + .121, py + .136, .035);
  }

  void _details() {
    const trim = _Surface.trim, silver = _Surface.alloy, paint = _Surface.paint;
    switch (type) {
      case _Body.saloon:
      case _Body.hatchback:
      case _Body.coupe:
        break;
      case _Body.suv:
      case _Body.wagon:
        for (final s in [-1.0, 1.0]) {
          shell(
            trim,
            _Point(s * .621, type.height - .037, .55),
            .052,
            .085,
            2.03,
            .015,
          );
        }
      case _Body.pickup:
        final z = (type.deck + l) / 2, length = l - type.deck - .074;
        shell(trim, _Point(0, belt + .055, z), 1.68, .081, length, .03);
        for (final s in [-1.0, 1.0]) {
          shell(
            paint,
            _Point(s * .857, belt + .098, z),
            .118,
            .204,
            length,
            .032,
          );
        }
        shell(paint, _Point(0, belt + .091, l - .077), 1.68, .194, .135, .03);
        shell(trim, _Point(0, belt + .107, l - .005), .318, .062, .034, .013);
      case _Body.camper:
        shell(
          _Surface.ivory,
          _Point(0, type.height, .28),
          1.61,
          .204,
          3.8,
          .092,
        );
        for (final side in [-1.0, 1.0]) {
          shell(
            _Surface.steel,
            _Point(side * (w + .013), belt - .125, .14),
            .042,
            .124,
            4.77,
            .016,
          );
        }
      case _Body.boxTruck:
        final z = (l + type.deck) / 2 + .025, length = l - type.deck - .132;
        shell(_Surface.ivory, _Point(0, 2.018, z), 2.36, 2.294, length, .072);
        for (final side in [-1.0, 1.0]) {
          shell(silver, _Point(side * 1.18, 1.04, z), .054, .101, length, .019);
          shell(
            silver,
            _Point(side * 1.18, 3.091, z),
            .045,
            .081,
            length,
            .019,
          );
        }
        final end = z + length * .5;
        patch(
          _Surface.steel,
          1,
          1,
          _back,
          (i, j) => _Point((i * 2 - 1) * 1.056, 1.256 + j * 1.766, end + .004),
        );
        for (var j = 0; j < 12; ++j) {
          patch(
            _Surface.ivory,
            1,
            1,
            _back,
            (i, b) => _Point(
              (i * 2 - 1) * 1.027,
              1.281 + j * .143 + b * .129,
              end + .015,
            ),
          );
        }
        for (var j = -2; j <= 2; ++j) {
          patch(
            _Surface.amber,
            1,
            1,
            _back,
            (i, b) => _Point(j * .48 + i * .073, 3.058 + b * .034, end + .005),
          );
        }
    }
  }
}
