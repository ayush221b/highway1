part of 'game_audio.dart';

/// The opening shares the engine's context and final limiter. It has its own
/// gain because the engine stays paused while the title and menu are up.
class Music {
  Music._(this._audio);

  static const _attack = .004;
  final GameAudio _audio;
  Future<ByteData>? _bytes;
  Future<void>? _decoding;
  web.AudioBuffer? _buffer;
  web.AudioBufferSourceNode? _source;
  web.AudioParam? _envelope;
  _Control? _level;
  double _volume = 1;
  double _offset = 0, _started = 0, _end = 0;

  /// Can prefetch before a gesture. In that case [GameAudio.start] finishes
  /// decoding on the new context. Await both before calling [play].
  Future<void> load() async {
    if (_audio._disposed || _buffer != null) return;
    try {
      final data = await (_bytes ??= rootBundle.load(
        'assets/world/music/opening.m4a',
      ));
      final context = _audio._mixer?.context;
      if (context != null && _buffer == null) {
        await (_decoding ??= _decode(context, data));
      }
    } catch (_) {
      _bytes = null;
      _decoding = null;
      rethrow;
    }
  }

  Future<void> _decode(web.BaseAudioContext context, ByteData data) async {
    // decodeAudioData takes ownership. Never detach the bundle's buffer.
    final bytes = Uint8List.fromList(Uint8List.sublistView(data));
    final decoded = await context.decodeAudioData(bytes.buffer.toJS).toDart;
    if (!_audio._disposed) _buffer = decoded;
    _bytes = null;
  }

  /// Seconds into the cue, frozen during suspension and at the end of a
  /// fade or the track. Explicit [stop] rewinds to zero.
  double get position {
    final context = _audio._mixer?.context;
    if (context == null || _source == null) return 0;
    return _offset + (math.min(context.currentTime, _end) - _started);
  }

  set volume(double value) {
    _volume = _unit(value);
    final context = _audio._mixer?.context;
    if (context != null) _level?.set(_volume, context.currentTime);
  }

  void play({double from = 0}) {
    final mixer = _audio._mixer;
    final buffer = _buffer;
    if (mixer == null || buffer == null) return;
    stop();
    if (from >= buffer.duration) return;
    final context = mixer.context;
    final level = mixer._gain(mixer.output);
    _level = _Control(level.gain);
    final gate = mixer._gain(level);
    final source = context.createBufferSource()..buffer = buffer;
    source.connect(gate);
    _source = source;
    final now = _started = context.currentTime;
    _level!.set(_volume, now);
    _envelope = gate.gain
      ..setValueAtTime(0, now)
      ..linearRampToValueAtTime(1, now + _attack);
    _offset = math.max(0, from);
    _end = now + buffer.duration - _offset;
    source.start(now, _offset);
  }

  /// Schedule the ramp and stop on the same clock, even between frames.
  void fade(double seconds) {
    final context = _audio._mixer?.context;
    if (context == null || _source == null) return;
    if (seconds <= 0) return stop();
    final now = context.currentTime;
    if (now >= _end) return;
    _end = math.min(_end, now + seconds);
    final gate = _envelope!;
    if (now >= _started + _attack) {
      gate.cancelAndHoldAtTime(now);
      gate.setValueAtTime(gate.value, now);
    }
    gate.linearRampToValueAtTime(0, _end);
    _source!.stop(_end);
  }

  void stop() {
    if (_audio._mixer?.context.currentTime == _started) {
      _source?.stop();
    } else {
      fade(.006);
    }
    _source = null;
    _envelope = null;
    _level = null;
  }
}
