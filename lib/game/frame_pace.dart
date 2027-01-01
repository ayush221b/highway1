import 'dart:math' as math;

import 'graphics_card.dart';

/// How much picture to draw. Each level gives up what costs most and shows
/// least before the next.
enum PictureStep {
  full(
    'High',
    pixels: double.infinity,
    plants: 240,
    shadows: (2, 1280, 245),
    groves: true,
  ),
  lean(
    'High with less detail far away',
    pixels: 5200000,
    plants: 170,
    shadows: (2, 1280, 130),
    mirrors: false,
    groves: true,
  ),
  medium(
    'Medium',
    pixels: 2000000,
    plants: 170,
    shadows: (2, 1280, 110),
    mirrors: false,
    looks: 4,
    lamps: 8,
  ),
  low(
    'Low',
    pixels: 920000,
    plants: 110,
    shadows: (1, 1024, 45),
    mirrors: false,
    mixed: false,
    coarse: true,
    looks: 2,
    lamps: 0,
  ),
  least(
    'Lowest',
    pixels: 600000,
    plants: 60,
    shadows: (1, 640, 24),
    mirrors: false,
    mixed: false,
    coarse: true,
    looks: 2,
    lamps: 0,
  );

  const PictureStep(
    this.label, {
    required this.pixels,
    required this.plants,
    required this.shadows,
    this.mirrors = true,
    this.groves = false,
    this.mixed = true,
    this.coarse = false,
    this.looks = 8,
    this.lamps = 12,
  });

  /// For people, in the words of the settings.
  final String label;

  /// The most pixels the 3D view may draw, however large the window. A share
  /// of the screen's own pixels let a small laptop with a sharp screen draw as
  /// much as a desktop.
  final double pixels;

  /// Metres to the last grass and scrub.
  final double plants;

  /// How many pictures of the sun's shadows, how wide each is in pixels, and
  /// how many metres they reach.
  final (int, int, double) shadows;

  /// Whether the car's paint mirrors what it passes.
  final bool mirrors;

  /// Whether redwood groves get their own trees, floor and air, and the car a
  /// deeper paint. Both kinds of High do, or Auto would swap the forest each
  /// time it goes from one to the other.
  final bool groves;

  /// Whether the light of two skies is mixed while one turns into the other.
  final bool mixed;

  /// Whether all but the nearest ground has a quarter of the triangles.
  final bool coarse;

  /// How sharp the ground, the road and walls stay towards the distance; see
  /// Slant.
  final int looks;

  /// How many street lamps light the road at once. None also leaves tunnels
  /// without the light of theirs.
  final int lamps;

  /// The scale for a window of [window] pixels, never above its own.
  double scale(double window) =>
      window <= pixels ? 1 : math.sqrt(pixels / window);
}

/// Keeps motion even, and Auto's picture within what the machine can draw.
///
/// The game starts at the screen's own rate. When it cannot hold that, frames
/// come at mixed gaps, which looks jerky even at a high average, so this
/// settles for every second or third refresh instead: 60 on a 120 Hz screen,
/// 50 on a 100 Hz one, and 30 on a 60 Hz one when nothing else helps.
class FramePace {
  /// Seconds. Drops are judged on the short look, everything else on the long.
  static const _short = .4, _long = 1.0, _manual = 2.0;

  /// Below this many frames a second a cap is a last resort.
  static const _least = 45.0;

  /// Levels under this one cost too much of the picture to spend on going
  /// above 60 frames a second.
  static const _floorAbove60 = PictureStep.low;

  static PictureStep firstStep(CardClass card) => switch (card) {
    CardClass.fast => PictureStep.full,
    CardClass.middling => PictureStep.medium,
    CardClass.slow => PictureStep.low,
  };

  /// Frames per second to stay under, or null for every refresh.
  double? limit;

  /// Seconds between refreshes, as far as the gaps show. 0 until known.
  double refresh = 0;

  /// New pictures per second over the last full look.
  double fps = 0;

  PictureStep step = PictureStep.full;

