import 'dart:convert';
import 'dart:typed_data';

/// Coordinates in every type below are metres east and south of the tile corner.
/// Rings crossing a tile boundary can have negative coordinates.
typedef _Json = Map<String, dynamic>;

double _number(Object? value) {
  if (value is num && value.isFinite) return value.toDouble();
  throw const FormatException('Expected a finite number');
}

List<double> _points(_Json row, [int min = 4]) {
  final p = row['p'] as List;
  if (p.length < min || p.length.isOdd) {
    throw const FormatException('Incomplete town geometry');
  }
  return List.generate(p.length, (i) => _number(p[i]), growable: false);
}

class TownInfo {
  TownInfo.fromJson(Map<String, dynamic> row)
    : id = row['id'] as int,
      name = row['name'] as String,
      style = row['style'] as String,
      population = row['population'] as int,
      elevationFt = row['elevation_ft'] as int,
      s0 = _number(row['s0']),
      s1 = _number(row['s1']);

  final int id, population, elevationFt;
  final String name, style;
  final double s0, s1;

  static List<TownInfo> decode(List<int> bytes) {
    final rows = jsonDecode(utf8.decode(bytes)) as List;
    final result = <TownInfo>[];
    for (final row in rows) {
      final town = TownInfo.fromJson(row as _Json);
      if (town.id != result.length || town.s1 <= town.s0) {
        throw const FormatException('Invalid town index or station interval');
      }
      result.add(town);
    }
    return result;
  }
}

class TownStreet {
  TownStreet.fromJson(Map<String, dynamic> row)
    : name = row['n'] as String,
      roadClass = row['c'] as int,
      width = _number(row['w']),
      lanes = List<int>.from(row['l'] as List),
      oneWay = row['one'] == 1,
      parking = List<int>.from(row['park'] as List),
      walk = (row['walk'] as List).map(_number).toList(growable: false),
      median = row['med'] as int,
      tram = row['tram'] == 1,
      atGrade = row['grade'] == 1,
      highway = row['hw'] == 1,
      points = _points(row) {
    if (lanes.length != 2 ||
        parking.length != 2 ||
        walk.length != 2 ||
        width <= 0 ||
        roadClass < 0 ||
        roadClass > 5) {
      throw const FormatException('Invalid street section');
    }
  }

  final String name;
  final int roadClass, median;
  final double width;
  final List<int> lanes, parking;
  final List<double> walk, points;
  final bool oneWay, tram, atGrade, highway;
}

class TownNode {
  TownNode.fromJson(Map<String, dynamic> row)
    : kind = row['k'] as String,
      x = _number(row['x']),
      z = _number(row['z']),
      streets = List<int>.from(row['st'] as List),
      signal = row['sig'] == 1,
      zebra = row['zebra'] as int,
      stop = row['stop'] == 1;

  final String kind;
  final double x, z;
  final List<int> streets;
  final bool signal, stop;
  final int zebra;
}

class TownThing {
  TownThing.fromJson(Map<String, dynamic> row)
    : kind = row['k'] as String,
      x = _number(row['x']),
      z = _number(row['z']),
      height = _number(row['h']),
      text = row['t'] as String;

  final String kind, text;
  final double x, z, height;
}

class TownTree {
  TownTree.fromJson(List row)
    : x = _number(row[0]),
      z = _number(row[1]),
      height = _number(row[2]),
      crown = _number(row[3]),
      kind = row[4] as int;

  final double x, z, height, crown;

  /// Broadleaf, palm, pine, cypress, eucalyptus or redwood.
  final int kind;
}

class TownArea {
  TownArea.fromJson(Map<String, dynamic> row)
    : kind = row['k'] as String,
      name = row['n'] as String,
      crop = row['crop'] as String,
      points = _points(row, 6);
  final String kind, name, crop;
  final List<double> points;
}

class TownFence {
  TownFence.fromJson(Map<String, dynamic> row)
    : kind = row['k'] as String,
      height = _number(row['h']),
      points = _points(row);
  final String kind;
  final double height;
  final List<double> points;
}

enum BuildingUse {
  house,
  rowHouse,
  flats,
  shop,
  shopWithFlats,
  office,
  hotel,
  fuel,
  store,
  public,
  church,
  barn,
  greenhouse,
  industrial,
  hospital,
  landmark,
}

class TownBuilding {
  const TownBuilding._(
    this.baseHeight,
    this.wallHeight,
    this.ridgeHeight,
    this.use,
    this.levels,
    this.year,
    this.townId,
    this.flags,
    this.roofColor,
    this.frontEdge,
    this.points,
  );

  /// Absolute base elevation. Ridge height is the rise above the wall.
  final double baseHeight, wallHeight, ridgeHeight;
  final BuildingUse use;
  final int levels, year, townId, flags, frontEdge;

  /// Packed sRGB, 0xRRGGBB.
  final int roofColor;
  final Float32List points;
  int get corners => points.length ~/ 2;
  bool get partyLeft => flags & 1 != 0;
  bool get partyRight => flags & 2 != 0;
  bool get corner => flags & 4 != 0;
  bool get garage => flags & 8 != 0;
  bool get far => flags & 16 != 0;
  double get height => wallHeight + ridgeHeight;

