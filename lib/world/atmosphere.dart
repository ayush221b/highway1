import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import 'forest_air.dart';
import 'regions.dart';

const _rad = math.pi / 180;
const _noon = 13.07;

/// Direction from Bixby to the sun, in the game's east/up/south axes.
/// Late May, declination +21.1°, 121.9° W. Solar noon in PDT includes
/// 7.6 minutes west of the standard meridian and the equation of time.
V3 sunPosition(double hour) {
  const latitude = 36.4 * _rad;
  const declination = 21.1 * _rad;
  final h = (hour - _noon) * 15 * _rad;
  final equator = math.cos(declination) * math.cos(h);
  final polar = math.sin(declination);
  return V3(
    -math.cos(declination) * math.sin(h),
    math.cos(latitude) * equator + math.sin(latitude) * polar,
    math.sin(latitude) * equator - math.cos(latitude) * polar,
  );
}

double _smooth(double low, double high, double x) {
  final u = ((x - low) / (high - low)).clamp(0.0, 1.0);
  return u * u * (3 - 2 * u);
}

double _ease(double a, double b, double dt, double seconds) =>
    b + (a - b) * math.exp(-dt / seconds);

/// Time and weather integration without renderer state. The caller owns
/// the clock and any minimum standing water already on this stretch of road.
class SkyState {
  SkyState(Conditions c)
    : hour = c.hour % 24,
      rain = c.weather == Weather.rain ? 1 : 0,
      marine = c.weather == Weather.marineLayer ? 1 : 0,
      cloud = c.weather == Weather.highCloud ? 1 : 0,
      visibility = math.max(1, c.visibility),
      wetness = c.wetness.clamp(0.0, 1.0) {
    exposure = _targetExposure;
  }

  double hour, rain, marine, cloud, visibility, wetness;
  late double exposure;
  V3 get sun => sunPosition(hour);
  double get elevation => math.asin(sun.y) / _rad;
  double get night => 1 - _smooth(-8, 4, elevation);
  double get _targetExposure => .94 + night * .88 + cloud * .1 + rain * .14;

  void update(double dt, Conditions c) {
    if (dt <= 0) return;
    final delta = (c.hour - hour + 12) % 24 - 12;
    hour = (_ease(hour, hour + delta, dt, .16)) % 24;
    double fade(double value, Weather w) =>
        _ease(value, c.weather == w ? 1 : 0, dt, 2);
    cloud = fade(cloud, Weather.highCloud);
    rain = fade(rain, Weather.rain);
    marine = fade(marine, Weather.marineLayer);
    visibility = _ease(visibility, math.max(1, c.visibility), dt, 1.5);
    final target = c.weather == Weather.rain ? 1.0 : c.wetness.clamp(0.0, 1.0);
    wetness += (target - wetness).clamp(-dt / 180, dt / 60);
    final targetExposure = _targetExposure;
    exposure = _ease(
      exposure,
      targetExposure,
      dt,
      targetExposure > exposure ? .8 : .32,
    );
  }
}

enum _Photo {
  moon(-13.8),
  dusk(0),
  dawn(0),
  early(0),
  morning(20.13),
  noon(40.87),
  afternoon(47.9),
  gold(6.06),
  sunset(.97),
  overcast(0),
  mist(0);

  const _Photo(this.height);
  final double height;

  // Fit the photographed corona to the solar altitude in tangent space.
  // Diffuse clouds and the very low horizon stay in their original shape.
  double slope(double altitude) {
    if (height == 0) return 1;
    final target = (height < 0 ? -altitude : altitude).clamp(.8, 80.0);
    return (math.tan(height.abs() * _rad) / math.tan(target * _rad)).clamp(
      .22,
      3.0,
    );
  }
}

typedef _Pair = (_Photo, _Photo, double);

