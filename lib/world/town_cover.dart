import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/features.dart';
import 'roadside/house_plan.dart';
import 'street/town_data.dart';

/// Parsed land-cover subset of a tile's `.st` file (see docs/ROAD_DATA.md).
///
/// Coordinates are tile-local metres (`x` east, `z` south from the tile's corner).
class TownCover {
  TownCover({
    this.trees = const [],
    this.areas = const [],
    this.fences = const [],
    this.streets = const [],
  }) : _streetGrid = _buildStreetGrid(streets);

  static const _cell = 64.0;
  static const _side = 16;

  final List<TownTree> trees;
  final List<TownArea> areas;
  final List<TownFence> fences;
  final List<TownStreet> streets;

  final List<List<TownStreet>?> _streetGrid;

  late final goldenGatePark = areas
      .where((a) => a.kind == 'park' && a.name == 'Golden Gate Park')
      .toList();
  late final _openAreas = areas
      .where(
        (a) =>
            a.kind == 'water' ||
            a.kind == 'pitch' ||
            a.kind == 'lot' ||
            a.name.endsWith('Lawn') ||
            a.name.endsWith('Meadow'),
      )
      .toList();

  bool inGoldenGatePark(double x, double z) =>
      goldenGatePark.any((a) => a.contains(x, z));

  bool isParkClearing(double x, double z) =>
      _openAreas.any((a) => a.contains(x, z));

  static List<List<TownStreet>?> _buildStreetGrid(List<TownStreet> streets) {
    if (streets.isEmpty) return const [];
    final grid = List<List<TownStreet>?>.filled(_side * _side, null);
    for (final st in streets) {
      final cx0 = ((st.minX - 4.0) / _cell).floor().clamp(0, _side - 1);
      final cx1 = ((st.maxX + 4.0) / _cell).floor().clamp(0, _side - 1);
      final cz0 = ((st.minZ - 4.0) / _cell).floor().clamp(0, _side - 1);
      final cz1 = ((st.maxZ + 4.0) / _cell).floor().clamp(0, _side - 1);
      for (var cz = cz0; cz <= cz1; cz++) {
        for (var cx = cx0; cx <= cx1; cx++) {
          (grid[cz * _side + cx] ??= []).add(st);
        }
      }
    }
    return grid;
  }

  /// Returns true if tile-local `(lx, lz)` lies on any mapped town street
  /// carriageway (plus optional margin).
  bool onStreet(double lx, double lz, {double margin = 0.8}) {
    if (_streetGrid.isEmpty) return false;
    final cx = (lx / _cell).floor();
    final cz = (lz / _cell).floor();
    if (cx < 0 || cx >= _side || cz < 0 || cz >= _side) return false;
    final bucket = _streetGrid[cz * _side + cx];
    if (bucket == null) return false;
    for (final st in bucket) {
      if (st.hits(lx, lz, margin: margin)) return true;
    }
    return false;
  }

