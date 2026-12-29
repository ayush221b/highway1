import 'store_memory.dart' if (dart.library.js_interop) 'store_web.dart';

/// Values are stored separately so changing one option preserves unknown keys.
abstract interface class Store {
  factory Store() => createStore();
  String? read(String key);
  void write(String key, String value);
}
