import '../core/contracts.dart';
import '../core/features.dart';

enum LegState { ready, running, done, failed }

/// Part of the road with a time of day and weather of its own: a chapter of
/// the story, or a scenic drive.
abstract interface class RoadPart {
  String get title;
  String get brief;
  double get start;
  double get end;
  double get hour;
  Weather get weather;
}

/// A leg always requires reaching [end]. Optional rules apply together,
/// including on the frame the car crosses the line.
class Leg implements RoadPart {
  const Leg(
    this.title,
    this.note,
    this.brief,
    this.aim,
    this.start,
    this.end,
    this.hour, {
    this.weather = Weather.clear,
    this.clockRate = 1,
    this.before,
    this.within,
    this.noTouch = false,
    this.noHardKnock,
    this.damageUnder,
    this.photoHere,
    this.stop = false,
  });

  /// What Mrs Hudson, whose car it is, writes before the chapter.
  final String note;
  @override
  final String title, brief;
  final String aim;
  @override
  final double start, end, hour;
  @override
  final Weather weather;
  final bool stop, noTouch;
  final String? noHardKnock;
  final double? before, within, damageUnder;

  /// Last valid photo position, starting at [end].
  final double? photoHere;

  // Ten minutes on the breakfast clock take 5:33 at the wheel. Other
  // legs use real time, including the last light at Bixby.
  final double clockRate;
  double hourAt(double seconds) => (hour + seconds * clockRate / 3600) % 24;

  bool reached(double s, double speed, bool photoTaken) =>
      s >= end &&
      (!stop || speed.abs() < .5) &&
      (photoHere == null || (photoTaken && s <= photoHere!));

  String? failure(
    double s,
    double hour,
    double seconds,
    double damage,
    double? hit,
  ) {
    if (noTouch && hit != null) return 'You hit something';
    if (noHardKnock != null && hit != null && hit > 3) return noHardKnock;
    if (damageUnder != null && damage >= damageUnder!) return 'Too much damage';
    if (within != null && seconds > within!) return 'Time ran out';
    if (before != null && hour >= before!) {
      return photoHere == null ? 'You missed breakfast' : 'The sun went down';
    }
    if (photoHere != null && s > photoHere!) return 'You passed the photo spot';
    return null;
  }
}

/// Her last words, once the car is delivered.
const delivered =
    'Not a scratch I did not put there myself. Come in, there is tea.';

/// What she says to whoever finds the door.
const secretNote =
    'So you read the plate. He carried that door from London. Keep the hat.';

// The standalone UI and its tests have no route_data. Give them a short,
// evenly spaced road with the same chapter names, never a second survey.
final previewRoute = _preview();

RoadFeatures _preview() {
  const names = [
    'Vista Point',
    'Golden Gate Bridge',
    'Golden Gate Toll Plaza',
    'San Francisco',
    'Lake Street',
    'Daly City',
    'Sharp Park',
    'Pacifica',
    'Devil’s Slide',
    'Gray Whale Cove',
    'Pillar Point',
    'El Granada',
    'Half Moon Bay',
    'San Gregorio',
    'Pescadero State Beach',
    'Bean Hollow',
    'Pigeon Point',
    'Año Nuevo',
    'Davenport',
    'Wilder Ranch',
    'Santa Cruz',
    'Capitola',
    'Watsonville',
    'Moss Landing',
    'Castroville',
    'Marina',
    'Monterey',
    'Carmel-by-the-Sea',
    'Point Lobos',
    'Granite Canyon Bridge',
    'Garrapata Creek Bridge',
    'Rocky Creek Bridge',
    'Bixby Creek Bridge',
    'Little Sur River',
    'Andrew Molera State Park',
    'Big Sur Village',
    'McWay Falls',
    'Lucia',
    'Gorda',
    'Salmon Creek',
    'Ragged Point',
    'Piedras Blancas',
    'Elephant Seal Vista Point',
    'San Simeon',
    'Hearst Castle Road',
  ];
  final places = [
    for (final (i, name) in names.indexed) RoadPlace(i * 10000.0, name, ''),
  ];
  final bixby = places.firstWhere((p) => p.name == 'Bixby Creek Bridge');
  return RoadFeatures(
    places: places,
    bridges: [RoadBridge(bixby.s + 120, bixby.s + 360, name: bixby.name)],
  );
}