  static TownCover? parse(Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty) return null;
    try {
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map<String, dynamic>) return null;
      final trees = <TownTree>[];
      if (raw['trees'] case final List list) {
        for (final item in list) {
          if (item is List && item.length >= 4) {
            final x = (item[0] as num).toDouble();
            final z = (item[1] as num).toDouble();
            final h = (item[2] as num).toDouble();
            final crown = (item[3] as num).toDouble();
            final kind = item.length >= 5 ? '${item[4]}' : '';
            if (x.isFinite && z.isFinite && h > 0) {
              trees.add(TownTree(x, z, h, crown, kind));
            }
          }
        }
      }
      final areas = <TownArea>[];
      if (raw['areas'] case final List list) {
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            final pts = _flatCoords(item['p']);
            if (pts.length >= 3) {
              areas.add(
                TownArea(
                  kind: '${item['k'] ?? ''}',
                  name: '${item['n'] ?? ''}',
                  crop: '${item['crop'] ?? ''}',
                  polygon: pts,
                ),
              );
            }
          }
        }
      }
      final fences = <TownFence>[];
      if (raw['fences'] case final List list) {
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            final pts = _flatCoords(item['p']);
            if (pts.length >= 2) {
              fences.add(
                TownFence(
                  kind: '${item['k'] ?? 'wood'}',
                  height: ((item['h'] as num?) ?? 1.2).toDouble(),
                  points: pts,
                ),
              );
            }
          }
        }
      }
      final streets = <TownStreet>[];
      if (raw['streets'] case final List list) {
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            final pts = _flatCoords(item['p']);
            if (pts.length >= 2) {
              final w = ((item['w'] as num?) ?? 8.0).toDouble();
              final cls = ((item['c'] as num?) ?? 2).toInt();
              streets.add(TownStreet(pts, w * 0.5, cls));
            }
          }
        }
      }
      return TownCover(
        trees: trees,
        areas: areas,
        fences: fences,
        streets: streets,
      );
    } catch (_) {
      return null;
    }
  }

  static List<(double, double)> _flatCoords(Object? raw) {
    if (raw is! List || raw.length < 4) return const [];
    final out = <(double, double)>[];
    for (var i = 0; i + 1 < raw.length; i += 2) {
      final x = raw[i], z = raw[i + 1];
      if (x is num && z is num && x.isFinite && z.isFinite) {
        out.add((x.toDouble(), z.toDouble()));
      }
    }
    return out;
  }
}

class TownTree {
  const TownTree(this.x, this.z, this.height, this.crown, this.kind);
  final double x, z, height, crown;
  final String kind;
}

class TownStreet {
  TownStreet(this.points, this.halfWidth, this.roadClass) {
    var x0 = double.infinity, x1 = -double.infinity;
    var z0 = double.infinity, z1 = -double.infinity;
    for (final (x, z) in points) {
      x0 = math.min(x0, x);
      x1 = math.max(x1, x);
      z0 = math.min(z0, z);
      z1 = math.max(z1, z);
    }
    minX = x0 - halfWidth;
    maxX = x1 + halfWidth;
    minZ = z0 - halfWidth;
    maxZ = z1 + halfWidth;
  }

  final List<(double, double)> points;
  final double halfWidth;
  final int roadClass;
  late final double minX, maxX, minZ, maxZ;

  bool hits(double lx, double lz, {double margin = 0.8}) {
    final pad = halfWidth + margin;
    if (lx < minX - margin ||
        lx > maxX + margin ||
        lz < minZ - margin ||
        lz > maxZ + margin) {
      return false;
    }
    final pad2 = pad * pad;
    for (var i = 0; i + 1 < points.length; i++) {
      final (ax, az) = points[i];
      final (bx, bz) = points[i + 1];
      final vx = bx - ax, vz = bz - az;
      final l2 = vx * vx + vz * vz;
      final t = l2 < 1e-6
          ? 0.0
          : (((lx - ax) * vx + (lz - az) * vz) / l2).clamp(0.0, 1.0);
      final dx = lx - (ax + vx * t), dz = lz - (az + vz * t);
      if (dx * dx + dz * dz <= pad2) return true;
    }
    return false;
  }
}

class TownArea {
  TownArea({
    required this.kind,
    required this.name,
    required this.crop,
    required this.polygon,
  }) {
    var x0 = double.infinity, x1 = -double.infinity;
    var z0 = double.infinity, z1 = -double.infinity;
    for (final (x, z) in polygon) {
      x0 = math.min(x0, x);
      x1 = math.max(x1, x);
      z0 = math.min(z0, z);
      z1 = math.max(z1, z);
    }
    minX = x0;
    maxX = x1;
    minZ = z0;
    maxZ = z1;
  }

  final String kind;
  final String name;
  final String crop;
  final List<(double, double)> polygon;
  late final double minX, maxX, minZ, maxZ;

