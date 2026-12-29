import 'store.dart';

Store createStore() => MemoryStore();

class MemoryStore implements Store {
  final values = <String, String>{};

  @override
  String? read(String key) => values[key];

  @override
  void write(String key, String value) => values[key] = value;
}