  int _every = 1, _bad = 0, _held = 0;
  double _sum = 0, _quiet = _pauseAtStart, _capped = 0, _again = 30;
  double _good = 0;

  /// Good seconds asked for before each level is tried, longer after it has
  /// failed. Every failed try is a second of stutter.
  final _waits = List.filled(PictureStep.values.length, _firstWait);
  static const _firstWait = 6.0;
  bool _probing = false;
  final _gaps = <double>[];

  // The short look: frames, how many of them were late or showed the last
  // picture again, how many showed it again, and their seconds.
  int _seen = 0, _late = 0, _same = 0;
  double _glance = 0;

  static const _pauseAtStart = .4;

  /// Pixels of the window, to tell how much more a better level would draw.
  double window = double.infinity;

  /// Milliseconds a picture may take on the graphics chip by the look of it
  /// now and still be worth trying. More than a refresh, because a chip with
  /// little to do runs slower and looks busier than it is.
  static const _worthTrying = 22.0;

  // Two pictures are timed before each try. That may cost two late frames; a
  // try that fails costs a second of them.
  final _drawn = <double>[];
  bool _timing = false;
  bool get wantsDrawing => _timing && _drawn.length < 2;

  /// How long the graphics chip took over the last picture, milliseconds, or
  /// 0 where nobody can tell.
  void drew(double milliseconds) => _drawn.add(milliseconds);

  void _forgetDrawing() {
    _drawn.clear();
    _timing = false;
  }

  // What was last told to the log, and for how long nothing has changed.
  (PictureStep, double?)? _told;
  double _still = 0;

  /// Another kind of machine or picture setting: start at [at].
  void begin(PictureStep at) {
    step = at;
    _waits.fillRange(0, _waits.length, _firstWait);
    _again = 30;
    _told = null;
    refresh = 0;
    _lift();
    reset();
  }

  /// Another place, or something in front of the road. What the machine can
  /// draw has not changed, so the level and the cap stay; only what was being
  /// measured is thrown away.
  void reset() {
    _probing = false;
    _forgetDrawing();
    _good = 0;
    _bad = 0;
    _still = 0;
    _pause(_pauseAtStart);
  }

  /// The window has changed, and may be on another screen.
  void resized(double pixels) {
    window = pixels;
    refresh = 0;
    _lift();
    reset();
  }

  void _lift() {
    limit = null;
    _every = 1;
    _bad = 0;
    _capped = 0;
  }

  void _pause(double seconds) {
    _quiet = seconds;
    _sum = 0;
    _held = 0;
    _seen = _late = _same = 0;
    _glance = 0;
    _gaps.clear();
  }

  /// The rate to hold: 60, or the cap where there is one.
  double get _goal => math.min(60, limit ?? 60);

