import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/contracts.dart';
import '../core/features.dart';
import '../game/journey.dart';
import '../game/scenic.dart';
import '../game/speed_check.dart';
import '../game/trip.dart';
import 'settings.dart';
import 'store.dart';

export '../game/scenic.dart';
export '../game/trip.dart';

enum UiScreen {
  opening,
  start,
  journey,
  result,
  scenic,
  scenicEnd,
  wrecked,
  places,
  atlas,
  trips,
  travel,
  settings,
  credits,
  driving,
  pause,
  controls,
  photo,
  loading,
  failure,
  speed,
}

/// What a gamepad can do in a menu.
enum PadKey { up, down, left, right, press, back }

/// What the opening draws over the picture right now.
typedef FilmFrame = ({
  double black,
  double line,
  double title,
  double age,
  bool waiting,
  bool canSkip,
});

/// Parameters for an animated atlas travel scene ("Skip to the next place",
/// joining two story chapters, or going to a scenic drive).
class TravelPlan {
  const TravelPlan({
    required this.fromS,
    required this.toS,
    required this.fromName,
    required this.toName,
    this.subtitle,
    this.part,
    this.nextLegIndex,
    this.freshCar = false,
    this.arrive,
  });

  final double fromS, toS;
  final String fromName, toName;
  final String? subtitle;

  /// The part of the road at the other end, when it has a time and weather of
  /// its own. It is always driven south.
  final RoadPart? part;
  final int? nextLegIndex;
  final bool freshCar;

  /// Runs on arrival, in place of saving the trip there.
  final VoidCallback? arrive;
}

class GameUiModel extends ChangeNotifier {
  GameUiModel({
    Store? store,
    RoadFeatures? features,
    this.road,
    AtlasData? atlas,
    this.log,
  }) : _store = store ?? Store(),
       _atlas = atlas,
       route = features ?? previewRoute,
       journey = Journey(route: features) {
    scenic = Scenic(
      route,
      log: log,
      done: _read('scenic'),
      onDone: (done) => _write('scenic', done),
    );
    _tripPlaces = _buildTripPlaces(places, atlas);
    _navigator = TripNavigator(
      places: _tripPlaces,
      atlas: atlas,
      road: road,
      routeLength: length,
    );
    _saveStore = TripSaveStore(
      _store.read,
      _store.write,
      maxLength: length,
      lakeStreet: features?.placeNamed('Lake Street').s,
      placeForS: (at) => placeAt(at).name,
    );
    try {
      final loaded = _saveStore.loadAll();
      _trips = loaded.slots;
      _activeSlot = loaded.activeSlot;
      if (_saveStore.storageError) _storageError = true;

      if (activeTrip case final trip?) _restoreProgress(trip);
      _settings = GameSettings.read(_store);
      if (_settings.colour.stamps > journey.stamps) {
        _settings = _settings.copyWith(colour: CarColour.red);
      }
      _seenHelp = _store.read('controls') == 'seen';
    } catch (_) {
      _storageError = true;
    }
    _wireJourneyCallbacks();
    _recomputeGuidance();
  }

  void _wireJourneyCallbacks() {
    journey.onBest = (i, seconds) {
      unawaited(saveTrip(how: 'chapter', capturePicture: false));
    };
    journey.onSecret = () {
      showLetter(secretNote);
      unawaited(saveTrip(how: 'secret', capturePicture: false));
    };
  }

  static List<TripPlace> _buildTripPlaces(
    List<RoadPlace> places,
    AtlasData? atlas,
  ) {
    final byName = <String, TripPlace>{
      if (atlas != null)
        for (final p in atlas.places) p.name.toLowerCase(): p,
    };
    return [
      for (final p in places)
        if (byName[p.name.toLowerCase()] case final a?)
          TripPlace(
            name: p.name,
            s: p.s,
            description: p.description.isNotEmpty
                ? p.description
                : a.description,
            x: p.position?.x ?? a.x,
            z: p.position?.z ?? a.z,
            stretch: a.stretch,
            icon: a.icon,
            priority: a.priority,
            slug: a.slug,
          )
        else
          TripPlace(
            name: p.name,
            s: p.s,
            description: p.description,
            slug: TripPlace.slugify(p.name),
          ),
    ];
  }

  final RoadFeatures route;
  Journey journey;
  late final Scenic scenic;
  final Store _store;
  List<RoadPlace> get places => route.places;
  final RoadModel? road;
  GameLog? log;

  late List<TripPlace> _tripPlaces;
  List<TripPlace> get tripPlaces => _tripPlaces;

