import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/town.dart';

Uint8List streets({int ref = 0, String name = 'Judah Street'}) =>
    Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'v': 1,
          'streets': [
            {
              'n': name,
              'c': 3,
              'w': 15.2,
              'l': [1, 1],
              'one': 0,
              'park': [1, 1],
              'walk': [3.6, 3],
              'med': 0,
              'tram': 1,
              'grade': 1,
              'p': [1, 2, 3, 4],
            },
          ],
          'nodes': [
            {
              'k': 'cross',
              'x': 1,
              'z': 2,
              'st': [ref],
              'sig': 1,
              'zebra': 15,
              'stop': 0,
            },
          ],
          'things': [
            {'k': 'lamp', 'x': 5, 'z': 3, 'h': 6.2, 't': ''},
          ],
          'trees': [
            [4, 3, 7.2, 3.7, 2],
          ],
          'areas': [
            {
              'k': 'park',
              'n': 'Sunset',
              'crop': '',
              'p': [1, 1, 2, 3, 4, 6],
            },
          ],
          'fences': [
            {
              'k': 'hedge',
              'h': 2,
              'p': [1, 2, 3, 4],
            },
          ],
        }),
      ),
    );

Uint8List buildings() {
  final buffer = Uint8List(42);
  final view = Uint8List.sublistView(buffer, 1);
  final data = ByteData.sublistView(view);
  view.setAll(0, ascii.encode('BL01'));
  data.setUint16(4, 1, Endian.little);
  data.setFloat32(6, -1.25, Endian.little);
  data.setUint16(10, 605, Endian.little);
  data.setUint16(12, 123, Endian.little);
  view.setAll(14, [1, 2, 0x9a, 7, 4, 15, 0xaa, 0xbb, 0xcc, 3, 4]);
  var offset = 25;
  for (final v in [-1, 0, -1, 16, 16, 16, 16, 0]) {
    data.setInt16(offset, v, Endian.little);
    offset += 2;
  }
  return view;
}

void main() {
  test('unaligned BL01 with signed corners, packed RGB and flags', () {
    final b = TownBuilding.decode(buildings()).single;
    expect(b.baseHeight, -1.25);
    expect(b.wallHeight, 6.05);
    expect(b.ridgeHeight, 1.23);
    expect(b.use, BuildingUse.rowHouse);
    expect(b.townId, 4);
    expect(b.levels, 2);
    expect(b.year, 1946);
    expect(b.frontEdge, 3);
    expect(b.roofColor, 0xaabbcc);
    expect(b.points, [-.0625, 0, -.0625, 1, 1, 1, 1, 0]);
    expect(b.partyLeft && b.partyRight && b.corner && b.garage, isTrue);
    expect(b.far, isFalse);
  });

  test(
    'all street sections, streaming across split UTF-8 characters',
    () async {
      final longName = 'Cañada 土地 "}" ' * 800;
      final st = streets(name: longName);
      for (final tile in [
        TownTile.decode(st),
        await TownTile.read(st, buildings()),
      ]) {
        expect(tile.streets.single.name, longName);
        expect(tile.streets.single.tram, isTrue);
        expect(tile.streets.single.walk, [3.6, 3.0]);
        expect(tile.streets.single.highway, isFalse);
        expect(tile.nodes.single.streets, [0]);
        expect(tile.nodes.single.signal, isTrue);
        expect(tile.things.single.height, 6.2);
        expect(tile.trees.single.kind, 2);
        expect(tile.areas.single.name, 'Sunset');
        expect(tile.fences.single.points, [1, 2, 3, 4]);
      }
      expect(
        (await TownTile.read(st, buildings())).buildings.single.year,
        1946,
      );
    },
  );

  test('short records, invalid front, version, trailing data and bad references fail', () {
    for (final bad in [
      buildings().sublist(0, 5),
      buildings().sublist(0, 40),
      buildings()..[23] = 4,
      buildings()..[3] = 50,
      buildings()..[4] = 0,
      buildings()..[14] = 16,
    ]) {
      expect(() => TownBuilding.decode(bad), throwsFormatException);
    }
    expect(() => TownTile.decode(streets(ref: 1)), throwsFormatException);
    expect(() => TownTile.decode(streets()..[5] = 50), throwsFormatException);
  });

  test('town index follows the binary id', () {
    final t = TownInfo.decode(
      utf8.encode(
        '[{"id":0,"name":"Aptos","style":"coast",'
        '"population":0,"elevation_ft":32,"s0":1,"s1":2}]',
      ),
    ).single;
    expect(t.name, 'Aptos');
    expect(t.s1, 2);
  });

  final sample = Directory('route_data/town_sample');
  if (sample.existsSync()) {
    test('read the generated Judah and Half Moon Bay tiles', () async {
      final towns = TownInfo.decode(
        File('${sample.path}/towns.json').readAsBytesSync(),
      );
      for (final key in ['44_-176', '45_-176', '48_-144', '49_-144']) {
        final path = '${sample.path}/n/$key';
        final tile = await TownTile.read(
          File('$path.st').readAsBytesSync(),
          File('$path.bl').readAsBytesSync(),
        );
        final sf = key.endsWith('-176');
        expect(
          tile.streets.any(
            (s) => s.name == (sf ? 'Judah Street' : 'San Mateo Road'),
          ),
          isTrue,
        );
        expect(tile.buildings, isNotEmpty);
        expect(
          towns[tile.buildings.first.townId].name,
          sf ? 'San Francisco' : 'Half Moon Bay',
        );
      }
    });
  }
}