_Pair _photos(SkyState state, Weather weather, double bank) {
  if (weather == Weather.rain || weather == Weather.highCloud) {
    return (_Photo.overcast, _Photo.overcast, 0);
  }
  const keys = [
    (0.0, _Photo.moon),
    (4.55, _Photo.moon),
    (5.27, _Photo.dusk),
    (5.88, _Photo.dawn),
    (6.55, _Photo.early),
    (7.95, _Photo.morning),
    (11.6, _Photo.noon),
    (13.8, _Photo.noon),
    (16.15, _Photo.afternoon),
    (17.55, _Photo.afternoon),
    (19.5, _Photo.gold),
    (20.18, _Photo.sunset),
    (20.86, _Photo.dusk),
    (21.6, _Photo.moon),
    (24.0, _Photo.moon),
  ];
  var i = 1;
  while (keys[i].$1 < state.hour) {
    i++;
  }
  final (start, a) = keys[i - 1];
  final (end, b) = keys[i];
  final f = _smooth(start, end, state.hour);
  if (weather == Weather.marineLayer && bank > 0) {
    return (f < .5 ? a : b, _Photo.mist, bank);
  }
  return (a, b, a == b ? 0 : f);
}

/// Change a texture only at zero contribution, including when the weather
/// interrupts a time-of-day blend. Go via the shared endpoint if possible.
class _Blend {
  _Blend(_Pair pair) : a = pair.$1, b = pair.$2, weight = pair.$3;
  _Photo a, b;
  double weight;

  void follow(_Pair pair, double dt) {
    final (first, second, fraction) = pair;
    if ((a == first && b == second) || (b == first && a == second)) {
      weight = _ease(weight, a == first ? fraction : 1 - fraction, dt, .16);
      return;
    }
    bool wanted(_Photo p) => p == first || p == second;
    final keepB = wanted(a) == wanted(b) ? weight > .5 : wanted(b);
    final speed = wanted(a) || wanted(b) ? .65 : 1.25;
    weight = (weight + (keepB ? dt : -dt) * speed).clamp(0.0, 1.0);
    if (weight != 0 && weight != 1) return;
    final keep = weight == 0 ? a : b;
    if (wanted(keep)) {
      a = first;
      b = second;
      weight = keep == a ? 0 : 1;
    } else {
      a = keep;
      b = fraction < .5 ? first : second;
      weight = 0;
    }
  }
}

const _dir = 'assets/world/sky';

/// Attach [node] once to the scene for depth-tested rain. [load] prepares
/// every pair before driving begins. No asset reads or awaits in [update].
class Atmosphere {
  Atmosphere(this.scene);
  final Scene scene;
  final Node node = Node(name: 'Rain')
    ..shadowCastingMode = ShadowCastingMode.off
    ..frustumCulled = false;
  bool rich = true;

  /// Shade between things and mist among the trunks, in the redwoods at High.
  ForestAir? air;

  /// How much of a forest by day this is at High, 0 to 1. Light under the
  /// crowns is dim, warm from the brown floor, and bright where sun gets in.
  double get forest => _deep * _regRedwood;

  /// Whether groves are drawn deep; `PictureStep.groves`.
  bool groves = true;

  /// Draws the air once behind a loading cover, so that its shaders are ready
  /// before the first trees.
  bool warming = false;

  /// Whether the light of two skies is mixed. It costs every lit pixel about
  /// a fifth more, and only shows while one turns into the other.
  bool mixed = true;

  /// How far shadows reach, metres; the width of their picture, pixels; and
  /// how many pictures there are, near ones sharper.
  double shadowReach = 245;
  int shadowSize = 1280, shadowSteps = 2;

  /// Optional local water classification for the coastal fetch estimate.
  /// Whether the sea is at a place.
  bool Function(double x, double z)? surfaceAt;

  /// For the world viewer's manual lighting study.
  double? bearingOverride;

  /// The share of the sky that reaches the car, less than 1 in a tunnel, and
  /// how strongly the lamps there are thrown back by the walls and the road.
  double shade = 1, thrown = 0;
  static final _lamplit = vm.Vector3(1, .89, .71);

