import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'contracts.dart';
import 'road_line.dart';

typedef _Json = Map<String, dynamic>;

double _number(Object? value) {
  if (value is num && value.isFinite) return value.toDouble();
  throw FormatException('Expected a finite number, got $value');
}

List<V3> _line(List points) => [
  for (final p in points) V3(_number(p[0]), 0, _number(p[1])),
];

/// A southbound station interval, in metres, including start but excluding end.
class RoadRange {
  RoadRange(this.start, this.end, {this.name = ''}) {
    if (end <= start) throw FormatException('Empty range [$start, $end)');
  }
  final double start, end;
  final String name;
  double get length => end - start;
  bool contains(double s) => start <= s && s < end;
}

/// A single bore may span two carriageways. Its centre is measured to the
/// right of the southbound line, just like lane offsets.
class RoadTunnel extends RoadRange {
  RoadTunnel(super.start, super.end, {super.name, this.centreOffset = 0});
  final double centreOffset;
}

class RoadBridge extends RoadRange {
  RoadBridge(
    super.start,
    super.end, {
    super.name,
    this.arch = false,
    this.movableMedian = false,
    this.medianColor,
    this.towers = const [],
    this.midspan,
    this.height = 0,
    this.archStart,
    this.archEnd,
  });
  final bool arch, movableMedian;
  final double? midspan;
  final List<double> towers;
  final String? medianColor;
  final double height;
  final double? archStart, archEnd;
}

class GuardRail extends RoadRange {
  GuardRail(
    super.start,
    super.end,
    this.side, {
    this.points = const [],
    this.source = '',
  });
  final List<V3> points;
  final String source;

  /// -1 left, +1 right in the direction of increasing s. Zero until
  /// [RoadFeatures.railsFor] resolves an OSM polyline against the road.
  final int side;
}

class RoadPlace {
  const RoadPlace(this.s, this.name, this.description, {this.position});

  /// Map pin at the attraction itself. The station is the nearest driveable view.
  final V3? position;
  final double s;
  final String name, description;
}

class Turnout {
  const Turnout(
    this.s,
    this.name,
    this.side, {
    this.position,
    this.viewpoint = true,
  });
  final V3? position;
  final bool viewpoint;
  final double s;
  final String name;
  final int side;
}

class SideRoad {
  const SideRoad(
    this.points,
    this.widthClass, {
    this.name = '',
    this.layer = 0,
  });
  final String name;
  final List<V3> points;
  final int widthClass, layer;
}

class Building {
  Building(
    this.s,
    this.footprint,
    this.height,
    this.roofColor, {
    this.pitched,
    this.city,
    this.plain = false,
  }) {
    if (footprint.length < 3 || height <= 0) {
      throw FormatException('Invalid building at $s');
    }
  }
  final double s, height;
  final List<V3> footprint;

  /// Packed sRGB.
  final int roofColor;
  final bool? pitched, city;

  /// Far enough from the road that trim and doorsteps cannot be seen.
  final bool plain;

  /// Reads a tile's `.hs` file; the layout is in tool/route/houses.py.
  static List<Building> unpack(Uint8List bytes, double x0, double z0) {
    final d = ByteData.sublistView(bytes), out = <Building>[];
    for (var o = 0; o + 11 <= bytes.length;) {
      final flags = d.getUint8(o + 6), n = d.getUint8(o + 10);
      out.add(
        Building(
          d.getFloat32(o, Endian.little),
          [
            for (var i = 0; i < n; i++)
              V3(
                x0 - 512 + d.getUint16(o + 11 + i * 4, Endian.little) / 32,
                0,
                z0 - 512 + d.getUint16(o + 13 + i * 4, Endian.little) / 32,
              ),
          ],
          d.getUint16(o + 4, Endian.little) / 100,
          d.getUint8(o + 7) << 16 | d.getUint8(o + 8) << 8 | d.getUint8(o + 9),
          pitched: flags & 2 == 0 ? null : flags & 1 != 0,
          city: flags & 4 != 0,
          plain: flags & 8 != 0,
        ),
      );
      o += 11 + n * 4;
    }
    return out;
  }