  /// Feeds the gap before this frame, measured between screen refreshes.
  /// [held] counts pictures shown again because the graphics chip was behind.
  /// True when [limit] changed.
  bool frame(double gap, {bool auto = false, int held = 0}) {
    // Loading, a hidden tab or a menu says nothing about how it runs.
    if (gap <= 0 || gap > .25) {
      _pause(math.max(_quiet, _pauseAtStart));
      return false;
    }
    _still += gap;
    if (_quiet > 0) {
      _quiet -= gap;
      return false;
    }
    // A demanding stretch of road must not cap the rest of the drive.
    // At a cap we cannot measure spare time, so try the full rate again,
    // less and less often while that fails.
    if (limit != null && (_capped += gap) >= _again) {
      _again = math.min(300, _again * 2);
      if (auto && _goal < _least) step = PictureStep.values.last;
      _lift();
      _pause(.25);
      return true;
    }
    _gaps.add(gap);
    _held += held;
    _sum += gap;
    if (auto) {
      _seen++;
      _glance += gap;
      _same += held;
      if (held > 0 || gap * _goal > 1.3) _late++;
      // Three long frames in a row can be a piece of road arriving.
      if (_glance >= _short && _seen >= 8 || _glance >= .7) {
        if (_clearlyBad()) return false;
        _seen = _late = _same = 0;
        _glance = 0;
      }
    }
    if (_sum < (auto ? _long : _manual)) return false;
    if (_every == 1) {
      final sorted = [..._gaps]..sort();
      refresh = sorted[sorted.length ~/ 10];
      // No screen refreshes this slowly: every single frame came late.
      if (refresh > .021) refresh = 1 / 60;
    }
    final late = _gaps.where((g) => g > refresh * (_every + .5)).length;
    final share = math.min(1.0, (late + _held) / _gaps.length);
    // The scene still ticks when the GPU reuses a frame. Count only new
    // pictures when deciding whether this size can hold 60, and leave out the
    // longest wait: a piece of road arriving is not the picture's doing.
    fps = (_gaps.length - _held) / _sum;
    final steady = (_gaps.length - 1 - _held) / (_sum - _gaps.reduce(math.max));
    _pause(0);
    final next = 1 / (refresh * (_every + 1));
    // Giving up every other refresh on a 100 Hz screen costs us 60 fps.
    // Only do that when most frames already take two refreshes. An even 30
    // beats an uneven 40, but not a 60 that slips now and then.
    final uneven =
        next >= 28 && share > (next < _least ? .3 : (next < 59 ? .5 : .06));
    if (auto && _adjust(steady, uneven, share)) {
      _bad = 0;
      return false;
    }
    _bad = uneven ? _bad + 1 : 0;
    if (_bad < (auto && next >= _least ? 4 : 2)) return false;
    _every++;
    _bad = 0;
    limit = 1 / (refresh * _every);
    // With twice the time for each frame the picture can be better again.
    if (auto && limit! < _least) step = PictureStep.low;
    _pause(.25);
    return true;
  }

  /// Most frames of the last moment came late. One long frame, such as a new
  /// stretch of road arriving, does not count.
  bool _clearlyBad() {
    if (_late / _seen <= .5 || step == PictureStep.values.last) return false;
    fps = (_seen - _same) / _glance;
    // A level that was only being tried goes back to the one that worked.
    _down(!_probing && fps < _goal * .45 ? 2 : 1);
    return true;
  }

  void _down(int levels) {
    if (_probing) {
      _waits[step.index] = math.min(240, _waits[step.index] * 4);
    }
    _probing = false;
    _forgetDrawing();
    _good = 0;
    _bad = 0;
    _still = 0;
    step = PictureStep
        .values[math.min(step.index + levels, PictureStep.values.length - 1)];
    // The first frames at another size rebuild what they draw into.
    _pause(.25);
  }

  bool _adjust(double steady, bool uneven, double share) {
    final slow = steady < _goal * .92;
    if (slow || uneven && step.index < _floorAbove60.index) {
      if (step == PictureStep.values.last) {
        _good = 0;
        return false;
      }
      _down(1);
      return true;
    }
    if (_probing) {
      _probing = false;
      _waits[step.index] = _firstWait;
    }
    if (step == PictureStep.full || steady < _goal * .97 || share > .05) {
      _good = 0;
      return false;
    }
    _good += _long;
    if (_good < _waits[step.index - 1]) return false;
    final better = PictureStep.values[step.index - 1];
    if (_drawn.length < 2) {
      _timing = true;
      return false;
    }
    final now = _drawn.reduce(math.min);
    final more =
        math.min(window, better.pixels) / math.min(window, step.pixels);
    _forgetDrawing();
    if (more.isFinite && now * more > _worthTrying) {
      _good = 0;
      _waits[better.index] = math.min(240, _waits[better.index] * 2);
      return false;
    }
    // Room to spare: try one better, and wait four times as long before the
    // next try if that fails.
    _good = 0;
    _still = 0;
    _probing = true;
    step = better;
    _pause(.25);
    return true;
  }

  /// True once after the picture has settled, and again after it has settled
  /// on something else.
  bool settled() {
    if (_still < 3 || fps == 0 || _told == (step, limit)) return false;
    _told = (step, limit);
    return true;
  }
}