  static Iterable<TownBuilding> _rows(Uint8List bytes) sync* {
    final b = ByteData.sublistView(bytes);
    const le = Endian.little;
    if (b.lengthInBytes < 6 || b.getUint32(0) != 0x424c3031) {
      throw const FormatException('Expected BL01');
    }
    final count = b.getUint16(4, le);
    var offset = 6;
    for (var i = 0; i < count; i++) {
      if (offset + 19 > b.lengthInBytes) {
        throw const FormatException('Short building record');
      }
      final n = b.getUint8(offset + 18);
      final front = b.getUint8(offset + 17);
      final use = b.getUint8(offset + 8);
      final base = b.getFloat32(offset, le);
      if (n < 3 ||
          front >= n ||
          use >= BuildingUse.values.length ||
          !base.isFinite ||
          offset + 19 + n * 4 > b.lengthInBytes) {
        throw const FormatException('Invalid building record');
      }
      final points = Float32List(n * 2);
      for (var j = 0; j < points.length; j++) {
        points[j] = b.getInt16(offset + 19 + 2 * j, le) / 16;
      }
      yield TownBuilding._(
        base,
        b.getUint16(offset + 4, le) / 100,
        b.getUint16(offset + 6, le) / 100,
        BuildingUse.values[use],
        b.getUint8(offset + 9),
        b.getUint16(offset + 10, le),
        b.getUint8(offset + 12),
        b.getUint8(offset + 13),
        b.getUint32(offset + 14) >> 8,
        front,
        points,
      );
      offset += 19 + n * 4;
    }
    if (offset != bytes.length) {
      throw const FormatException('Trailing building bytes');
    }
  }

  static List<TownBuilding> decode(Uint8List bytes) =>
      _rows(bytes).toList(growable: false);
}

/// One .st file and its optional companion .bl. Use [read] on the frame thread.
class TownTile {
  TownTile._();
  final streets = <TownStreet>[];
  final nodes = <TownNode>[];
  final things = <TownThing>[];
  final trees = <TownTree>[];
  final areas = <TownArea>[];
  final fences = <TownFence>[];
  final buildings = <TownBuilding>[];

  Iterable<void> _populate(_Json data, Uint8List? bl) sync* {
    if (data['v'] != 1) throw const FormatException('Unknown town version');
    for (final row in data['streets'] as List) {
      streets.add(TownStreet.fromJson(row as _Json));
      yield null;
    }
    for (final row in data['nodes'] as List) {
      final node = TownNode.fromJson(row as _Json);
      if (node.streets.any((i) => i < 0 || i >= streets.length)) {
        throw const FormatException('Unknown street at junction');
      }
      nodes.add(node);
      yield null;
    }
    for (final row in data['things'] as List) {
      things.add(TownThing.fromJson(row as _Json));
      yield null;
    }
    for (final row in data['trees'] as List) {
      trees.add(TownTree.fromJson(row as List));
      yield null;
    }
    for (final row in data['areas'] as List) {
      areas.add(TownArea.fromJson(row as _Json));
      yield null;
    }
    for (final row in data['fences'] as List) {
      fences.add(TownFence.fromJson(row as _Json));
      yield null;
    }
    if (bl != null) {
      for (final building in TownBuilding._rows(bl)) {
        buildings.add(building);
        yield null;
      }
    }
  }

  factory TownTile.decode(Uint8List st, [Uint8List? bl]) {
    final tile = TownTile._();
    final rows = tile._populate(jsonDecode(utf8.decode(st)) as _Json, bl);
    for (final _ in rows) {}
    return tile;
  }

  /// Feed the UTF-8 JSON decoder incrementally, including across split code
  /// points. Yield to the event queue during both parsing and object creation.
  static Future<TownTile> read(Uint8List st, [Uint8List? bl]) async {
    final tile = TownTile._();
    late _Json data;
    final decoder = utf8.decoder
        .fuse(json.decoder)
        .startChunkedConversion(_JsonSink((value) => data = value));
    final watch = Stopwatch()..start();
    for (var start = 0; start < st.length; start += 4096) {
      final end = start + 4096;
      decoder.add(
        Uint8List.sublistView(st, start, end < st.length ? end : st.length),
      );
      if (watch.elapsedMicroseconds >= 1500) {
        await Future<void>.delayed(Duration.zero);
        watch.reset();
      }
    }
    decoder.close();
    var count = 0;
    for (final _ in tile._populate(data, bl)) {
      if (++count % 32 == 0 && watch.elapsedMicroseconds >= 1500) {
        await Future<void>.delayed(Duration.zero);
        watch.reset();
      }
    }
    return tile;
  }
}

class _JsonSink implements Sink<dynamic> {
  _JsonSink(this.receive);
  final void Function(_Json) receive;
  @override
  void add(dynamic value) => receive(value as _Json);
  @override
  void close() {}
}
