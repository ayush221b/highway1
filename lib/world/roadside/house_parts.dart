import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart';

import '../../core/contracts.dart';
import '../work_queue.dart';
import 'geometry.dart';

// Each instance draws 32 consecutive Blender faces. A part can span rows,
// so even a detailed gate can share a single tile draw with every window.
const _faces = 32, _width = _faces * 6, _rows = 128;
typedef PartRows = ({int first, int end});

class PartAtlas {
  final pixels = Float32List(_width * _rows * 4);
  final parts = <String, PartRows>{};

  PartAtlas(ByteData bytes) {
    if (bytes.getUint32(0) != 0x48505431) {
      throw const FormatException('Expected HPT1');
    }
    var row = 0;
    var i = 4;
    int byte() => bytes.getUint8(i++);
    double coord() {
      final value = bytes.getFloat32(i, Endian.little);
      i += 4;
      return value;
    }

    V3 point() => V3(coord(), coord(), coord());
    while (i < bytes.lengthInBytes) {
      final n = byte();
      final name = ascii.decode(Uint8List.sublistView(bytes, i, i + n));
      i += n;
      final count = bytes.getUint16(i, Endian.little);
      i += 2;
      final end = row + (count + _faces - 1) ~/ _faces;
      if (end > _rows) throw const FormatException('House atlas overflow');
      parts[name] = (first: row, end: end);
      var pos = row * _width * 4;
      void write(V3 p, double w) {
        pixels[pos++] = p.x;
        pixels[pos++] = p.y;
        pixels[pos++] = p.z;
        pixels[pos++] = w;
      }

      for (var j = 0; j < count; j++) {
        final corners = byte(), tag = byte(), flush = byte();
        final color = linearColor(bytes.getUint32(i, Endian.little));
        i += 5;
        if (corners != 3 && corners != 4) {
          throw FormatException('Unexpected $corners-gon in $name');
        }
        final a = point(),
            b = point(),
            c = point(),
            d = corners == 4 ? point() : c;
        write(a, 0);
        write(b, 0);
        write(c, 0);
        write(d, 0);
        write((c - a).cross(d - b).unit, tag.toDouble());
        write(V3(color.x, color.y, color.z), flush.toDouble());
      }
      row = end;
    }
  }
}

Future<HouseParts> loadHouseParts(FmatMaterial material) async {
  final data = PartAtlas(await rootBundle.load('assets/world/house.bin'));
  material.parameters.setTextureSource(
    'joinery',
    Texture2D.fromData(
      data.pixels,
      _width,
      _rows,
      format: DataTextureFormat.rgba32Float,
    ),
  );
  // Conservative part bounds for frustum culling before the vertex fetch.
  final m = Blocks(textured: true, painted: true);
  for (var face = 0; face < _faces; face++) {
    m.tag = 32 + face.toDouble();
    m.quad(
      const V3(-.6, -.2, -.5),
      const V3(.6, -.2, -.5),
      const V3(.6, 1.1, 1.4),
      const V3(-.6, 1.1, 1.4),
    );
  }
  return HouseParts(Mesh(m.mesh(), material), data.parts);
}

typedef PutPart = void Function(
  String,
  V3,
  V3,
  double,
  double,
  double,
  int,
  double,
);

/// Build a fresh set of instance buffers off scene. By the time an instance
/// can enter or leave this set it has collapsed into its baked elevation.
/// Keeping batches tile-local also lets the world rebase them as one node.
class HouseParts {
  HouseParts(this.mesh, this.models);
  final Mesh mesh;
  final Map<String, PartRows> models;

  void place(
    Copies copies,
    PartRows rows,
    V3 p,
    V3 r,
    double w,
    double h,
    double d,
    int color,
    double room,
  ) {
    final tint = linearColor(color);
    for (var i = rows.first; i < rows.end; i++) {
      tint.a = (i + room.clamp(.001, .999)) / _rows;
      copies.put(mesh, p, r, width: w, height: h, depth: d, tint: tint);
    }
  }

  final _tiles = <Object, _Tile>{};

  PutPart begin(Object key, V3 origin, Node into) {
    final tile = _tiles[key] = _Tile(into, origin);
    return (name, p, r, w, h, d, color, room) {
      final cell = ((p.x / 48).floor(), (p.z / 48).floor());
      (tile.cells[cell] ??= []).add(
        _Piece(models[name]!, p, r, w, h, d, color, room),
      );
    };
  }

  void drop(Object key) => _tiles.remove(key);

  void follow(V3 eye, WorkQueue work, {V3? prepare}) {
    for (final entry in _tiles.entries) {
      final tile = entry.value;
      if (!tile.ready || tile.busy || tile.cells.isEmpty) continue;
      var p = eye - tile.origin;
      if (prepare != null) {
        final q = prepare - tile.origin;
        final de = (p.x - 512) * (p.x - 512) + (p.z - 512) * (p.z - 512);
        final dq = (q.x - 512) * (q.x - 512) + (q.z - 512) * (q.z - 512);
        if (dq < de) p = q;
      }
      if (tile.previous case final last?) {
        if ((p - last).length < 14) continue;
      }
      if ((p.x < -240 || p.x > 1264 || p.z < -240 || p.z > 1264) &&
          tile.active == null) {
        continue;
      }
      tile.busy = true;
      work.add(
        tile.refresh(p, this),
        urgent: true,
        keep: () => _tiles[entry.key] == tile,
      );
    }
  }

  void finish(Object key) {
    _tiles[key]!.ready = true;
  }
}

class _Piece {
  const _Piece(
    this.rows,
    this.p,
    this.r,
    this.w,
    this.h,
    this.d,
    this.color,
    this.room,
  );
  final PartRows rows;
  final V3 p, r;
  final double w, h, d, room;
  final int color;
}

class _Tile {
  _Tile(this.parent, this.origin);
  final Node parent;
  final V3 origin;
  final cells = <(int, int), List<_Piece>>{};
  V3? previous;
  bool ready = false, busy = false;
  Node? active;

  Iterable<void> refresh(V3 eye, HouseParts atlas) sync* {
    final copies = Copies();
    var count = 0;
    final cx = (eye.x / 48).floor(), cz = (eye.z / 48).floor();
    for (var i = cx - 2; i <= cx + 2; i++) {
      for (var j = cz - 2; j <= cz + 2; j++) {
        final pieces = cells[(i, j)];
        if (pieces == null) continue;
        for (final a in pieces) {
          if (++count % 96 == 0) yield null;
          final dx = a.p.x - eye.x, dz = a.p.z - eye.z;
          if (dx * dx + dz * dz > 96 * 96) continue;
          atlas.place(copies, a.rows, a.p, a.r, a.w, a.h, a.d, a.color, a.room);
        }
      }
    }
    final node = Node(name: 'Street frontage');
    yield* copies.finish(node);
    // Only the shell casts into the cached shadow maps. The camera folds
    // this layer flat with distance, so its shadow would go stale.
    for (final child in node.children) {
      child.shadowCastingMode = ShadowCastingMode.off;
    }
    if (active case final old?) parent.remove(old);
    active = null;
    if (node.children.isNotEmpty) parent.add(active = node);
    previous = eye;
    busy = false;
  }
}
