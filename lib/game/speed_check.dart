import 'dart:math' as math;

import 'frame_pace.dart';

/// Times every frame of one fixed drive, for `?speedcheck=1`, and says in
/// plain words how the game runs on this computer.
class SpeedCheck {
  static const seconds = 40.0;

  /// Where it starts, metres from the north end: the trees of Golden Gate
  /// Park first, then the houses and traffic of 19th Avenue.
  static const start = 7900.0, hour = 10.0;

  final _gaps = <double>[], _fresh = <int>[0];
  final _work = <double>[], _drawing = <double>[];
  final _steps = <PictureStep>[];
  double _time = 0, _pixels = 0;
  int _held = 0;

  /// Frames measured one at a time once the drive is over, when waiting for
  /// the graphics chip no longer spoils the count.
  static const _measured = 45;

  bool get driven => _time >= seconds;
  bool get done => driven && _drawing.length >= _measured;
  int get left => math.max(0, (seconds - _time).ceil());

  /// How long the graphics chip took over one frame after the drive.
  void drew(double milliseconds) => _drawing.add(milliseconds);

  /// One frame: seconds since the last, how many pictures were shown again,
  /// and milliseconds spent on the game itself.
  void frame(
    double gap, {
    required PictureStep step,
    required double pixels,
    int held = 0,
    double? work,
  }) {
    // A hidden or paused window stops the clock.
    if (driven || gap <= 0 || gap > 1) return;
    _gaps.add(gap);
    _time += gap;
    final second = _time.floor();
    while (_fresh.length <= second) {
      _fresh.add(0);
    }
    _fresh[second] += 1 - math.min(1, held);
    _held += held;
    if (work != null) _work.add(work);
    if (_steps.isEmpty || _steps.last != step) _steps.add(step);
    _pixels = pixels;
  }

  static double _middle(List<double> v) =>
      v.isEmpty ? 0 : ([...v]..sort())[v.length ~/ 2];

  SpeedReport report({
    required String card,
    required double window,
    double? limit,
    String about = '',
  }) => SpeedReport(
    average: _time == 0 ? 0 : (_gaps.length - _held) / _time,
    // The last one is cut short.
    each: _fresh.take(math.max(1, _time.floor())).toList(),
    longest: _gaps.fold(0.0, math.max) * 1000,
    steps: List.of(_steps),
    limit: limit,
    pixels: _pixels,
    window: window,
    card: card,
    work: _middle(_work),
    drawing: _middle(_drawing),
    about: about,
  );
}

class SpeedReport {
  const SpeedReport({
    required this.average,
    required this.each,
    required this.longest,
    required this.steps,
    required this.limit,
    required this.pixels,
    required this.window,
    required this.card,
    required this.work,
    required this.drawing,
    required this.about,
  });

  /// New pictures a second, over the whole drive and in each second of it.
  final double average;
  final List<int> each;

  /// The longest wait for one frame, milliseconds.
  final double longest;
  final List<PictureStep> steps;
  final double? limit;
  final double pixels, window;
  final String card, about;

  /// Milliseconds of a middling frame spent on the game itself and on the
  /// graphics chip.
  final double work, drawing;

  int get slowest => each.fold(999, math.min);

  static String _million(double v) => '${(v / 1e6).toStringAsFixed(1)} million';

  String get _level {
    if (steps.isEmpty) return 'None';
    final now = steps.last.label;
    final before = {
      for (final s in steps)
        if (s != steps.last) s.label,
    };
    return before.isEmpty ? now : '$now, after trying ${before.join(', ')}';
  }

  String get _part {
    String ms(double v) => '${v.toStringAsFixed(v < 9.5 ? 1 : 0)} ms';
    return drawing >= work
        ? 'Graphics: ${ms(drawing)} a frame, the game itself ${ms(work)}'
        : 'The game itself: ${ms(work)} a frame, graphics ${ms(drawing)}';
  }

  List<(String, String)> get rows => [
    ('Average', '${average.round()} frames a second'),
    ('Slowest second', '$slowest frames'),
    ('Longest wait for a frame', '${longest.round()} ms'),
    (
      'Picture quality',
      limit == null ? _level : '$_level, held to ${limit!.round()} a second',
    ),
    ('Pixels drawn', '${_million(pixels)} of ${_million(window)}'),
    ('Graphics', card),
    ('Takes the most time', _part),
  ];

  /// Everything above and a little more, for pasting into a message.
  String get text => [
    'Highway 1 speed check',
    for (final (name, value) in rows) '$name: $value',
    'Frames in each second: ${each.join(' ')}',
    if (about.isNotEmpty) about,
  ].join('\n');
}