  late TripNavigator _navigator;
  TripNavigator get navigator => _navigator;
  late TripSaveStore _saveStore;

  AtlasData? _atlas;
  AtlasData? get atlas => _atlas;
  ui.Image? _atlasRelief;
  ui.Image? get atlasRelief => _atlasRelief;

  /// Attach loaded atlas vector data and shaded relief image.
  void attachAtlas(AtlasData data, {ui.Image? relief}) {
    _atlas = data;
    _atlasRelief = relief;
    final prevDest = _navigator.destination;
    _tripPlaces = _buildTripPlaces(places, data);
    _navigator = TripNavigator(
      places: _tripPlaces,
      atlas: data,
      road: road,
      routeLength: length,
    );
    if (prevDest != null) {
      _navigator.destination = tripPlaceNamed(prevDest.name) ?? prevDest;
    }
    _recomputeGuidance();
    notifyListeners();
  }

  /// Loads `assets/atlas/atlas.bin` and `assets/atlas/relief.jpg` from the bundle.
  Future<void> loadAtlasAssets([AssetBundle? bundle]) async {
    final b = bundle ?? rootBundle;
    try {
      final raw = await b.load('assets/atlas/atlas.bin');
      final data = AtlasData.parse(raw.buffer.asUint8List());
      ui.Image? relief;
      try {
        final imgData = await b.load('assets/atlas/relief.jpg');
        final codec = await ui.instantiateImageCodec(
          imgData.buffer.asUint8List(),
        );
        final frame = await codec.getNextFrame();
        relief = frame.image;
      } catch (_) {
        // Vector coastline and roads remain sharp even without the raster relief.
      }
      attachAtlas(data, relief: relief);
    } catch (_) {
      // Headless tests without generated atlas assets keep running smoothly.
    }
  }

  double get length => road?.length ?? places.last.s;
  bool _storageError = false, _seenHelp = false;
  bool get storageError => _storageError || _saveStore.storageError;

  /// Probes whether this browser allows writing to local storage.
  void probeStorage() {
    if (!_saveStore.probe()) {
      _storageError = true;
      notifyListeners();
    }
  }

  double? _saved;
  double? get saved => _saved;

  // --- 3-slot trips state ---
  List<SavedTrip?> _trips = List<SavedTrip?>.filled(3, null);
  List<SavedTrip?> get trips => List.unmodifiable(_trips);
  int _activeSlot = 0;
  int get activeSlot => _activeSlot;

  SavedTrip? get activeTrip => _trips[_activeSlot];

  /// The trip shown on the Start menu's "Continue" button.
  SavedTrip? get continueTrip => activeTrip;

  final Set<String> _visited = {};
  Set<String> get visitedPlaces => Set.unmodifiable(_visited);
  double _timePlayed = 0, _milesDriven = 0;
  double get timePlayed => _timePlayed;
  double get milesDriven => _milesDriven;

  String _damageJson = '[]';
  double _damageTotal = 0;
  String get currentDamageJson => _damageJson;
  double get currentDamageTotal => _damageTotal;

  void updateDamageSnapshot(String json, double total) {
    _damageJson = json;
    _damageTotal = total.clamp(0.0, 1.0);
  }

  /// Increments whenever a save succeeds so the UI shows a quiet "Saved" note.
  int savePulse = 0;
  String? _saveBadgeText;
  String? get saveBadgeText => _saveBadgeText;

  // --- Callbacks wired by Game ---
  ValueChanged<double>? onStart;
  VoidCallback? onPause, onResume, onRestart, onQuit, onRetry;
  ValueChanged<GameSettings>? onSettings;
  ValueChanged<bool>? onPhoto;
  VoidCallback? onLeaveLeg;

  /// The trip's own car takes the place of the one lent for scenic drives.
  VoidCallback? onTripBack;
  Future<void> Function()? onSavePicture;

  /// Moves the photo camera around, up and closer. [zoom] multiplies.
  void Function(double turn, double lift, double zoom)? onPhotoMove;
  Future<String?> Function()? onCaptureThumbnail;
  ValueChanged<SavedTrip>? onLoadTrip;
  ValueChanged<TravelPlan>? onTravel;
  ValueChanged<DriveInput>? onTouch;

  GameSettings _settings = const GameSettings();
  GameSettings get settings => _settings;

  String? _read(String key) {
    try {
      return _store.read(key);
    } catch (_) {
      _storageError = true;
      return null;
    }
  }

