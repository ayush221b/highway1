import 'package:web/web.dart' as web;

import 'store.dart';

Store createStore() => _LocalStore();

class _LocalStore implements Store {
  @override
  String? read(String key) => web.window.localStorage.getItem('highway1.$key');

  @override
  void write(String key, String value) =>
      web.window.localStorage.setItem('highway1.$key', value);
}
