import '../core/contracts.dart';
import '../core/features.dart';
import 'journey.dart';

/// One of the loveliest parts of the road, driven for its own sake: nothing
/// to win, nothing to fail.
class ScenicDrive implements RoadPart {
  const ScenicDrive(
    this.slug,
    this.title,
    this.brief,
    this.start,
    this.end,
    this.hour,
    this.minutes, {
    this.weather = Weather.clear,
  });

  /// Names its picture, and the drive in the list of finished ones.
  final String slug;
  @override
  final String title, brief;
  @override
  final double start, end, hour;
  @override
  final Weather weather;

  /// At an easy pace: as long as the car takes when it drives itself.
  final int minutes;
  double get length => end - start;
}

/// In road order. Each was picked from pictures taken along the whole road.
List<ScenicDrive> scenicDrives(RoadFeatures route) {
  double at(String name) => route.placeNamed(name).s;
  return [
    ScenicDrive(
      'golden-gate-bridge',
      'Golden Gate Bridge',
      'Under both orange towers, between the ocean and the bay.',
      at('Vista Point'),
      at('Golden Gate Toll Plaza'),
      16.5,
      3,
    ),
    ScenicDrive(
      'devils-slide',
      'Devil’s Slide',
      'A bridge, a tunnel through the mountain, and surf below on the far side.',
      at('Pacifica') + 700,
      at('Gray Whale Cove') + 800,
      17.5,
      4,
    ),
    ScenicDrive(
      'pescadero',
      'Pescadero beaches',
      'Low bluffs, dunes at the creek mouth and fields of flowers by the sea.',
      at('Pescadero State Beach') - 1400,
      at('Bean Hollow') + 600,
      10,
      4,
    ),
    ScenicDrive(
      'point-lobos',
      'Point Lobos',
      'Tall pines, a white cove, then green hills above the water.',
      at('Point Lobos'),
      at('Granite Canyon Bridge') + 1100,
      15,
      8,
    ),
    ScenicDrive(
      'bixby-creek-bridge',
      'Bixby Creek Bridge',
      'Two high arches, and a cliff road that turns into the evening sun.',
      at('Rocky Creek Bridge'),
      at('Little Sur River') + 1600,
      19.2,
      8,
    ),
    ScenicDrive(
      'big-sur-redwoods',
      'Big Sur redwoods',
      'Out of a meadow and into tall trees, with light coming down through them.',
      at('Andrew Molera State Park'),
      at('McWay Falls') - 11700,
      10,
      12,
    ),
    ScenicDrive(
      'mcway-falls',
      'McWay Falls',
      'A ledge cut into bare rock, high over open water.',
      at('McWay Falls') - 4700,
      at('McWay Falls') + 600,
      16,
      5,
    ),
    ScenicDrive(
      'lucia',
      'Lucia',
      'Round one headland after another, above a wide blue-green bay.',
      at('Lucia') - 1600,
      at('Lucia') + 7300,
      15,
      7,
    ),
    ScenicDrive(
      'ragged-point',
      'Ragged Point',
      'The tightest bends of all, down the last cliffs of Big Sur.',
      at('Salmon Creek') - 2500,
      at('Ragged Point') + 800,
      18.6,
      10,
    ),
  ];
}

/// Where someone is in the scenic drives, and which ones they have finished.
class Scenic {
  Scenic(RoadFeatures route, {this.log, String? done, this.onDone})
    : drives = scenicDrives(route) {
    final slugs = {for (final d in drives) d.slug};
    this.done.addAll((done ?? '').split(',').where(slugs.contains));
  }

  final List<ScenicDrive> drives;
  final GameLog? log;

  /// Told the finished drives, to be stored.
  final void Function(String done)? onDone;
  final done = <String>{};

  int? _index;
  int? get index => _index;
  bool _all = false, _passed = false;

  /// Whether every drive is being driven, one after the other.
  bool get all => _all;

  /// Whether the end of this drive is behind the car. The drive still counts
  /// as the one being driven until the driver leaves or goes to another.
  bool get passed => _passed;

  /// Seconds at the wheel: in this drive, and in every one finished so far
  /// since the driver chose from the list.
  double seconds = 0, total = 0;
  double _was = 0;

  ScenicDrive? get drive => _index == null ? null : drives[_index!];

  /// The drive to offer after this one. After the last it is the first again,
  /// except for someone who has just driven them all.
  int? get next {
    final now = _index;
    if (now == null) return null;
    if (now < drives.length - 1) return now + 1;
    return _all ? null : 0;
  }

  bool get finishedAll => _passed && _index != null && next == null;

  Map<String, Object?> _about(ScenicDrive d) => {
    'drive': d.slug,
    'run': _all ? 'all' : 'one',
    'again': done.contains(d.slug),
  };

  /// [how] is 'list', 'offer' (the next drive was offered and taken) or 'road'
  /// (the car simply rolled on into it).
  void start(int i, {required String how, bool? all}) {
    if (all != null) {
      _all = all;
      total = 0;
    }
    _index = i;
    _passed = false;
    seconds = 0;
    _was = drives[i].start;
    log?.event('scenic_start', {..._about(drives[i]), 'how': how});
  }

  /// [dt] counts moving simulation time, excluding pauses and travel. True on
  /// the frame that finishes a drive.
  bool tick(double dt, double s) {
    final now = drive, was = _was;
    if (now == null) return false;
    _was = s;
    if (_passed) {
      if (next case final i? when _crossed(drives[i].start, was, s)) {
        start(i, how: 'road');
        _was = s;
      }
      return false;
    }
    seconds += dt;
    if (s < now.end) return false;
    _passed = true;
    total += seconds;
    log?.event('scenic_done', {..._about(now), 'seconds': seconds.round()});
    if (done.add(now.slug)) onDone?.call(done.join(','));
    if (finishedAll) log?.event('scenic_all_done', {'seconds': total.round()});
    return true;
  }

  static bool _crossed(double line, double was, double s) =>
      was < line && s >= line && s - was < 60;

  /// Notes that the offer was taken, [s] metres down the road.
  void take(double s) {
    final from = drive, to = next;
    if (from == null || to == null) return;
    log?.event('scenic_next', {
      'from': from.slug,
      'to': drives[to].slug,
      'run': _all ? 'all' : 'one',
      'after': (s - from.end).round(),
    });
  }

  /// [how] is 'menu', 'place', 'trip', 'story' or 'list'. Only a drive left
  /// before its end is noted.
  void leave(double s, String how) {
    if (drive case final now? when !_passed) {
      log?.event('scenic_left', {
        ..._about(now),
        's': s.round(),
        'left': (now.end - s).round(),
        'seconds': seconds.round(),
        'how': how,
      });
    }
    _index = null;
    _all = _passed = false;
    seconds = total = 0;
  }
}