  void _write(String key, String value) {
    try {
      _store.write(key, value);
    } catch (_) {
      _storageError = true;
    }
  }

  void changeSettings(GameSettings value) {
    if (value.colour.stamps > journey.stamps) return;
    final old = settings.toMap();
    value.toMap().forEach((key, next) {
      if (old[key] != next) _write(key, next);
    });
    _settings = value;
    onSettings?.call(value);
    _recomputeGuidance();
    notifyListeners();
  }

  /// Write telemetry in the units of CarState and RoadPoint, then call
  /// [update] once per frame. Gear -1 is reverse and 0 is neutral.
  double speed = 0, rpm = 0, redline = 7500, speedLimit = 0, s = 0;
  double carHeading = math.pi;

  /// Where the car is while it is away from the highway, or null on it.
  ({double x, double z})? offRoad;

  /// Where the maps put the car.
  ({double x, double z})? get carPlace {
    if (offRoad case final at?) return at;
    final on = atlas?.worldAtS(s);
    return on == null ? null : (x: on.x, z: on.z);
  }

  int gear = 0;
  String place = '';

  Guidance? _guidance;
  Guidance get guidance => _guidance!;

  TripPlace? get destination => _navigator.destination;

  ArrivalNotice? _arrival;
  ArrivalNotice? get arrival => _arrival;
  int _arrivalSeq = 0;

  double? _lastDrivenS;

  /// Call once per frame during driving with moving [dt] (0 when paused/menu).
  void advanceTrip(double dt) {
    if (dt > 0 && screen == UiScreen.driving && !travelling) {
      _timePlayed += dt;
      if (_lastDrivenS != null) {
        final step = (s - _lastDrivenS!).abs();
        if (step < 180) _milesDriven += step;
      }
      _lastDrivenS = s;
    }
    _recomputeGuidance(
      detectArrivals: screen == UiScreen.driving && !travelling,
    );
    notifyListeners();
  }

  void _recomputeGuidance({bool detectArrivals = false}) {
    final res = _navigator.evaluate(
      s: s,
      carHeading: carHeading,
      activeLeg: journey.leg ?? _scenicGoal,
      trackArrivals: detectArrivals,
      metric: _settings.units == Units.metric,
    );
    _guidance = res.guidance;

    if (detectArrivals &&
        (res.enteredPlace != null || res.arrivedAtDestination)) {
      final p = res.enteredPlace ?? _navigator.destination;
      if (p != null) {
        final isDest = res.arrivedAtDestination;
        final wasVisited = _visited.contains(p.name);
        _visited.add(p.name);
        if (isDest) _navigator.destination = null;
        _arrival = ArrivalNotice(
          id: ++_arrivalSeq,
          name: p.name,
          description: p.description,
          stretchIndex: res.guidance.stretchIndex,
          placesFound: _visited.length,
          totalPlaces: _tripPlaces.length,
          isDestination: isDest,
        );
        log?.event('arrived', {'place': p.name});
        if (!wasVisited || isDest) {
          unawaited(saveTrip(capturePicture: true));
        }
      }
    }
  }

  void update() {
    _recomputeGuidance();
    notifyListeners();
  }

  RoadPlace placeAt(double metres) =>
      places.lastWhere((p) => p.s <= metres, orElse: () => places.first);

  TripPlace? tripPlaceNamed(String name) {
    final low = name.toLowerCase();
    for (final p in _tripPlaces) {
      if (p.name.toLowerCase() == low) return p;
    }
    for (final p in _tripPlaces) {
      if (p.name.toLowerCase().contains(low)) return p;
    }
    return null;
  }

  /// Set a navigation destination ("Drive there"). Works southbound & northbound.
  void navigateTo(TripPlace target, {String how = 'drive'}) {
    _navigator.destination = target;
    log?.event('destination', {'place': target.name, 'how': how});
    _recomputeGuidance();
    if (screen == UiScreen.atlas || screen == UiScreen.places) {
      if (_stack.first == UiScreen.driving || _stack.first == UiScreen.pause) {
        resume();
      } else {
        start(_saved ?? 0);
      }
      return;
    }
    notifyListeners();
  }

  void clearDestination() {
    if (_navigator.destination == null) return;
    _navigator.destination = null;
    _recomputeGuidance();
    notifyListeners();
  }

  /// Jump immediately to [target] ("Go there now").
  void jumpTo(TripPlace target, {String how = 'jump'}) {
    _leaveLeg('place');
    log?.event('destination', {'place': target.name, 'how': how});
    if (_navigator.destination?.name == target.name) {
      _navigator.destination = null;
    }
    _visited.add(target.name);
    start(target.s);
  }

