import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:highway1/core/beaches.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/sea.dart';

import 'route_ground.dart';

/// The real coast with its sand and sea, as lib/world/world.dart has them.
class BeachGround extends RealGround implements WaterBody {
  BeachGround(super.dir, super.roads);
  double time = 0;
  final _covers = <int, Uint8List?>{};

  Uint8List? _cover(double x, double z) {
    final ix = (x / 1024).floor(), iz = (z / 1024).floor();
    return _covers.putIfAbsent(ix * 65536 + iz, () {
      final f = File('$dir/n/${ix}_$iz.c');
      return f.existsSync() ? f.readAsBytesSync() : null;
    });
  }

  int classAt(double x, double z) {
    final c = _cover(x, z);
    if (c == null) return 3;
    final i = ((x % 1024) / 4).floor(), j = ((z % 1024) / 4).floor();
    return c[(j * 256 + i) * 4 + 3];
  }

  /// How near the shore is; see `GroundTile.shut`.
  double shut(double x, double z) {
    double one(double x, double z) {
      final c = _cover(x, z);
      if (c == null) return 1;
      final i = ((x % 1024) / 4).floor(), j = ((z % 1024) / 4).floor();
      final k = (j * 256 + i) * 4;
      return c[k + 3] == 0 ? c[k] / 255 : 1;
    }

    final u = x / 4 - .5, v = z / 4 - .5, i = u.floor(), j = v.floor();
    final fx = u - i, fz = v - j;
    double at(int a, int b) => one((i + a) * 4 + 2, (j + b) * 4 + 2);
    return (at(0, 0) * (1 - fx) + at(1, 0) * fx) * (1 - fz) +
        (at(0, 1) * (1 - fx) + at(1, 1) * fx) * fz;
  }

  @override
  double? waterAt(double x, double z) => Sea.height(x, z, time, shut(x, z));

  @override
  SurfaceKind kind(double x, double z) {
    final h = height(x, z) ?? 0;
    return switch (classAt(x, z)) {
      0 => h > -1.6 ? SurfaceKind.wetSand : SurfaceKind.water,
      7 => SurfaceKind.water,
      1 =>
        h < .75
            ? SurfaceKind.wetSand
            : h < 6
            ? SurfaceKind.sand
            : SurfaceKind.dirt,
      2 => SurfaceKind.rock,
      6 => SurfaceKind.asphalt,
      _ => SurfaceKind.grass,
    };
  }
}

Beaches loadBeaches(String dir) => Beaches.fromJson(
  jsonDecode(File('$dir/beaches.json').readAsStringSync()) as List,
);