  late SkyState _state;
  double get night => _state.night;
  double get sunHeight => _state.sun.y;
  double get wetness => _state.wetness;

  /// Used by the viewer to time the frames that rebind a sky texture.
  int get photoPair => _photoPair;
  int _photoPair = -1;
  bool _nearer = true;
  final _maps = <_Photo, EnvironmentMap>{};
  final _images = <_Photo, Texture2D>{};
  late final PreprocessedSky _sky;
  late final FmatMaterial _rain;
  late final EnvironmentSettings _base, _other;
  late final EnvironmentVolume _volume;
  late _Blend _blend;
  // Diffuse ground bounce is warmer than the HDR sky. Fold it into the
  // diffuse harmonics so reflections still pick up the blue sky.
  final _bounce = HemisphereLight(
    skyColor: vm.Vector3(.115, .095, .057),
    groundColor: vm.Vector3(.19, .161, .119),
  );
  final _light = DirectionalLight(
    castsShadow: true,
    cacheStaticShadows: false,
    // Front faces shadowed themselves on roads and hills, producing a
    // hatch even with fixed PCF. Record the far side of each caster and
    // interpolate coverage at its silhouette instead.
    shadowCasterFaces: ShadowCasterFaces.back,
    shadowFilter: DirectionalShadowFilter.bilinearPcf,
    // Thin and two-sided surfaces can still sample their own depth.
    // Bias in metres, independent of the screen scale or AA pass.
    shadowDepthBias: .075,
    shadowNormalBias: .045,
    firstCascadeFarBound: 35,
    shadowMaxDistance: 245,
    shadowFadeRange: 58,
    shadowCascadeCount: 2,
    shadowMapResolution: 1280,
    cloudShadowScale: .003,
    cloudShadowSharpness: .45,
  );
  double _time = 0, _coast = 1, _quality = 1, _deep = 1, _exposureBias = 0;
  V3? _lastEye, _shoreSample;
  bool _regSettled = false;
  double _regFogBank = 0, _regHaze = 0, _regRedwood = 0;
  double _regWarmth = 0, _regCool = 0;
  double _regFogR = 1, _regFogG = 1, _regFogB = 1;
  double _regSunR = 1, _regSunG = 1, _regSunB = 1;
  double _regExposure = 0;

  Future<void> load(Conditions c) async {
    _state = SkyState(c);
    _quality = rich ? 1 : 0;
    _deep = groves ? 1 : 0;
    _sky = await loadFmatSky('$_dir/coast.fmat');
    _rain = await loadFmatMaterial('$_dir/streaks.fmat');
    node.mesh = Mesh(_drops(), _rain);
    await Future.wait(
      _Photo.values.map((p) async {
        _images[p] = await Texture2D.fromAsset(
          '$_dir/${p.name}.png',
          content: TextureContent.data,
          sampling: const TextureSampling(mipmaps: false),
        );
        _maps[p] = await EnvironmentMap.fromEquirectImageAsset(
          assetPath: '$_dir/${p.name}.hdr',
        );
      }),
    );
    final skybox = Skybox(_sky);
    EnvironmentSettings look() => EnvironmentSettings(
      skybox: skybox,
      toneMapping: ToneMappingMode.aces,
      colorGradingEnabled: true,
      contrast: 1.045,
      bloomThreshold: 1.12,
      fogEnabled: true,
    );
    scene.addRenderPass(air = await ForestAir.load());
    _base = look();
    _other = look();
    _volume = EnvironmentVolume(settings: _other);
    scene.baseEnvironment = _base;
    scene.environmentVolumes.add(_volume);
    scene.directionalLight = _light;
    scene.hemisphereLight = _bounce;
    _blend = _Blend(_photos(_state, c.weather, 1));
    update(0, c, V3.zero, V3.zero, c.hour);
    _lastEye = null;
    _base.applyTo(scene);
  }

