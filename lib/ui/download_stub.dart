import 'dart:typed_data';

void downloadPicture(Uint8List png, {String name = ''}) =>
    throw UnsupportedError('Open the demo in Chrome to save pictures.');

void downloadTextFile(String text, {required String name}) =>
    throw UnsupportedError('Open the game in Chrome to export saves.');

Future<String?> pickTextFile({
  String accept = '.json,application/json',
}) async => null;
