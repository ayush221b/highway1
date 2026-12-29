part of 'game_audio.dart';

double _unit(double x) => x.clamp(0.0, 1.0);

/// Only send changed targets over JS interop. The browser interpolates on
/// the audio clock, including between infrequent or late video frames.
class _Control {
  _Control(this.param, [this.smoothing = .035]);
  final web.AudioParam param;
  final double smoothing;
  double? _last;

  void set(double value, double now) {
    if (value == _last) return;
    if (_last == null) {
      param.setValueAtTime(value, now);
    } else {
      param.setTargetAtTime(value, now, smoothing);
    }
    _last = value;
  }
}

class _Mixer {
  _Mixer(this.context) {
    // Every path, including the tunnel tail, passes through the pause gate
    // and this single soft-knee limiter. No oversampling/filters after it.
    output = context.createWaveShaper();
    final curve = Float32List(4097);
    for (var i = 0; i < curve.length; i++) {
      final x = 2 * i / (curve.length - 1) - 1;
      final excess = math.max(0.0, x.abs() - .64);
      curve[i] =
          x.sign *
          (math.min(x.abs(), .64) + .24 * (1 - math.exp(-excess / .24)));
    }
    output.curve = curve.toJS;
    output.connect(context.destination);
    final gate = _gain(output);
    _gate = gate.gain;
    final master = _gain(gate);
    _master = _Control(master.gain);
    _cabin = _filter(master, 'lowpass', 15000);
    _bus = _gain(_cabin, 1);
    final wet = _gain(_cabin);
    _reverb = _Control(wet.gain, .12);
    final walls = context.createConvolver()
      ..normalize = false
      ..buffer = _samples.tunnel;
    walls.connect(_filter(wet, 'lowpass', 3400));
    _bus.connect(walls);

    final exhaust = _filter(_bus, 'lowpass', 900);
    _brightness = _Control(exhaust.frequency);
    final engine = _gain(exhaust);
    _power = _Control(engine.gain, .022);
    final crank = context.createOscillator()
      ..setPeriodicWave(_flatSix(context));
    _pitch = _Control(crank.frequency, .018);
    crank.connect(engine);
    crank.start();

    final inlet = _filter(exhaust, 'bandpass', 650, 1.3);
    _inletPitch = _Control(inlet.frequency);
    _intake = _noise(inlet, .17);
    _burble = _noise(
      _filter(_bus, 'lowpass', 260),
      0,
      buffer: _samples.strikes(7, .038, 3.8),
    );

    final road = _filter(_bus, 'lowpass', 700);
    _roadPitch = _Control(road.frequency);
    _rolling = _noise(road, .61);
    _tread = _noise(_filter(_bus, 'bandpass', 1450, .9), 1.28);
    final squeal = _filter(_bus, 'bandpass', 940, 28);
    _squealPitch = _Control(squeal.frequency);
    _slip = _noise(squeal, 2.7);
    final gravel = _gain(_filter(_bus, 'bandpass', 1250, .8));
    _gravel = _Control(gravel.gain);
    _stoneRate = _Control(
      _loop(_samples.strikes(65, .008, 2.4), gravel, 0).playbackRate,
    );

    _sand = _noise(_filter(_bus, 'bandpass', 470, .55), .39);
    _rush = _noise(_filter(_bus, 'bandpass', 780, .45), 1.61);
    _bubbles = _noise(
      _filter(_bus, 'lowpass', 520),
      0,
      buffer: _samples.strikes(24, .045, 2.9),
    );

    _wind = _noise(_filter(_bus, 'lowpass', 480), 1.83);
    _swell = _noise(_filter(_bus, 'lowpass', 290), 2.17);
    _foam = _noise(_filter(_bus, 'bandpass', 1150, .7), .97);
    _gulls = _gain(_bus);
    _sea = _Control(_gulls.gain, .16);

    // Roof taps are audible in the cabin even when the glass cuts the hiss.
    _rain = _noise(_filter(_bus, 'bandpass', 3200, .65), 2.43);
    _roof = _noise(
      _filter(master, 'bandpass', 1050, 1.8),
      0,
      buffer: _samples.strikes(220, .0035, 2.8),
    );
    // Prepare one-shots here so their first use never stalls a frame.
    _impact = _samples.impact;
    _call = _samples.gull;
    _splash = _samples.splash;
  }

  final web.BaseAudioContext context;
  late final _samples = _Samples(context);
  final _random = math.Random(1);
  late final web.WaveShaperNode output;
  late final web.GainNode _bus, _gulls;
  late final web.BiquadFilterNode _cabin;
  late final web.AudioParam _gate;
  late final web.AudioBuffer _impact, _call, _splash;
  late final _Control _sand, _rush, _bubbles;
  late final _Control _master, _reverb, _pitch, _power, _brightness;
  late final _Control _inletPitch, _intake, _burble;
  late final _Control _rolling, _roadPitch, _tread, _slip, _squealPitch;
  late final _Control _stoneRate, _gravel, _wind, _swell, _foam, _sea;
  late final _Control _rain, _roof;

  web.GainNode _gain(web.AudioNode destination, [double level = 0]) {
    final node = context.createGain();
    node.gain.value = level;
    node.connect(destination);
    return node;
  }

  web.BiquadFilterNode _filter(
    web.AudioNode destination,
    String type,
    double frequency, [
    double q = 0,
  ]) {
    final node = context.createBiquadFilter()..type = type;
    node.frequency.value = frequency;
    node.Q.value = q;
    node.connect(destination);
    return node;
  }