  /// A film camera's lens: metres to what is sharp, the f-number (0 for none),
  /// how much grain and dark corners to add (0..1), and optional exposure bias.
  void lens(double focus, double stop, double film, {double exposure = 0}) {
    _exposureBias = exposure;
    for (final s in [_base, _other]) {
      s
        ..depthOfFieldEnabled = stop > 0
        ..depthOfFieldFocusDistance = math.max(.3, focus)
        ..depthOfFieldFStop = stop > 0 ? stop : 2.8
        ..vignetteEnabled = film > 0
        ..vignetteIntensity = .34 * film
        ..filmGrainEnabled = film > 0
        ..filmGrainIntensity = .028 * film;
    }
  }

  /// Jumps straight to the asked-for time and weather, while nobody is looking.
  void settle(Conditions c) {
    _state = SkyState(c);
    _shoreSample = null;
    _coast = 1;
    _regSettled = false;
    _blend = _Blend(_photos(_state, c.weather, 1));
  }

  /// [latitudeHour] is the local hour angle clock in hours for the stars.
  /// Pass c.hour for a single clock. The solar clock always follows c.hour.
  void update(double dt, Conditions c, V3 eye, V3 origin, double latitudeHour) {
    _time += dt;
    _state.update(dt, c);
    _quality = _ease(_quality, rich ? 1 : 0, dt, .18);
    _deep = _ease(_deep, groves ? 1 : 0, dt, .18);
    final s = _state;
    final sun = s.sun, h = s.elevation;
    final turn = bearingOverride == null
        ? math.atan2(sun.z, sun.x)
        : (bearingOverride! - 90) * _rad;
    final bank = _coastalBank(dt, eye);
    // Regional coastal air: northern marine haze, Golden Gate / Sunset morning
    // fog banks, Big Sur redwood canopy shade, and southern golden clarity.
    if (eye != V3.zero) {
      final air = RegionalAir.sample(eye.x, eye.z, eye.y, s.hour);
      if (!_regSettled || dt <= 0) {
        _regSettled = true;
        _regFogBank = air.fogBank;
        _regHaze = air.hazeDensity;
        _regRedwood = air.redwoodShade;
        _regWarmth = air.warmth;
        _regCool = air.coolMarine;
        _regFogR = air.fogTintR;
        _regFogG = air.fogTintG;
        _regFogB = air.fogTintB;
        _regSunR = air.sunTintR;
        _regSunG = air.sunTintG;
        _regSunB = air.sunTintB;
        _regExposure = air.exposureBoost;
      } else {
        _regFogBank = _ease(_regFogBank, air.fogBank, dt, 1.8);
        _regHaze = _ease(_regHaze, air.hazeDensity, dt, 1.8);
        _regRedwood = _ease(_regRedwood, air.redwoodShade, dt, 1.4);
        _regWarmth = _ease(_regWarmth, air.warmth, dt, 2.0);
        _regCool = _ease(_regCool, air.coolMarine, dt, 2.0);
        _regFogR = _ease(_regFogR, air.fogTintR, dt, 1.8);
        _regFogG = _ease(_regFogG, air.fogTintG, dt, 1.8);
        _regFogB = _ease(_regFogB, air.fogTintB, dt, 1.8);
        _regSunR = _ease(_regSunR, air.sunTintR, dt, 1.8);
        _regSunG = _ease(_regSunG, air.sunTintG, dt, 1.8);
        _regSunB = _ease(_regSunB, air.sunTintB, dt, 1.8);
        _regExposure = _ease(_regExposure, air.exposureBoost, dt, 1.4);
      }
    }
    final mist = (s.marine * bank + _regFogBank * 0.65).clamp(0.0, 1.0);
    final cover = (s.cloud * .76 + mist * .97 + s.rain * .99).clamp(0.0, 1.0);
    final daylight =
        .026 + .32 * _smooth(-12, 1, h) + .654 * _smooth(-4, 19, h);
    final warm = 1 - _smooth(1, 31, h);
    final sunset = warm * _smooth(-10, -1, h) * (1 - cover);
    final skyLevel =
        daylight * (1 + .22 * s.cloud - .51 * s.rain + .3 * mist) +
        .027 * s.night * (s.cloud + s.rain);
    // Retain skylight on the east side of shaded cuts and on dark nights.
    final lightLevel =
        (daylight + .11 * s.night + .19 * warm * (1 - s.night)) *
        (1 + .82 * s.cloud - .08 * s.rain + .76 * mist) *
        (1.0 - 0.08 * _regRedwood) *
        (1 - .54 * forest);
    final fog =
        vm.Vector3(
          (.31 + .48 * sunset + .30 * mist) * _regFogR,
          (.535 - .07 * sunset + .135 * mist) * _regFogG,
          (.84 - .59 * sunset - .13 * mist) * _regFogB,
        ) *
        (skyLevel * (1 - .54 * s.rain - .39 * s.cloud - .17 * mist));
    final night = s.night;
    // Shift hemisphere ground/sky bounce by region: filtered emerald under
    // Big Sur redwoods, golden warmth in San Simeon, crisp marine north.
    _bounce
      ..skyColor.setValues(
        (.115 + .018 * _regWarmth - .042 * _regRedwood - .010 * _regCool),
        (.095 + .008 * _regWarmth + .055 * _regRedwood),
        (.057 - .010 * _regWarmth + .012 * _regRedwood + .016 * _regCool),
      )
      ..groundColor.setValues(
        (.190 + .035 * _regWarmth - .085 * _regRedwood - .015 * _regCool),
        (.161 + .015 * _regWarmth - .005 * _regRedwood),
        (.119 - .025 * _regWarmth - .042 * _regRedwood + .012 * _regCool),
      );
    // Under the crowns little sky is left. What light there is has come through
    // needles and off the brown floor.
    final under = forest;
    _bounce
      ..skyColor.setFrom(
        _bounce.skyColor * (1 - under) + vm.Vector3(.160, .157, .083) * under,
      )
      ..groundColor.setFrom(
        _bounce.groundColor * (1 - under) +
            vm.Vector3(.173, .131, .080) * under,
      );
    final open = lightLevel * (1 - .54 * night) * shade;
    _bounce
      ..skyColor.scale(open)
      ..groundColor.scale(open);
    // Walls and road, warm from the lamps, from all sides and least from above.
    _bounce
      ..skyColor.add(_lamplit * (.10 * thrown))
      ..groundColor.add(_lamplit * (.15 * thrown));
    final bloom = (.095 * sunset + .07 * night) * _quality;
    fog.x *= 1 - night * .52;
    fog.y *= 1 - night * .29;
    _blend.follow(_photos(s, c.weather, bank), dt);
    // A zero weight or two identical maps select a different material
    // variant. Keep the blend path warm even during a long hold at night.
    // One part per million is well below a step in the half-float buffer.
    final a = _blend.a;
    final b = a != _blend.b
        ? _blend.b
        : a == _Photo.dusk
        ? _Photo.moon
        : _Photo.dusk;
    final weight = a == _blend.b ? .000001 : math.max(.000001, _blend.weight);
    if (_photoPair != a.index * _Photo.values.length + b.index) {
      _photoPair = a.index * _Photo.values.length + b.index;
      _other.environment = _maps[b];
      _sky.parameters
        ..setTextureSource('first_photo', _images[a]!)
        ..setTextureSource('second_photo', _images[b]!);
    }
    // Without mixing, the nearer sky lights everything. The sky itself still
    // fades, so all that jumps is a shade in the shadows.
    if (!mixed) {
      _nearer = weight < (_nearer ? .55 : .45);
    } else {
      _nearer = true;
    }
    _base.environment = _maps[_nearer ? a : b];
    _volume.weight = mixed ? weight : 0;
    // The engine switches transforms and flags discretely at the midpoint.
    // Give both snapshots the same continuous values, including the rotation.
    final fogBankWeight = _regFogBank * (1 - night);
    final southClear = 1.0 - 0.36 * _regWarmth;
    for (final env in [_base, _other]) {
      env
        ..environmentIntensity = lightLevel * (.82 + .18 * night) * shade
        ..exposure = math.max(
          .2,
          s.exposure + _exposureBias + _regExposure * (1 - night),
        )
        ..saturation =
            .925 +
            .05 * sunset +
            .045 * _regWarmth -
            .12 * s.rain -
            .08 * mist +
            .05 * _regRedwood -
            .06 * forest
        ..bloomEnabled = bloom > .001
        ..bloomIntensity = bloom
        ..fogColor = fog
        ..fogDensity =
            math.ln2 / s.visibility +
            .00008 * (1 - night) * southClear +
            .000085 * s.cloud +
            .00063 * s.rain +
            .0065 * s.marine * _coast +
            _regHaze * (1 - night * 0.7)
        ..fogHeight = (fogBankWeight > s.marine ? 92.0 : 35.0) - origin.y
        ..fogHeightFalloff = math.max(.015 * s.marine, .020 * fogBankWeight)
        ..fogSunInScatter =
            (.085 + .35 * sunset + .26 * _regRedwood + .10 * _regWarmth) *
            (1 - cover * 0.7);
      env.environmentTransform.setRotationY(turn);
    }
    final direct = _smooth(-1.5, 4, h);
    final moon = 1 - _smooth(-10, -3, h);
    final colour = vm.Vector3(
      _regSunR,
      (.95 - .44 * warm) * _regSunG * (1 - .07 * forest),
      (.87 - .66 * warm) * _regSunB * (1 - .24 * forest),
    );
    final up = h * _rad, horizontal = math.cos(up);
    final angle = turn - latitudeHour * 15 * _rad;
    final horizonHaze =
        (mist + .88 * s.rain + .78 * s.cloud + .14 * _regCool * (1 - night))
            .clamp(0.0, 1.0);
    _sky.parameters
      ..setVec4('photos', vm.Vector4(a.slope(h), b.slope(h), weight, skyLevel))
      ..setVec4(
        'disc',
        vm.Vector4(
          horizontal,
          sun.y,
          _smooth(-.85, .25, h) * (1 - cover) * (1 - cover) * (1 + 1.2 * warm),
          moon * (1 - cover),
        ),
      )
      ..setVec4('colour', vm.Vector4(colour.x, colour.y, colour.z, 1))
      ..setVec4(
        'atmosphere',
        vm.Vector4(night, s.rain, math.cos(angle), math.sin(angle)),
      )
      ..setVec4('horizon', vm.Vector4(fog.x, fog.y, fog.z, horizonHaze));
    // Hand off during civil twilight, with both sources at zero.
    final sign = h < -2 ? 1.0 : -1.0;
    final redwoodFilter = 1.0 - 0.24 * _regRedwood;
    // In rain and thick fog the sun is one percent of itself: its shadows
    // cannot be seen, but were still drawn and looked up in every pixel.
    final strength = (direct * .96 + moon * .35) * (1 - cover);
    _light
      ..direction.setValues(
        sign * horizontal * math.cos(turn),
        sign * sun.y,
        sign * horizontal * math.sin(turn),
      )
      ..color = sign > 0 ? vm.Vector3(.61, .73, 1) : colour
      ..intensity =
          (direct * (4.5 - 1.75 * warm) * redwoodFilter * (1 + .55 * forest) +
              .22 * moon) *
          (1 - cover)
      ..shadowMaxDistance = shadowReach
      ..shadowFadeRange = shadowReach * 58 / 245
      ..shadowMapResolution = shadowSize
      ..shadowCascadeCount = math.max(1, shadowSteps)
      ..shadowSoftness = .042 + .035 * warm + .06 * cover + .045 * forest
      ..shadowStrength = strength
      ..castsShadow = shadowSteps > 0 && strength > .02
      ..shadowAmbientStrength = .055 * (1 - cover)
      ..cloudShadowStrength = .19 * _quality * direct * (1 - cover)
      ..cloudShadowCoverage = .32 + .26 * s.cloud
      ..cloudShadowOffset.setValues(
        (origin.x - _time * 5) * .003,
        (origin.z - _time * 1.8) * .003,
      );
    _forestAir(eye, origin, fog, daylight);
    _precipitation(dt, eye, origin, daylight);
    _lastEye = eye;
  }

