import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Reads the built route data that sits beside the game.
class RouteFiles {
  const RouteFiles([this.base = 'route/']);
  final String base;

  /// The file's bytes, or null when there is no such file. The time limit also
  /// counts waiting in the browser's queue, which is long on a slow phone.
  Future<Uint8List?> tryBytes(String path) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final r = await web.window
            .fetch(
              '$base$path'.toJS,
              web.RequestInit(
                mode: 'same-origin',
                redirect: 'error',
                signal: web.AbortSignal.timeout(30000),
              ),
            )
            .toDart;
        if (r.status == 404) return null;
        if (!r.ok) throw StateError('$path: ${r.status}');
        return (await r.arrayBuffer().toDart).toDart.asUint8List();
      } catch (_) {
        if (attempt == 3) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 250 << attempt));
      }
    }
  }

  Future<Uint8List> bytes(String path) async =>
      await tryBytes(path) ?? (throw StateError('$path is missing'));

  Future<Map<String, dynamic>> json(String path) async =>
      jsonDecode(utf8.decode(await bytes(path))) as Map<String, dynamic>;
}
