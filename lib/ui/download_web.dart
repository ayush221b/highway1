import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

void downloadPicture(Uint8List png, {String name = 'Highway 1.png'}) {
  web.HTMLAnchorElement()
    ..download = name
    ..href = 'data:image/png;base64,${base64Encode(png)}'
    ..click();
}

void downloadTextFile(String text, {required String name}) {
  final bytes = utf8.encode(text);
  web.HTMLAnchorElement()
    ..download = name
    ..href = 'data:application/json;base64,${base64Encode(bytes)}'
    ..click();
}

Future<String?> pickTextFile({String accept = '.json,application/json'}) {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = accept;
  final completer = Completer<String?>();
  void finish(String? value) {
    if (!completer.isCompleted) completer.complete(value);
  }

  input.addEventListener('cancel', ((web.Event _) => finish(null)).toJS);
  input.onchange = ((web.Event _) {
    final file = input.files?.item(0);
    if (file == null) return finish(null);
    final reader = web.FileReader();
    reader.onload = ((web.Event _) {
      finish(reader.result.dartify()?.toString());
    }).toJS;
    reader.onerror = ((web.Event _) => finish(null)).toJS;
    reader.readAsText(file);
  }).toJS;
  input.click();
  return completer.future;
}