  factory Building.fromJson(Map<String, dynamic> b, {RoadModel? road}) {
    final points = _line(b['polygon'] ?? b['footprint']);
    if (points.isEmpty) throw const FormatException('Empty footprint');
    if ((points.first - points.last).length < .001) points.removeLast();
    final color = b['roofColor'] ?? b['color'] ?? b['rgb'] ?? 0x87796e;
    final rgb = switch (color) {
      [int r, int g, int b] => r << 16 | g << 8 | b,
      String h => int.parse(h.replaceFirst('#', ''), radix: 16),
      int i => i,
      _ => throw FormatException('Invalid roof colour $color'),
    };
    final first = points.first;
    final s = b['s'] ?? road?.project(first.x, first.z);
    if (s == null) throw const FormatException('Missing s or RoadModel');
    return Building(
      _number(s),
      points,
      _number(b['height']),
      rgb,
      pitched: b['pitched'],
      city: b['city'],
    );
  }
}

/// Near tile .p data. Keep the packed records and decode on demand.
class PlantTile {
  PlantTile(this.data, this.ix, this.iz) {
    if (data.lengthInBytes % 12 != 0) {
      throw const FormatException('Incomplete 12-byte plant record');
    }
  }
  final ByteData data;
  final int ix, iz;
  int get length => data.lengthInBytes ~/ 12;

  ({double x, double z, double height, int kind, int turn, int rgb, int spare})
  operator [](int index) {
    final k = index * 12;
    return (
      x: ix * 1024 + data.getUint16(k, Endian.little) / 64,
      z: iz * 1024 + data.getUint16(k + 2, Endian.little) / 64,
      height: data.getUint16(k + 4, Endian.little) / 100,
      kind: data.getUint8(k + 6),
      turn: data.getUint8(k + 7),
      rgb: data.getUint8(k + 8) << 16 | data.getUint16(k + 9),
      spare: data.getUint8(k + 11),
    );
  }
}