  // --- Shorter days: Atlas Travel Scene ---
  TravelPlan? _travelPlan;
  TravelPlan? get travelPlan => _travelPlan;
  double _travelProgress = 0;
  double get travelProgress => _travelProgress;

  void travelByMap(TripPlace place) {
    log?.event('destination', {'place': place.name, 'how': 'map'});
    log?.event('skip', {'from': placeAt(s).name, 'to': place.name});
    _leaveLeg('place');
    _navigator.destination = null;
    _beginTravel(
      TravelPlan(
        fromS: s,
        toS: place.s,
        fromName: placeAt(s).name,
        toName: place.name,
        subtitle: place.description,
      ),
    );
  }

  /// What J, X or the plate over the map would do now: skip a quiet stretch,
  /// or go to the next scenic drive once this one is over.
  SkipOffer? get offer {
    final now = scenic.drive;
    if (now == null) return _guidance?.skipOffer;
    final next = scenic.next;
    if (!scenic.passed || next == null) return null;
    final to = scenic.drives[next];
    return SkipOffer(
      fromName: now.title,
      toPlace: TripPlace(name: to.title, s: to.start, description: to.brief),
      distanceMetres: (to.start - s).abs(),
      arriveS: to.start,
      goingSouth: to.start > s,
    );
  }

  /// Trigger "Skip to the next place" when offered.
  void skipToNextPlace() {
    final offer = this.offer;
    if (offer == null || travelling) return;
    if (scenic.next case final next? when scenic.drive != null) {
      scenic.take(s);
      return _goToDrive(next, how: 'offer');
    }
    log?.event('skip', {'from': offer.fromName, 'to': offer.toPlace.name});
    _beginTravel(
      TravelPlan(
        fromS: s,
        toS: offer.arriveS,
        fromName: offer.fromName,
        toName: offer.toPlace.name,
        subtitle: offer.toPlace.description,
      ),
    );
  }

  /// What the green sign says: the scenic drive while it lasts, otherwise the
  /// last place passed.
  String get sign => scenic.passed ? place : scenic.drive?.title ?? place;

  /// The chapter or scenic drive the car is on, whose time and weather hold.
  RoadPart? get part => journey.leg ?? scenic.drive;

  /// Where the road leads until the end of a scenic drive. A place the driver
  /// chose to drive to comes first.
  RoadPart? get _scenicGoal =>
      scenic.passed || destination != null ? null : scenic.drive;

  /// Starts a scenic drive from the list, or [all] of them from the first.
  void travelToDrive(int index, {bool all = false}) =>
      _goToDrive(index, how: 'list', all: all);

  void _goToDrive(int index, {required String how, bool? all}) {
    if (index < 0 || index >= scenic.drives.length) return;
    if (journey.leg != null) _leaveLeg();
    if (how == 'list' && scenic.drive != null) scenic.leave(s, how);
    _setTripAside();
    _navigator.destination = null;
    final drive = scenic.drives[index];
    void begin() => scenic.start(index, how: how, all: all);
    if ((drive.start - s).abs() < 1200) {
      begin();
      _start(drive.start);
      _announce(drive);
      return;
    }
    _beginTravel(
      TravelPlan(
        fromS: s,
        toS: drive.start,
        fromName: placeAt(s).name,
        toName: drive.title,
        part: drive,
        freshCar: true,
        arrive: () {
          begin();
          _arrive(drive.start);
          _announce(drive);
          _firstHelp();
        },
      ),
    );
  }

  /// Shows a drive's name and what there is to see, as an arrival does. At
  /// its end the same card says so.
  void _announce(ScenicDrive drive, {bool over = false}) {
    final metric = _settings.units == Units.metric;
    _arrival = ArrivalNotice(
      id: ++_arrivalSeq,
      name: drive.title,
      description: over
          ? 'That was the whole drive. The road goes on.'
          : drive.brief,
      scenic: over
          ? ''
          : '${formatDistance(drive.length, metric: metric)}  ·  ${drive.minutes} min',
      stretchIndex: guidance.stretchIndex,
      placesFound: _visited.length,
      totalPlaces: _tripPlaces.length,
    );
    notifyListeners();
  }

  /// Call once per frame of a scenic drive, with moving [dt].
  void scenicFrame(double dt, double at) {
    final before = scenic.index;
    final finished = scenic.tick(dt, at);
    if (scenic.drive case final drive? when scenic.index != before) {
      _announce(drive);
    }
    if (!finished) return;
    scenic.finishedAll ? showScenicEnd() : _announce(scenic.drive!, over: true);
  }