  /// Even-odd point-in-polygon test in tile-local coordinates.
  bool contains(double px, double pz) {
    if (px < minX || px > maxX || pz < minZ || pz > maxZ) return false;
    var inside = false;
    final n = polygon.length;
    for (var i = 0, j = n - 1; i < n; j = i++) {
      final (xi, zi) = polygon[i];
      final (xj, zj) = polygon[j];
      final intersect =
          ((zi > pz) != (zj > pz)) &&
          (px < (xj - xi) * (pz - zi) / ((zj - zi) + 1e-12) + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }
}

class TownFence {
  const TownFence({
    required this.kind,
    required this.height,
    required this.points,
  });

  final String kind;
  final double height;
  final List<(double, double)> points;
}

/// Building bounds for planting. A tile may carry mapped BL01 footprints
/// or the legacy .hs format. Decode in the same frame as the house meshes.
class PlantingClearance {
  PlantingClearance._(this._x0, this._z0, this._boxes, this._cells);

  static const _cell = 64.0;
  static const _side = 16; // 16 * 64 = 1024 m tile
  final double _x0, _z0;
  final Float64List _boxes; // [minX, maxX, minZ, maxZ] per building
  final List<List<int>?> _cells;

  static final empty = PlantingClearance._(0, 0, Float64List(0), const []);

  static PlantingClearance fromBytes(Uint8List? bytes, double x0, double z0) {
    if (bytes == null || bytes.isEmpty) return empty;
    final list = HousePlan.mapped(bytes)
        ? [for (final b in StreetBuilding.unpack(bytes, x0, z0)) b.corners]
        : [for (final house in Building.unpack(bytes, x0, z0)) house.footprint];
    if (list.isEmpty) return empty;
    final boxes = Float64List(list.length * 4);
    final cells = List<List<int>?>.filled(_side * _side, null);
    for (var i = 0; i < list.length; i++) {
      var minX = double.infinity, maxX = -double.infinity;
      var minZ = double.infinity, maxZ = -double.infinity;
      for (final v in list[i]) {
        if (v.x < minX) minX = v.x;
        if (v.x > maxX) maxX = v.x;
        if (v.z < minZ) minZ = v.z;
        if (v.z > maxZ) maxZ = v.z;
      }
      final o = i * 4;
      boxes[o] = minX;
      boxes[o + 1] = maxX;
      boxes[o + 2] = minZ;
      boxes[o + 3] = maxZ;
      final cx0 = ((minX - 4.0 - x0) / _cell).floor().clamp(0, _side - 1);
      final cx1 = ((maxX + 4.0 - x0) / _cell).floor().clamp(0, _side - 1);
      final cz0 = ((minZ - 4.0 - z0) / _cell).floor().clamp(0, _side - 1);
      final cz1 = ((maxZ + 4.0 - z0) / _cell).floor().clamp(0, _side - 1);
      for (var cz = cz0; cz <= cz1; cz++) {
        for (var cx = cx0; cx <= cx1; cx++) {
          (cells[cz * _side + cx] ??= []).add(o);
        }
      }
    }
    return PlantingClearance._(x0, z0, boxes, cells);
  }

  bool hits(double wx, double wz, {double pad = 1.4}) {
    if (_cells.isEmpty) return false;
    final cx = ((wx - _x0) / _cell).floor();
    final cz = ((wz - _z0) / _cell).floor();
    if (cx < 0 || cx >= _side || cz < 0 || cz >= _side) return false;
    final bucket = _cells[cz * _side + cx];
    if (bucket == null) return false;
    for (final o in bucket) {
      if (wx >= _boxes[o] - pad &&
          wx <= _boxes[o + 1] + pad &&
          wz >= _boxes[o + 2] - pad &&
          wz <= _boxes[o + 3] + pad) {
        return true;
      }
    }
    return false;
  }
}