int _lowerBound(int n, bool Function(int) before) {
  var lo = 0, hi = n;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    if (before(mid)) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// Sorted starts plus the furthest end so far. Overlapping left/right rail
/// runs need not finish in the same order they started.
class RangeIndex<T extends RoadRange> {
  RangeIndex(List<T> data)
    : all = List.of(data)..sort((a, b) => a.start.compareTo(b.start)) {
    var end = double.negativeInfinity;
    for (final item in all) {
      if (item.end > end) end = item.end;
      _ends.add(end);
    }
  }
  final List<T> all;
  final _ends = <double>[];

  Iterable<T> within(double start, double end) sync* {
    var i = _lowerBound(all.length, (i) => _ends[i] <= start);
    for (; i < all.length && all[i].start < end; i++) {
      if (all[i].end > start) yield all[i];
    }
  }

  bool contains(double s) {
    final i = _lowerBound(all.length, (i) => _ends[i] <= s);
    return i < all.length && all[i].start <= s;
  }
}

int _side(Object? v) => switch (v) {
  'left' || -1 || 'L' => -1,
  'right' || 1 || 'R' || null => 1,
  _ => throw FormatException('Unknown side $v'),
};

/// Route-wide features plus any currently resident building tiles. The source
/// map retains additional fields such as descriptions, ids and source tags.
class RoadFeatures {
  RoadFeatures({
    List<RoadBridge> bridges = const [],
    List<RoadRange> tunnels = const [],
    List<RoadRange> towns = const [],
    List<GuardRail> guardRails = const [],
    List<RoadPlace> places = const [],
    this.turnouts = const [],
    this.sideRoads = const [],
    List<Building> buildings = const [],
    this.source = const {},
  }) : bridges = RangeIndex(bridges),
       tunnels = RangeIndex(tunnels),
       towns = RangeIndex(towns),
       guardRails = RangeIndex(guardRails),
       places = List.of(places)..sort((a, b) => a.s.compareTo(b.s)),
       buildings = List.of(buildings)..sort((a, b) => a.s.compareTo(b.s));

  final RangeIndex<RoadBridge> bridges;
  final RangeIndex<RoadRange> tunnels, towns;
  final RangeIndex<GuardRail> guardRails;
  final List<RoadPlace> places;

  /// Where a track leaves for a beach, and what it is called.
  List<(double, String)> beaches = const [];

  RoadPlace placeNamed(String name) => places.firstWhere(
    (p) => p.name.replaceAll("'", "’") == name.replaceAll("'", "’"),
    orElse: () => throw StateError('Missing route place "$name"'),
  );
  final List<Turnout> turnouts;
  final List<SideRoad> sideRoads;
  final List<Building> buildings;
  final Map<String, dynamic> source;

  RoadModel? _resolvedFor;
  RangeIndex<GuardRail>? _rails;

  /// OSM can split one barrier into several overlapping ways. Keep the
  /// original runs and vertices, but draw each stretch only once per side.
  RangeIndex<GuardRail> railsFor(RoadModel road) {
    if (identical(road, _resolvedFor)) return _rails!;
    final runs = <int, List<GuardRail>>{-1: [], 1: []};
    for (final rail in guardRails.all) {
      var side = rail.side;
      if (side == 0) {
        final p = road.at(((rail.start + rail.end) * .5).clamp(0, road.length));
        final offsets =
            rail.points.map((v) => (v - p.position).dot(p.right)).toList()
              ..sort();
        side = offsets[offsets.length ~/ 2] < 0 ? -1 : 1;
      }
      final list = runs[side]!;
      var start = rail.start, end = rail.end;
      if (list.isNotEmpty && list.last.end >= start) {
        final previous = list.removeLast();
        start = previous.start;
        if (previous.end > end) end = previous.end;
      }
      list.add(GuardRail(start, end, side));
    }
    _resolvedFor = road;
    return _rails = RangeIndex([...runs[-1]!, ...runs[1]!]);
  }

  /// The other carriageways, so a median barrier is only built where there is
  /// room between the two.
  List<RoadLine> neighbours = const [];
  final _medians = <RoadModel, RangeIndex<RoadRange>>{};

  /// Where a concrete barrier stands along the median of a divided road.
  RangeIndex<RoadRange> mediansFor(RoadModel road) =>
      _medians.putIfAbsent(road, () {
        const step = 4.0, room = RoadLine.barrierRoom - .3;
        final hints = List<double?>.filled(neighbours.length, null);
        bool stands(double s) {
          final p = road.at(s);
          // Inside towns, Highway 1 becomes a city street: concrete median
          // barriers are never placed by default (planted/painted medians are
          // drawn instead unless town data specifies med == barrier).
          if (!p.divided ||
              p.isStreet ||
              p.kind == RoadKind.bridge ||
              p.kind == RoadKind.tunnel ||
              bridges.contains(s) ||
              tunnels.contains(s)) {
            return false;
          }
          final side = p.medianSide, edge = Pavement.of(p);
          final at = p.position + p.right * (side < 0 ? edge.left : edge.right);
          for (final (k, other) in neighbours.indexed) {
            if (identical(other, road)) continue;
            if (hints[k] == null && !other.passesNear(at.x, at.z)) continue;
            final t = hints[k] = other.project(at.x, at.z, hint: hints[k]);
            final q = other.at(t), d = at - q.position;
            if (d.x * d.x + d.z * d.z > 40000) hints[k] = null;
            if ((d.x * q.forward.x + d.z * q.forward.z).abs() > 6) continue;
            final off = d.x * q.right.x + d.z * q.right.z;
            final pave = Pavement.of(q);
            if (math.max(pave.left - off, off - pave.right) < room) {
              return false;
            }
          }
          return true;
        }

        final runs = <RoadRange>[];
        double? from;
        for (var s = 0.0; s <= road.length + step; s += step) {
          if (s <= road.length && stands(s)) {
            from ??= s;
          } else if (from != null) {
            final to = math.min(s, road.length);
            if (to - from > 16) runs.add(RoadRange(from, to));
            from = null;
          }
        }
        return RangeIndex(runs);
      });

  Iterable<Building> buildingsIn(double start, double end) sync* {
    var i = _lowerBound(buildings.length, (i) => buildings[i].s < start);
    for (; i < buildings.length && buildings[i].s < end; i++) {
      yield buildings[i];
    }
  }

  /// County reference stations, where supplied. Otherwise show the route
  /// distance from the start, without inventing a county code.
  ({String county, double miles}) postmile(double s) {
    for (final r in (source['postmiles'] ?? const []) as List) {
      if (s >= r['start'] && s < r['end']) {
        return (
          county: r['county'] as String,
          miles: _number(r['mile']) - (s - _number(r['start'])) / 1609.344,
        );
      }
    }
    return (county: '', miles: s / 1609.344);
  }

  factory RoadFeatures.parse(String text, {RoadModel? road}) =>
      RoadFeatures.fromJson(jsonDecode(text), road: road);

  factory RoadFeatures.fromJson(Map<String, dynamic> json, {RoadModel? road}) {
    Iterable<_Json> rows(String key, [String? alias]) =>
        ((json[key] ?? json[alias] ?? const []) as List).cast<_Json>();
    String name(_Json f) => f['name'] ?? '';
    double start(_Json f) => _number(f['start'] ?? f['s0']);
    double end(_Json f) => _number(f['end'] ?? f['s1']);
    RoadRange range(_Json f) => RoadRange(start(f), end(f), name: name(f));
    return RoadFeatures(
      source: json,
      bridges: [
        for (final f in rows('bridges'))
          RoadBridge(
            start(f),
            end(f),
            name: name(f),
            movableMedian: f['median'] == 'movable',
            medianColor: f['medianColor'] as String?,
            towers: [for (final s in f['towers'] ?? const []) _number(s)],
            midspan: (f['midspan'] as num?)?.toDouble(),
            arch: f['arch'] == true || (f['type'] ?? f['kind']) == 'arch',
            height: _number(f['height'] ?? 0),
          ),
      ],
      tunnels: [
        for (final f in rows('tunnels'))
          RoadTunnel(
            start(f),
            end(f),
            name: name(f),
            centreOffset: _number(f['centreOffset'] ?? 0),
          ),
      ],
      towns: rows('towns').map(range).toList(),
      guardRails: [
        for (final f in rows('guardRails', 'guardrails'))
          for (final sign in f['side'] == 'both' ? [-1, 1] : [_side(f['side'])])
            GuardRail(
              start(f),
              end(f),
              f['side'] == null && f['points'] != null ? 0 : sign,
              source: f['source'] ?? '',
              points: _line(f['points'] ?? const []),
            ),
      ],
      places: [
        for (final f in rows('places'))
          RoadPlace(
            _number(f['s']),
            name(f),
            f['description'] ?? f['sentence'] ?? f['blurb'] ?? '',
            position: f['x'] == null
                ? null
                : V3(_number(f['x']), 0, _number(f['z'])),
          ),
      ],
      turnouts: [
        for (final key in ['turnouts', 'viewpoints'])
          for (final f in rows(key))
            Turnout(
              _number(f['s']),
              name(f),
              _side(f['side']),
              position: f['x'] == null
                  ? null
                  : V3(_number(f['x']), 0, _number(f['z'])),
              viewpoint: f['type'] != 'turnout',
            ),
      ],
      sideRoads: [
        for (final f in rows('sideRoads', 'side_roads'))
          SideRoad(
            _line(f['points'] ?? f['polyline']),
            f['widthClass'] ?? 0,
            layer: f['layer'] ?? 0,
            name: name(f),
          ),
      ],
      buildings: [
        for (final f in rows('buildings')) Building.fromJson(f, road: road),
      ],
    );
  }
}