  /// After the last drive, or where the road itself ends.
  bool roadEnd = false;
  void showScenicEnd({bool roadEnd = false}) {
    this.roadEnd = roadEnd;
    onPause?.call();
    _show(UiScreen.scenicEnd);
  }

  /// The trip's progress, kept as it was while a scenic drive is on.
  ({
    Set<String> visited,
    double timePlayed,
    double milesDriven,
    String damage,
    double damageTotal,
    TripPlace? destination,
  })?
  _aside;

  /// Whether the car on the road belongs to no saved trip.
  bool get tripAside => _aside != null;

  void _setTripAside() {
    if (_aside != null) return;
    _aside = (
      visited: {..._visited},
      timePlayed: _timePlayed,
      milesDriven: _milesDriven,
      damage: _damageJson,
      damageTotal: _damageTotal,
      destination: destination,
    );
  }

  void _takeTripBack() {
    final trip = _aside;
    if (trip == null) return;
    _aside = null;
    _visited
      ..clear()
      ..addAll(trip.visited);
    _timePlayed = trip.timePlayed;
    _milesDriven = trip.milesDriven;
    updateDamageSnapshot(trip.damage, trip.damageTotal);
    _navigator.destination = trip.destination;
    onTripBack?.call();
  }

  /// The door is the one thing found on a scenic drive that a trip keeps.
  bool _saveSecret() {
    final trip = activeTrip;
    if (trip == null || trip.secret || !journey.secret) return false;
    final found = trip.copyWith(secret: true);
    if (!_saveStore.saveTrip(found)) return false;
    _trips[_activeSlot] = found;
    log?.event('save', {'slot': _activeSlot + 1, 'how': 'secret'});
    return true;
  }

  /// Join two Story chapters via the Atlas Travel Scene.
  void travelToLeg(int index) {
    if (index < 0 || index >= journey.legs.length || index > journey.next) {
      return;
    }
    if (tripAside) _leaveLeg('story');
    final leg = journey.legs[index];
    final fromS = s;
    final fromName = placeAt(fromS).name;
    final toName = placeAt(leg.start).name;
    // If already close to the chapter start, begin directly.
    if ((leg.start - fromS).abs() < 1200) {
      startLeg(index);
      return;
    }
    log?.event('skip', {'from': fromName, 'to': leg.title});
    _beginTravel(
      TravelPlan(
        fromS: fromS,
        toS: leg.start,
        fromName: fromName,
        toName: toName,
        subtitle: 'Chapter ${index + 1}  ·  ${leg.title}',
        part: leg,
        nextLegIndex: index,
        freshCar: true,
      ),
    );
  }

  void _beginTravel(TravelPlan plan) {
    _travelPlan = plan;
    _travelProgress = 0;
    travelling = true;
    if (onTravel != null) {
      if (plan.nextLegIndex != null || screen != UiScreen.driving) {
        _show(UiScreen.travel);
      }
      onTravel!.call(plan);
    } else {
      _show(UiScreen.travel);
      // Standalone/test fallback: arrive immediately when no Game host is attached.
      completeTravel();
    }
  }

  void showTravelScreen() {
    if (_travelPlan != null && screen != UiScreen.travel) {
      _show(UiScreen.travel);
    }
  }

  void updateTravelProgress(double value) {
    _travelProgress = value.clamp(0.0, 1.0);
    notifyListeners();
  }

  void completeTravel() {
    final plan = _travelPlan;
    _travelPlan = null;
    _travelProgress = 0;
    travelling = false;
    if (plan == null) return;
    if (plan.arrive case final arrive?) return arrive();
    if (plan.nextLegIndex case final legIdx?) {
      if (!journey.start(legIdx)) {
        _show(UiScreen.driving);
        return;
      }
      showLetter(journey.leg!.note);
      _arrive(plan.toS);
      return;
    }
    if (tripPlaceNamed(plan.toName)?.s == plan.toS) _visited.add(plan.toName);
    _arrive(plan.toS);
    unawaited(saveTrip(capturePicture: true));
  }

  /// Hands over the car at the far end of the map.
  void _arrive(double metres) {
    s = metres;
    _lastDrivenS = s;
    _navigator.resetPass(s);
    place = placeAt(s).name;
    _recomputeGuidance();
    _show(UiScreen.driving);
    if (onTravel == null) onStart?.call(s);
  }