  void _forestAir(V3 eye, V3 origin, vm.Vector3 fog, double daylight) {
    final air = this.air;
    if (air == null) return;
    final forest = this.forest;
    air
      ..enabled = forest > .02 || warming
      ..strength = forest;
    if (!air.enabled) return;
    air
      ..place(eye, origin, _time, eye.y - 3)
      ..haze = _base.fogDensity
      ..toSun.setFrom(-_light.direction)
      ..sky.setFrom((fog * .30 + vm.Vector3(.085, .092, .078) * daylight) * .6)
      ..sun.setFrom(_light.color * (_light.intensity * .42));
  }

  double _coastalBank(double dt, V3 eye) {
    final surface = surfaceAt;
    if (surface != null && _state.marine > .001 && eye != V3.zero) {
      // Ask again soon when no sea was found: its ground may still be loading.
      if (_shoreSample == null ||
          (eye - _shoreSample!).length > (_fetch == 0 ? 12 : 45)) {
        _shoreSample = eye;
        _fetch = 0;
        for (var d = 0.0; d <= 1800; d += 60) {
          if (surface(eye.x - d, eye.z)) {
            _fetch = 1 - _smooth(240, 1800, d);
            break;
          }
        }
      }
      _coast = _ease(_coast, .14 + .86 * _fetch, dt, 2);
    }
    return _coast * (1 - _smooth(115, 240, eye.y));
  }

