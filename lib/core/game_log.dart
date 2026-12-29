import 'dart:convert';

import 'contracts.dart';

/// Keeps the latest events on this device. Nothing leaves the computer.
class LocalLog implements GameLog {
  LocalLog(this._read, this._write, {DateTime Function()? now})
    : _now = now ?? DateTime.now {
    try {
      final saved = _read();
      if (saved != null) {
        _events.addAll(
          (jsonDecode(saved) as List).cast<Map<String, dynamic>>(),
        );
      }
    } catch (_) {
      // Unreadable history is not worth stopping the game for.
    }
  }

  static const keep = 400;
  final String? Function() _read;
  final void Function(String) _write;
  final DateTime Function() _now;
  final _events = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> get events => List.unmodifiable(_events);

  @override
  void event(String name, [Map<String, Object?> details = const {}]) {
    _events.add({'at': _now().toIso8601String(), 'event': name, ...details});
    if (_events.length > keep) _events.removeRange(0, _events.length - keep);
    try {
      _write(jsonEncode(_events));
    } catch (_) {
      // Storage can be full or blocked; the game goes on.
    }
  }
}
