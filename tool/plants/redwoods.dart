// Writes the four near redwoods of High for forest_art.py to photograph.
// usage: fvm dart run tool/plants/redwoods.dart OUT.bin
import 'dart:io';
import 'dart:typed_data';

import 'package:highway1/world/redwood_model.dart';

void main(List<String> args) {
  final out = BytesBuilder();
  for (var i = 0; i < Redwood.variants; i++) {
    final mesh = Redwood(i).near();
    out.add(
      Uint32List.fromList([mesh.count, mesh.indices.length]).buffer
          .asUint8List(),
    );
    for (final list in [mesh.p, mesh.n, mesh.t, mesh.m]) {
      out.add(list.buffer.asUint8List());
    }
    out.add(Uint32List.fromList(mesh.indices).buffer.asUint8List());
    stdout.writeln(
      'kind $i: ${mesh.count} corners, ${mesh.indices.length ~/ 3} triangles, middle ${Redwood(i).middle().indices.length ~/ 3}',
    );
  }
  File(args.single).writeAsBytesSync(out.takeBytes());
}