  /// The car shown during the fade may still belong to the previous drive.
  bool travelling = false;

  /// Seconds left of a speed check, or null outside one. It drives by itself,
  /// so nothing it does may touch the saved trip.
  int? speedCheckLeft;
  bool speedChecking = false;
  SpeedReport? speedReport;

  void showSpeed(SpeedReport report) {
    speedReport = report;
    speedCheckLeft = null;
    onPause?.call();
    _show(UiScreen.speed);
  }

  /// Commit progress synchronously, including when the tab is closing.
  /// A late frame must never replace a newer save, import or deletion.
  Future<bool> saveTrip({
    String how = 'auto',
    bool capturePicture = false,
    bool checkpoint = false,
  }) async {
    if (travelling || speedChecking) return false;
    if (tripAside) return _saveSecret();
    final keepSaved =
        journey.leg != null ||
        (!checkpoint && screen != UiScreen.driving && screen != UiScreen.pause);
    final pos = keepSaved ? (_saved ?? s) : s.clamp(0, length).toDouble();
    final slot = _activeSlot;
    final previous = _trips[slot];
    final trip = SavedTrip(
      slot: _activeSlot,
      s: pos,
      place: placeAt(pos).name,
      timePlayed: _timePlayed,
      milesDriven: _milesDriven,
      visited: _visited,
      destination: _navigator.destination?.name,
      storyTimes: [
        for (var i = 0; i < journey.legs.length; i++) journey.best(i),
      ],
      secret: journey.secret,
      colour: _settings.colour.name,
      damage: _damageJson,
      damageTotal: _damageTotal,
      picture: previous?.s == pos ? previous?.picture : null,
      savedAt: DateTime.now(),
    );
    if (!_saveStore.saveTrip(trip)) {
      notifyListeners();
      return false;
    }
    _trips[slot] = trip;
    if (!keepSaved) _saved = pos;
    log?.event('save', {'slot': slot + 1, 'how': how});
    savePulse++;
    _saveBadgeText = 'Saved';
    notifyListeners();
    if (!keepSaved && capturePicture && onCaptureThumbnail != null) {
      try {
        final picture = await onCaptureThumbnail!();
        if (picture != null && identical(_trips[slot], trip)) {
          final illustrated = trip.copyWith(picture: picture);
          if (_saveStore.saveTrip(illustrated, mirrorLegacy: false)) {
            _trips[slot] = illustrated;
          }
          notifyListeners();
        }
      } catch (e) {
        log?.event('save_picture_failed', {'slot': slot + 1});
        debugPrint('Could not capture the save picture: $e');
      }
    }
    return true;
  }

  void checkpoint() {
    if (travelling || journey.leg != null || tripAside) return;
    unawaited(saveTrip(checkpoint: true, capturePicture: true));
  }

  void _restoreProgress(SavedTrip trip) {
    _saved = trip.s;
    _visited
      ..clear()
      ..addAll(trip.visited);
    _timePlayed = trip.timePlayed;
    _milesDriven = trip.milesDriven;
    _damageJson = trip.damage;
    _damageTotal = trip.damageTotal;
    _navigator.destination = trip.destination == null
        ? null
        : tripPlaceNamed(trip.destination!);
    journey = Journey(
      route: route,
      times: trip.storyTimes,
      secret: trip.secret,
    );
  }

  /// Load a saved trip slot and begin driving there.
  void loadTrip(int slot) {
    if (slot < 0 || slot >= TripSaveStore.slotCount) return;
    final trip = _trips[slot];
    if (trip == null) return;
    _leaveLeg('trip');
    _activeSlot = slot;
    _saveStore.setActiveSlot(slot);
    _restoreProgress(trip);
    _wireJourneyCallbacks();
    final colour = CarColour.values.firstWhere(
      (c) => c.name == trip.colour && c.stamps <= journey.stamps,
      orElse: () => CarColour.red,
    );
    if (_settings.colour != colour) {
      _settings = _settings.copyWith(colour: colour);
      onSettings?.call(_settings);
    }
    log?.event('load', {'slot': slot + 1, 'place': trip.place});
    onLoadTrip?.call(trip);
    start(trip.s);
  }

