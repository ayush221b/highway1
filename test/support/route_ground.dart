import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/road_bed.dart';
import 'package:highway1/core/road_line.dart';

class TileGrid extends HeightGrid {
  TileGrid(this.ix, this.iz, this.heights);
  final int ix, iz;
  @override
  final Float32List heights;
  @override
  double get x0 => ix * 1024;
  @override
  double get z0 => iz * 1024;
  @override
  double get size => 1024;
  @override
  int get samples => 513;
}

/// The real ground, shaped beside the road exactly as the game shapes it.
class RealGround implements OpenGround {
  RealGround(this.dir, this.roads);
  final String dir;
  final List<RoadLine> roads;
  late final bed = RoadBed(roads);
  final tiles = <int, TileGrid?>{};

  /// Tiles that streets have pressed on: read again, they would be too high.
  final keep = <int>{};

  TileGrid? tile(double x, double z) {
    final ix = (x / 1024).floor(), iz = (z / 1024).floor();
    return tiles.putIfAbsent(ix * 65536 + iz, () {
      if (tiles.length > 40) tiles.removeWhere((k, _) => !keep.contains(k));
      final f = File('$dir/n/${ix}_$iz.h');
      if (!f.existsSync()) return null;
      final raw = ByteData.sublistView(f.readAsBytesSync());
      final h = Float32List(513 * 513), t = TileGrid(ix, iz, h);
      for (var i = 0; i < h.length; i++) {
        h[i] = raw.getUint16(i * 2, Endian.little) * .025 - 60;
      }
      for (final _ in bed.grade(t, h)) {}
      return t;
    });
  }

  @override
  double? height(double x, double z) => tile(x, z)?.height(x, z);
  @override
  V3 normal(double x, double z) =>
      tile(x, z)?.normal(x, z) ?? const V3(0, 1, 0);
  @override
  SurfaceKind kind(double x, double z) => SurfaceKind.grass;
}

(RoadLine, List<RoadLine>) loadRoads(String dir) {
  final about = jsonDecode(
    File('$dir/road.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  ByteData bytes(String f) =>
      ByteData.sublistView(File('$dir/$f').readAsBytesSync());
  final south = RoadLine.parse(bytes('road.bin'), about);
  final norths = RoadLine.parseNorth(bytes('north.bin'), about);
  RoadLine.join(south, norths);
  return (south, norths);
}