  double _fetch = 1;

  void _precipitation(double dt, V3 eye, V3 origin, double daylight) {
    // Include an invisible draw at startup to warm the rain shader.
    node.visible = _state.rain > .001 || _time < .1;
    if (!node.visible) return;
    final delta = eye - (_lastEye ?? eye);
    final v = dt > 0 && delta.length < dt * 90 ? delta * (1 / dt) : V3.zero;
    final motion = (const V3(2.1, -8.6, .6) - v) * .009;
    node.position = vm.Vector3(
      eye.x - origin.x,
      eye.y - origin.y,
      eye.z - origin.z,
    );
    _rain.parameters
      ..setVec4(
        'drift',
        vm.Vector4(
          (_time * 2.1 - eye.x) % 18,
          (-_time * 8.6 - eye.y) % 18,
          (_time * .6 - eye.z) % 18,
          _state.rain,
        ),
      )
      ..setVec4(
        'streak',
        vm.Vector4(motion.x, motion.y, motion.z, .08 + .51 * daylight),
      );
  }

  MeshGeometry _drops() {
    final random = math.Random(73);
    final positions = <double>[], uv = <double>[], seeds = <double>[];
    final indices = <int>[];
    for (var i = 0; i < 3600; i++) {
      final p = List.generate(3, (_) => random.nextDouble() * 18 - 9);
      final seed = random.nextDouble();
      final k = 4 * i;
      for (var j = 0; j < 4; j++) {
        positions.addAll(p);
        uv.addAll([j.isEven ? -1 : 1, j < 2 ? -1 : 1]);
        seeds.addAll([seed, 0]);
      }
      indices.addAll([k, k + 1, k + 2, k + 1, k + 3, k + 2]);
    }
    return MeshGeometry.fromArrays(
      positions: Float32List.fromList(positions),
      normals: Float32List(positions.length),
      texCoords: Float32List.fromList(uv),
      texCoords1: Float32List.fromList(seeds),
      indices: indices,
    );
  }
}