  /// Begin a brand-new trip in [slot] (defaults to first empty slot or active slot).
  void startNewTrip(int slot, {double at = 0}) {
    if (slot < 0 || slot >= TripSaveStore.slotCount) return;
    if (_trips[slot] != null) return;
    _leaveLeg('trip');
    final trip = SavedTrip(
      slot: slot,
      s: at,
      place: placeAt(at).name,
      visited: {placeAt(at).name},
      colour: _settings.colour.stamps > 0
          ? CarColour.red.name
          : _settings.colour.name,
    );
    if (!_saveStore.saveTrip(trip)) {
      notifyListeners();
      return;
    }
    _activeSlot = slot;
    _restoreProgress(trip);
    _wireJourneyCallbacks();
    if (_settings.colour.stamps > 0) {
      _settings = _settings.copyWith(colour: CarColour.red);
      onSettings?.call(_settings);
    }
    _trips[slot] = trip;
    log?.event('save', {'slot': slot + 1, 'how': 'new'});
    onLoadTrip?.call(trip);
    start(at);
  }

  bool deleteTrip(int slot) {
    if (!_saveStore.deleteSlot(slot)) {
      notifyListeners();
      return false;
    }
    _trips[slot] = null;
    log?.event('delete_trip', {'slot': slot + 1});
    if (_activeSlot == slot) {
      final other = TripSaveStore.mostRecentSlot(_trips);
      _activeSlot = other ?? 0;
      // A paused car can no longer resume into another trip's slot.
      if (_stack.first == UiScreen.pause || _stack.first == UiScreen.driving) {
        quit();
      }
      final next =
          activeTrip ??
          SavedTrip(slot: _activeSlot, s: 0, place: places.first.name);
      _restoreProgress(next);
      _wireJourneyCallbacks();
      if (other == null) _saved = null;
      onLoadTrip?.call(next);
      _recomputeGuidance();
    }
    notifyListeners();
    return true;
  }

  String exportTripJson(int slot) {
    final trip = _trips[slot];
    if (trip == null) throw StateError('No saved trip in slot ${slot + 1}');
    return TripSaveStore.exportTrip(trip);
  }

  SavedTrip importTripJson(String jsonText, {int? targetSlot}) {
    final empty = _trips.indexOf(null);
    final slot = targetSlot ?? empty;
    if (slot < 0 || slot >= _trips.length) {
      throw const FormatException('Free a slot before importing a trip.');
    }
    final trip = _saveStore.importTrip(jsonText, targetSlot: slot);
    if (!_saveStore.saveTrip(trip, mirrorLegacy: slot == _activeSlot)) {
      notifyListeners();
      throw const FormatException('Could not save the imported trip.');
    }
    _trips[slot] = trip;
    if (slot == _activeSlot) {
      // The car on a scenic drive cannot resume into a trip, as in deleteTrip.
      if (tripAside) quit();
      _restoreProgress(trip);
      _wireJourneyCallbacks();
      onLoadTrip?.call(trip);
      _recomputeGuidance();
    }
    log?.event('save', {'slot': slot + 1, 'how': 'import'});
    notifyListeners();
    return trip;
  }

  bool _touch = false;
  bool get touch => _touch;
  void useTouch(bool value) {
    if (value == _touch) return;
    _touch = value;
    notifyListeners();
  }

  final _stack = [UiScreen.start];
  UiScreen get screen => _stack.last;

  /// How many screens are open on top of each other.
  int get depth => _stack.length;

  /// The last thing used on the game: keys, mouse, touch or pad.
  String input = '';

  /// Whether the driver holds a gamepad, so that hints name its buttons.
  bool usingPad = false;

  /// Takes a gamepad's buttons on every screen but the road.
  ValueChanged<PadKey>? onPad;

  /// Told the name of the control that is selected, for tests in a browser.
  ValueChanged<String>? onSelected;
  bool get firstDrive =>
      screen == UiScreen.controls &&
      _stack.first == UiScreen.driving &&
      _stack.length == 2;
  double? progress;
  String? failure;

  void _show(UiScreen next) {
    final wasAtlas = _stack.last == UiScreen.atlas;
    _stack
      ..clear()
      ..add(next);
    if (wasAtlas && next != UiScreen.atlas) log?.event('map', {'open': false});
    if (!wasAtlas && next == UiScreen.atlas) log?.event('map', {'open': true});
    notifyListeners();
  }

  void open(UiScreen panel) {
    assert(
      const {
        UiScreen.journey,
        UiScreen.scenic,
        UiScreen.places,
        UiScreen.atlas,
        UiScreen.trips,
        UiScreen.settings,
        UiScreen.credits,
        UiScreen.controls,
        UiScreen.photo,
      }.contains(panel),
    );
    if (panel == UiScreen.scenic) {
      log?.event('scenic_list', {
        'from': screen.name,
        'done': scenic.done.length,
      });
    }
    final wasDriving = screen == UiScreen.driving;
    _stack.add(panel);
    if (panel == UiScreen.photo) onPhoto?.call(true);
    if (panel == UiScreen.atlas) {
      if (wasDriving) onPause?.call();
      log?.event('map', {'open': true});
    }
    notifyListeners();
  }