  web.AudioBufferSourceNode _loop(
    web.AudioBuffer buffer,
    web.AudioNode destination,
    double offset,
  ) {
    final source = context.createBufferSource()
      ..buffer = buffer
      ..loop = true;
    source.connect(destination);
    source.start(0, offset);
    return source;
  }

  _Control _noise(
    web.AudioNode destination,
    double offset, {
    web.AudioBuffer? buffer,
  }) {
    final volume = _gain(destination);
    _loop(buffer ?? _samples.noise, volume, offset);
    return _Control(volume.gain);
  }

  void _play(
    web.AudioBuffer sound,
    web.AudioNode destination,
    double level,
    double rate,
  ) {
    final source = context.createBufferSource()..buffer = sound;
    source.playbackRate.value = rate;
    source.connect(_gain(destination, level));
    source.start();
  }

  double _elapsed = 0, _lastImpact = 0, _nextCall = 5;
  bool? _paused;
  double _muffle = 0;

  void _fade(double now, double target, double seconds) {
    // A new ramp starts at the preceding automation event. Anchor it here
    // even if the last fade finished many seconds ago.
    _gate.cancelAndHoldAtTime(now);
    _gate.setValueAtTime(_gate.value, now);
    _gate.linearRampToValueAtTime(target, now + seconds);
  }

  void fadeOut() => _fade(context.currentTime, 0, .015);

  void update(AudioFrame f, double dt) {
    final now = context.currentTime;
    if (_paused != f.paused) {
      _fade(now, f.paused ? 0 : 1, _paused == null ? .035 : .15);
      _paused = f.paused;
    }
    if (f.paused) return;
    final muffle = f.under > .6
        ? 340.0
        : f.insideCar
        ? 680.0
        : 15000.0;
    if (_muffle != muffle) {
      _cabin.frequency.setTargetAtTime(muffle, now, f.under > .6 ? .4 : .055);
      _muffle = muffle;
    }
    // Leave 6 dB of headroom for road noise and transients at full load.
    _master.set(.5 * _unit(f.masterVolume), now);
    _reverb.set(.46 * _unit(f.tunnel), now);

    _elapsed += dt.clamp(0.0, .25);
    final t = _elapsed;
    final rpm = f.rpm.clamp(0.0, 12000.0);
    final revs = _unit(rpm / 7600);
    final load = _unit(f.throttle);
    final running = _unit(rpm / 650);
    _pitch.set(rpm / 120, now);
    final miss = f.coughing && math.sin(t * 21) + math.sin(t * 13.7) > .5;
    _power.set(
      running * (.18 + .22 * load + .045 * revs) * (miss ? .2 : 1),
      now,
    );
    _brightness.set(410 + 820 * revs + load * (800 + 2400 * revs), now);
    _inletPitch.set(320 + 1220 * revs, now);
    _intake.set(running * load * (.14 + .25 * revs), now);
    _burble.set(_unit((rpm - 1500) / 2200) * _unit(1 - 6 * load) * 1.6, now);

    final speed = f.speed.abs(); // m/s, including reverse.
    final roll = _unit(speed / 65);
    final slip = _unit(f.tireSlip);
    _rolling.set(.69 * math.sqrt(roll), now);
    _roadPitch.set(320 + 610 * roll, now);
    _tread.set(.16 * roll, now);
    _slip.set(1.9 * slip, now);
    _squealPitch.set(
      730 + 290 * slip + 140 * roll + 35 * math.sin(36 * t),
      now,
    );
    _stoneRate.set(.65 + 1.2 * roll, now);
    _gravel.set(_unit(f.offRoad) * _unit(speed / 5) * (.58 + .65 * roll), now);
    _sand.set(_unit(f.sand) * _unit(speed / 6) * (.62 + .75 * roll), now);
    _rush.set(1.15 * math.sqrt(_unit(f.wading)), now);
    _bubbles.set(
      math.max(f.coughing ? .8 : 0, 1.5 * _unit(f.under * 1.6)),
      now,
    );
    if (f.splash > .08) {
      _play(_splash, _bus, .5 + .9 * f.splash, 1.12 - .34 * f.splash);
    }
    final air = _unit((speed - 60 / 3.6) / 50);
    _wind.set(air * (.88 + .1 * math.sin(t * 2.1)), now);

    final surf = _unit(f.surf);
    final wave = .5 + .31 * math.sin(.93 * t) + .19 * math.sin(1.47 * t + .7);
    _swell.set(surf * (.32 + .71 * wave), now);
    _foam.set(surf * (.045 + .23 * wave * wave), now);
    _sea.set(surf, now);
    if (surf > .45 && t >= _nextCall) {
      _play(_call, _gulls, .095, .86 + .26 * _random.nextDouble());
      _nextCall = t + 12 + 18 * _random.nextDouble();
    }
    final rain = _unit(f.rain);
    _rain.set(.21 * rain, now);
    _roof.set(rain * (f.insideCar ? .95 : .48), now);

    // The physics signal is a decaying maximum, not a new hit every tick.
    if (f.impact > _lastImpact + .25) {
      final strength = _unit(f.impact / 12);
      _play(_impact, _bus, 1.35 * math.sqrt(strength), 1.2 - .45 * strength);
    }
    _lastImpact = f.impact;
  }
}
