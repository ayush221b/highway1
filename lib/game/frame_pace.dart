import 'dart:math' as math;

/// Trim distant detail and extra passes before giving up any pixels.
enum PictureStep {
  full(1),
  lean(1),
  medium(.85),
  low(.72);

  const PictureStep(this.scale);
  final double scale;
}

/// Keeps motion even on fast screens. The game starts at the screen's own
/// rate. When it cannot hold that, frames come at mixed gaps, which looks
/// jerky even at a high average, so this settles for every second or third
/// refresh instead: 60 on a 120 Hz screen, 50 on a 100 Hz one.
class FramePace {
  static const _window = 2.0, _least = 45.0, _most = .06;

  /// Frames per second to stay under, or null for every refresh.
  double? limit;

  /// Seconds between refreshes, as far as the gaps show. 0 until known.
  double refresh = 0;

  int _every = 1, _bad = 0;
  double _sum = 0, _quiet = 1.5, _capped = 0;
  final _gaps = <double>[];

  PictureStep step = PictureStep.full;
  int _held = 0, _good = 0, _retry = 4;
  bool _probing = false;

  /// Start over: another screen size, picture quality or place.
  void reset() {
    step = PictureStep.full;
    _good = 0;
    _retry = 4;
    _probing = false;
    limit = null;
    _every = 1;
    _bad = 0;
    refresh = 0;
    _capped = 0;
    _pause(1.5);
  }

  void _pause(double seconds) {
    _quiet = seconds;
    _sum = 0;
    _held = 0;
    _gaps.clear();
  }

  /// Feeds the gap before this frame, measured between screen refreshes.
  /// True when [limit] changed.
  bool frame(double gap, {bool auto = false, int held = 0}) {
    // Loading, a hidden tab or a menu says nothing about how it runs.
    if (gap <= 0 || gap > .25) {
      _pause(math.max(_quiet, 1));
      return false;
    }
    if (_quiet > 0) {
      _quiet -= gap;
      return false;
    }
    // A demanding stretch of road must not cap the rest of the drive.
    // At a cap we cannot measure spare time, so periodically try full rate.
    if (limit != null && (_capped += gap) >= 30) {
      limit = null;
      _every = 1;
      _bad = 0;
      _capped = 0;
      _pause(1);
      return true;
    }
    _gaps.add(gap);
    _held += held;
    _sum += gap;
    // Check the picture once a second. Give the limiter longer to decide.
    final adjust = auto && limit == null;
    if (_sum < (adjust ? 1 : _window)) return false;
    if (_every == 1) {
      final sorted = [..._gaps]..sort();
      refresh = sorted[sorted.length ~/ 10];
    }
    final late = _gaps.where((g) => g > refresh * (_every + .5)).length;
    final share = late / _gaps.length;
    // The scene still ticks when the GPU reuses a frame. Count only new
    // pictures when deciding whether this size can hold 60.
    final fps = (_gaps.length - _held) / _sum;
    _pause(0);
    // Giving up every other refresh on a 100 Hz screen costs us 60 fps.
    // Only do that when most frames already take two refreshes.
    final next = 1 / (refresh * (_every + 1));
    final uneven = next >= _least && share > (next < 59 ? .5 : _most);
    if (adjust && _adjust(fps, uneven)) {
      _bad = 0;
      return false;
    }
    _bad = uneven ? _bad + 1 : 0;
    if (_bad < (adjust ? 4 : 2)) return false;
    _every++;
    _bad = 0;
    limit = 1 / (refresh * _every);
    _pause(1);
    return true;
  }

  // Give each cheaper setting a full window before considering a cap.
  // Back off after an unsuccessful upgrade to avoid cycling between sizes.
  bool _adjust(double fps, bool uneven) {
    final slow = fps < 55 || uneven;
    if (_probing) {
      _retry = slow ? math.min(32, _retry * 2) : 4;
      _probing = false;
    }
    if (slow) {
      _good = 0;
      if (step == PictureStep.low) return false;
      step = PictureStep.values[step.index + 1];
      return true;
    }
    if (step == PictureStep.full || fps < 58) {
      _good = 0;
      return false;
    }
    if (++_good < _retry) return false;
    _good = 0;
    _probing = true;
    step = PictureStep.values[step.index - 1];
    return true;
  }
}