  /// Toggle full-screen atlas with M while driving (or close if already open).
  void toggleAtlas() {
    if (screen == UiScreen.atlas) {
      back();
    } else if (screen == UiScreen.driving ||
        screen == UiScreen.pause ||
        screen == UiScreen.start) {
      open(UiScreen.atlas);
    }
  }

  void back() {
    if (screen == UiScreen.result) return keepDriving();
    if (screen == UiScreen.scenicEnd) return roadEnd ? quit() : resume();
    if (screen == UiScreen.wrecked) return restart();
    if (screen == UiScreen.driving) return pause();
    if (screen == UiScreen.pause) return resume();
    if (screen == UiScreen.travel || screen == UiScreen.speed) return;
    if (firstDrive) {
      _seenHelp = true;
      _write('controls', 'seen');
      return resume();
    }
    if (_stack.length == 1) return;
    final popped = _stack.removeLast();
    if (popped == UiScreen.photo) onPhoto?.call(false);
    if (popped == UiScreen.atlas) {
      log?.event('map', {'open': false});
      if (_stack.last == UiScreen.driving) onResume?.call();
    }
    notifyListeners();
  }

  /// The latest note from Mrs Hudson, and how many there have been.
  (int, String)? letter;
  void showLetter(String text) {
    letter = ((letter?.$1 ?? 0) + 1, text);
    notifyListeners();
  }

  void startLeg(int index) {
    if (tripAside) _leaveLeg('story');
    if (!journey.start(index)) return;
    showLetter(journey.leg!.note);
    _start(journey.leg!.start);
  }

  void showResult() {
    if (screen == UiScreen.photo) onPhoto?.call(false);
    onPause?.call();
    _show(UiScreen.result);
  }

  /// The car went under water, rather than into something hard.
  bool drowned = false;

  /// The car is beyond driving, outside a chapter.
  void showWreck({bool drowned = false}) {
    this.drowned = drowned;
    onPause?.call();
    _show(UiScreen.wrecked);
  }

  /// Ends the chapter or the scenic drive, and gives back the driver's own
  /// time and weather. [how] says where a scenic drive was left for.
  void _leaveLeg([String how = 'menu']) {
    if (journey.leg == null && !tripAside) return;
    journey.leave();
    if (tripAside) {
      scenic.leave(s, how);
      _takeTripBack();
    }
    onLeaveLeg?.call();
  }

  void keepDriving() {
    _leaveLeg();
    resume();
  }

  void start(double metres) {
    _leaveLeg();
    _start(metres);
  }

  void _start(double metres) {
    s = metres;
    _lastDrivenS = s;
    _navigator.resetPass(s);
    place = placeAt(s).name;
    _visited.add(place);
    _recomputeGuidance();
    _show(UiScreen.driving);
    onStart?.call(s);
    _firstHelp();
  }

  void _firstHelp() {
    if (!_seenHelp && !speedChecking && screen == UiScreen.driving) {
      onPause?.call();
      open(UiScreen.controls);
    }
  }

  void pause() {
    if (screen != UiScreen.driving) return;
    checkpoint();
    _show(UiScreen.pause);
    onPause?.call();
  }

  void resume() {
    _show(UiScreen.driving);
    onResume?.call();
  }

  void restart() {
    if (journey.leg != null) return startLeg(journey.index);
    _show(UiScreen.driving);
    onRestart?.call();
  }

  void quit() {
    _leaveLeg();
    _show(UiScreen.start);
    onQuit?.call();
  }

  FilmFrame film = (
    black: 1,
    line: 0,
    title: 0,
    age: 0,
    waiting: true,
    canSkip: false,
  );
  VoidCallback? onAnyKey;
  void pressAnyKey() => onAnyKey?.call();
  void opening() => _show(UiScreen.opening);
  void showFilm(FilmFrame next) {
    film = next;
    notifyListeners();
  }

  void loading([double? fraction]) {
    progress = fraction;
    _show(UiScreen.loading);
  }

  void ready() => _show(UiScreen.start);

  /// With no message, show recovery steps for unavailable 3D graphics.
  void fail([String? message]) {
    failure = message;
    _show(UiScreen.failure);
  }
}