List<Leg> chapters(RoadFeatures route) {
  double at(String name) => route.placeNamed(name).s;
  return [
    Leg(
      'Out of the city',
      'The car is yours until Hearst Castle. Try not to fall for it.',
      'Reach the coast at Pacifica.',
      'Reach Pacifica',
      at('Sharp Park'),
      at('Pacifica'),
      7.4,
    ),
    Leg(
      'Devil’s Slide',
      'My husband scraped it in that tunnel. Once was enough.',
      'Drive through the tunnel and beyond without a scrape.',
      'Clear the tunnel',
      at('Pacifica'),
      at('Gray Whale Cove'),
      8,
      noTouch: true,
    ),
    Leg(
      'Breakfast in Half Moon Bay',
      'I booked you a table for half past eight. They do not hold tables.',
      'Get to Half Moon Bay before 8:30.',
      'Half Moon Bay by 8:30',
      at('El Granada'),
      at('Half Moon Bay'),
      8 + 20 / 60,
      clockRate: 1.8,
      before: 8.5,
    ),
    Leg(
      'The lighthouse',
      'He proposed to me there. Send me a picture.',
      'Stop at Pigeon Point and take a photo.',
      'Stop at Pigeon Point',
      at('Bean Hollow'),
      at('Pigeon Point'),
      10,
      stop: true,
      photoHere: at('Pigeon Point') + 160,
    ),
    Leg(
      'Boards to Santa Cruz',
      'The surfboards are for my granddaughter. She thinks I am joking.',
      'Get the surfboards to Santa Cruz without a hard knock.',
      'Protect the boards',
      at('Wilder Ranch'),
      at('Santa Cruz'),
      12,
      noHardKnock: 'The boards broke',
    ),
    Leg(
      'Fog on the bay',
      'You will meet fog by the bay. Go gently and it lifts.',
      'Follow the coast from Moss Landing to Castroville in the fog.',
      'Reach Castroville',
      at('Moss Landing'),
      at('Castroville'),
      15,
      weather: Weather.marineLayer,
    ),
    Leg(
      'The bridge at sunset',
      'Be at the bridge before the sun goes. You will see why.',
      'Take a photo at Bixby Creek Bridge before sunset.',
      'Photograph Bixby',
      at('Garrapata Creek Bridge'),
      at('Bixby Creek Bridge'),
      19.98,
      before: 20.2,
      photoHere: route.bridges.all
          .singleWhere((b) => b.name == 'Bixby Creek Bridge')
          .end,
    ),
    Leg(
      'Big Sur after dark',
      'No street lights after the bridge. That is rather the point.',
      'Reach Big Sur Village without a crash.',
      'Avoid a crash',
      at('Andrew Molera State Park') - 1500,
      at('Big Sur Village'),
      22,
      noHardKnock: 'You crashed',
    ),
    Leg(
      'The bends at Ragged Point',
      'He did these bends in five minutes, January 1954. I held the watch.',
      'Reach Ragged Point in five minutes.',
      'Reach Ragged Point',
      at('Salmon Creek') + 1160,
      at('Ragged Point'),
      8,
      within: 300,
    ),
    Leg(
      'Hearst Castle',
      'I am waiting by the gate. Mind the last corner.',
      'Deliver the car with less than a third of it damaged.',
      'Deliver the car',
      at('Elephant Seal Vista Point') + 1100,
      at('Hearst Castle Road') - 100,
      10,
      damageUnder: 1 / 3,
    ),
  ];
}

final storyChapterCount = chapters(previewRoute).length;

class Journey {
  Journey({
    RoadFeatures? route,
    List<double?> times = const [],
    this.secret = false,
  }) : legs = chapters(route ?? previewRoute) {
    for (var i = 0; i < legs.length && i < times.length; i++) {
      restore(i, times[i]);
    }
  }

  void restore(int i, double? t) {
    if (t != null && t.isFinite && t > 0 && t < 1e9) _best[i] = t;
  }

  GameLog? log;
  void Function(int index, double seconds)? onBest;
  void Function()? onSecret;
  final List<Leg> legs;
  late final _best = List<double?>.filled(legs.length, null);
  double? best(int index) => _best[index];
  int get stamps => _best.whereType<double>().length;
  int get next {
    final first = _best.indexOf(null);
    return first < 0 ? legs.length : first;
  }

  bool secret;
  void findSecret({double? at}) {
    if (secret) return;
    secret = true;
    log?.event('secret_found', {if (at != null) 's': at.round()});
    onSecret?.call();
  }

  LegState state = LegState.ready;
  int index = 0;
  Leg? get leg => state == LegState.ready ? null : legs[index];
  double seconds = 0;
  String? reason;

  bool start(int i) {
    if (i < 0 || i >= legs.length || i > next) return false;
    index = i;
    seconds = 0;
    reason = null;
    state = LegState.running;
    log?.event('leg_start', {'leg': i + 1, 'replay': best(i) != null});
    return true;
  }

  /// Ends the chapter for a reason that is not one of its own rules.
  void fail(String why) {
    if (state != LegState.running) return;
    reason = why;
    state = LegState.failed;
    log?.event('leg_failed', {'leg': index + 1, 'reason': why});
  }

  void leave() {
    state = LegState.ready;
    reason = null;
    seconds = 0;
  }

  /// [dt] counts moving simulation time, excluding pauses and travel.
  /// [hit] is null for no contact, otherwise closing speed in m/s.
  void tick(
    double dt, {
    required double s,
    required double speed,
    required double hour,
    required double damage,
    double? hit,
    bool photoTaken = false,
  }) {
    if (state != LegState.running) return;
    final current = legs[index];
    seconds += dt;
    reason = current.failure(s, hour, seconds, damage, hit);
    if (reason case final why?) {
      fail(why);
    } else if (current.reached(s, speed, photoTaken)) {
      state = LegState.done;
      if (seconds < (_best[index] ?? double.infinity)) {
        _best[index] = seconds;
        onBest?.call(index, seconds);
      }
      log?.event('leg_done', {
        'leg': index + 1,
        'seconds': seconds,
        'best': best(index),
      });
    }
  }
}
