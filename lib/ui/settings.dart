import '../core/contracts.dart';
import 'store.dart';

enum DamageMode { full, looksOnly, off }

enum Units { mph, metric }

/// Same order as PlayerCarView.setPaint.
enum CarColour {
  red('Red', 0),
  blue('Blue', 0),
  pearl('Pearl', 3),
  graphite('Graphite', 6),
  green('Green', 10);

  const CarColour(this.label, this.stamps);
  final String label;
  final int stamps;
}

enum PictureQuality { auto, high, medium, low, lowest }

enum TimeOfDayMode {
  passing(null),
  morning(8),
  noon(12),
  afternoon(16.5),
  sunset(18.5),
  night(22);

  const TimeOfDayMode(this.hour);
  final double? hour;
}

class GameSettings {
  const GameSettings({
    this.units = Units.mph,
    this.sensitivity = .5,
    this.automatic = true,
    this.damage = DamageMode.full,
    this.abs = true,
    this.stabilityControl = true,
    this.steeringHelp = true,
    this.colour = CarColour.red,
    this.cameraDistance = 6,
    this.fieldOfView = 65,
    this.traffic = .5,
    this.time = TimeOfDayMode.passing,
    this.weather = Weather.clear,
    this.quality = PictureQuality.auto,
    this.volume = .7,
    this.openingFilm = true,
  });

  final Units units;
  final DamageMode damage;
  final CarColour colour;
  final double sensitivity, cameraDistance, fieldOfView, traffic, volume;
  final bool automatic, abs, stabilityControl, openingFilm;

  /// Holds the car to the road's bends while the driver is not steering.
  final bool steeringHelp;
  final TimeOfDayMode time;
  final Weather weather;
  final PictureQuality quality;

  factory GameSettings.read(Store store) {
    const defaults = GameSettings();
    T option<T extends Enum>(String key, T fallback, List<T> values) {
      final name = store.read(key);
      return values.firstWhere((e) => e.name == name, orElse: () => fallback);
    }

    double number(
      String key,
      double fallback, [
      double min = 0,
      double max = 1,
    ]) {
      final value = double.tryParse(store.read(key) ?? '');
      return value != null && value >= min && value <= max ? value : fallback;
    }

    bool flag(String key, bool fallback) =>
        bool.tryParse(store.read(key) ?? '') ?? fallback;

    return GameSettings(
      units: option('units', defaults.units, Units.values),
      sensitivity: number('sensitivity', defaults.sensitivity),
      automatic: flag('automatic', defaults.automatic),
      damage: option('damage', defaults.damage, DamageMode.values),
      abs: flag('abs', defaults.abs),
      stabilityControl: flag('stabilityControl', defaults.stabilityControl),
      steeringHelp: flag('steeringHelp', defaults.steeringHelp),
      colour: option('colour', defaults.colour, CarColour.values),
      cameraDistance: number('cameraDistance', defaults.cameraDistance, 2, 12),
      fieldOfView: number('fieldOfView', defaults.fieldOfView, 40, 100),
      traffic: number('traffic', defaults.traffic),
      time: option('time', defaults.time, TimeOfDayMode.values),
      weather: option('weather', defaults.weather, Weather.values),
      quality: option('quality', defaults.quality, PictureQuality.values),
      volume: number('volume', defaults.volume),
      openingFilm: flag('openingFilm', defaults.openingFilm),
    );
  }

  Map<String, String> toMap() => {
    'units': units.name,
    'sensitivity': '$sensitivity',
    'steeringHelp': '$steeringHelp',
    'automatic': '$automatic',
    'abs': '$abs',
    'stabilityControl': '$stabilityControl',
    'damage': damage.name,
    'colour': colour.name,
    'cameraDistance': '$cameraDistance',
    'fieldOfView': '$fieldOfView',
    'traffic': '$traffic',
    'time': time.name,
    'weather': weather.name,
    'quality': quality.name,
    'volume': '$volume',
    'openingFilm': '$openingFilm',
  };

  GameSettings copyWith({
    Units? units,
    double? sensitivity,
    bool? automatic,
    DamageMode? damage,
    bool? abs,
    bool? stabilityControl,
    bool? steeringHelp,
    CarColour? colour,
    double? cameraDistance,
    double? fieldOfView,
    double? traffic,
    TimeOfDayMode? time,
    Weather? weather,
    PictureQuality? quality,
    double? volume,
    bool? openingFilm,
  }) => GameSettings(
    units: units ?? this.units,
    sensitivity: sensitivity ?? this.sensitivity,
    automatic: automatic ?? this.automatic,
    damage: damage ?? this.damage,
    abs: abs ?? this.abs,
    stabilityControl: stabilityControl ?? this.stabilityControl,
    steeringHelp: steeringHelp ?? this.steeringHelp,
    colour: colour ?? this.colour,
    cameraDistance: cameraDistance ?? this.cameraDistance,
    fieldOfView: fieldOfView ?? this.fieldOfView,
    traffic: traffic ?? this.traffic,
    time: time ?? this.time,
    weather: weather ?? this.weather,
    quality: quality ?? this.quality,
    volume: volume ?? this.volume,
    openingFilm: openingFilm ?? this.openingFilm,
  );
}
