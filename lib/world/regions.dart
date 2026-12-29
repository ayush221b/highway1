/// The eight coastal bioregions from Marin Headlands to San Simeon.
///
/// All boundaries use UTM world coordinates (`x` east, `z = 4000000 - northing`
/// increasing southward), so they remain invariant even when the route's start
/// shifts northward into Marin County.
enum CoastRegion {
  marinHeadlands,
  sanFrancisco,
  sanMateo,
  santaCruz,
  montereyBay,
  montereyCarmel,
  bigSur,
  sanSimeon,
}

double _smoothstep(double edge0, double edge1, double x) {
  final t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
  return t * t * (3.0 - 2.0 * t);
}

/// Smooth bump that is 1 inside `[a, b]` and eases to 0 over [fade] metres
/// outside each end.
double _band(double v, double a, double b, double fade) =>
    _smoothstep(a - fade, a, v) * (1.0 - _smoothstep(b, b + fade, v));

/// Continuous regional weights and local sub-biome signals at world `(x, z, y)`.
///
/// The eight primary region weights blend smoothly over 3 to 6 km and sum to 1.
class RegionSample {
  const RegionSample({
    required this.marin,
    required this.sf,
    required this.sanMateo,
    required this.santaCruz,
    required this.montereyBay,
    required this.montereyCarmel,
    required this.bigSur,
    required this.sanSimeon,
    required this.goldenGatePark,
    required this.sunsetDistrict,
    required this.goldenGateFogZone,
    required this.halfMoonBay,
    required this.sanMateoFarms,
    required this.montereyBayFarms,
    required this.montereyDunes,
    required this.redwoodCanyon,
    required this.hearstRanch,
    required this.southWarmth,
    required this.northMarine,
  });

  /// Primary bioregion weights (each 0..1, summing to 1).
  final double marin;
  final double sf;
  final double sanMateo;
  final double santaCruz;
  final double montereyBay;
  final double montereyCarmel;
  final double bigSur;
  final double sanSimeon;

  /// Fine geographic sub-zones (0..1).
  final double goldenGatePark;
  final double sunsetDistrict;
  final double goldenGateFogZone;
  final double halfMoonBay;
  final double sanMateoFarms;
  final double montereyBayFarms;
  final double montereyDunes;
  final double redwoodCanyon;
  final double hearstRanch;

  /// Broad climatic gradients along the coast (0..1).
  final double southWarmth;
  final double northMarine;

  double weightOf(CoastRegion r) => switch (r) {
    CoastRegion.marinHeadlands => marin,
    CoastRegion.sanFrancisco => sf,
    CoastRegion.sanMateo => sanMateo,
    CoastRegion.santaCruz => santaCruz,
    CoastRegion.montereyBay => montereyBay,
    CoastRegion.montereyCarmel => montereyCarmel,
    CoastRegion.bigSur => bigSur,
    CoastRegion.sanSimeon => sanSimeon,
  };

  /// The region with the largest weight at this location.
  CoastRegion get dominant {
    var best = CoastRegion.bigSur;
    var bestW = -1.0;
    for (final r in CoastRegion.values) {
      final w = weightOf(r);
      if (w > bestW) {
        bestW = w;
        best = r;
      }
    }
    return best;
  }

  /// Evaluates the coast's bioregion blend at world coordinates `(x, z)` and
  /// elevation `y` (metres above sea level).
  static RegionSample at(double x, double z, [double y = 30.0]) {
    // Transition centres along UTM southing `z` (in metres):
    //   Marin Headlands  < -183,200  (north of Golden Gate / Presidio)
    //   San Francisco      -183,200 .. -169,000  (Presidio, GGP, Sunset, Daly City)
    //   San Mateo Coast    -169,000 ..  -97,500  (Pacifica, HMB, San Gregorio, Pigeon Pt)
    //   Santa Cruz          -97,500 ..  -86,500  (Davenport, Santa Cruz, Capitola, Aptos)
    //   Monterey Bay        -86,500 ..  -52,000  (Watsonville, Moss Landing, Castroville, Marina)
    //   Monterey & Carmel   -52,000 ..  -34,500  (Monterey, Carmel, Point Lobos)
    //   Big Sur             -34,500 ..  +39,500  (Garrapata, Bixby, Big Sur River, Lucia, Gorda, Ragged Pt)
    //   San Simeon          > +39,500            (Piedras Blancas, San Simeon, Hearst Ranch)
    final tMarinSf = _smoothstep(-184700, -181900, z);
    final tSfSm = _smoothstep(-171500, -166500, z);
    final tSmSc = _smoothstep(-100500, -94500, z);
    final tScMb = _smoothstep(-89000, -84000, z);
    final tMbMc = _smoothstep(-54500, -49500, z);
    final tMcBs = _smoothstep(-37000, -32000, z);
    final tBsSs = _smoothstep(36500, 42500, z);

    final marin = 1.0 - tMarinSf;
    final sf = tMarinSf * (1.0 - tSfSm);
    final sanMateo = tSfSm * (1.0 - tSmSc);
    final santaCruz = tSmSc * (1.0 - tScMb);
    final montereyBay = tScMb * (1.0 - tMbMc);
    final montereyCarmel = tMbMc * (1.0 - tMcBs);
    final bigSur = tMcBs * (1.0 - tBsSs);
    final sanSimeon = tBsSs;

    // Presidio & Golden Gate Park corridor along Park Presidio / Crossover Dr.
    final goldenGatePark = _band(z, -182300, -179300, 900);
    // Sunset avenues (19th Ave south of GGP to Sloat/Lake Merced).
    final sunsetDistrict = _band(z, -179300, -173200, 900);
    // Fog banks settle in the Golden Gate strait and across the western Sunset.
    final goldenGateFogZone =
        _band(z, -188500, -172500, 3500) * (1.0 - _smoothstep(48000, 52000, x));

    // Half Moon Bay coastal town & garden corridor (El Granada through HMB).
    final halfMoonBay = _band(z, -150600, -142500, 1800);

    // San Mateo agricultural marine terraces (Corridor A: Half Moon Bay to Pigeon Point).
    final sanMateoFarms =
        _band(z, -151500, -114500, 2800) * (1.0 - _smoothstep(95, 160, y));

    // Monterey Bay alluvial plains (kept data-driven outside Corridor A/B).
    final montereyBayFarms =
        _band(z, -86000, -64500, 3000) * (1.0 - _smoothstep(45, 90, y));

    // Marina / Fort Ord / Seaside coastal sand dunes.
    final montereyDunes = _band(z, -64000, -52000, 2800);

    // Corridor B: Big Sur River redwood cathedral (Pfeiffer Big Sur corridor,
    // z = -16,000..-9,400) inside Carmel-to-McWay Falls.
    // The road itself reaches 284 m on the southern rise. Keep the
    // uphill wall in the same grove before blending to ridge chaparral.
    final redwoodCanyon =
        _band(z, -15800, -9600, 1800) *
        (1.0 - _smoothstep(330, 490, y)) *
        _smoothstep(103000, 105200, x);

    // Hearst Ranch & San Simeon arrival pastures (miles 207-213).
    final hearstRanch = _smoothstep(47500, 50500, z);

    // Broad climatic north-south gradient: cool marine north -> warm clear gold south.
    final northMarine = 1.0 - _smoothstep(-165000, -35000, z);
    final southWarmth = _smoothstep(-15000, 46000, z);

    return RegionSample(
      marin: marin,
      sf: sf,
      sanMateo: sanMateo,
      santaCruz: santaCruz,
      montereyBay: montereyBay,
      montereyCarmel: montereyCarmel,
      bigSur: bigSur,
      sanSimeon: sanSimeon,
      goldenGatePark: goldenGatePark,
      sunsetDistrict: sunsetDistrict,
      goldenGateFogZone: goldenGateFogZone,
      halfMoonBay: halfMoonBay,
      sanMateoFarms: sanMateoFarms,
      montereyBayFarms: montereyBayFarms,
      montereyDunes: montereyDunes,
      redwoodCanyon: redwoodCanyon,
      hearstRanch: hearstRanch,
      southWarmth: southWarmth,
      northMarine: northMarine,
    );
  }
}

/// Regional air and lighting modifiers derived from geography and hour of day.
class RegionalAir {
  const RegionalAir({
    required this.hazeDensity,
    required this.fogBank,
    required this.fogBankHeight,
    required this.redwoodShade,
    required this.warmth,
    required this.coolMarine,
    required this.fogTintR,
    required this.fogTintG,
    required this.fogTintB,
    required this.sunTintR,
    required this.sunTintG,
    required this.sunTintB,
    required this.exposureBoost,
  });

  /// Additional exponential fog density from regional marine haze + local fog banks.
  final double hazeDensity;

  /// 0..1 morning coastal fog bank strength (Golden Gate & Sunset).
  final double fogBank;

  /// Top height (metres ASL) where the morning fog bank sits.
  final double fogBankHeight;

  /// 0..1 canopy shelter inside the Big Sur River redwood forest.
  final double redwoodShade;

  /// 0..1 warm golden clarity of the southern coast.
  final double warmth;

  /// 0..1 cool marine air of the northern coast.
  final double coolMarine;

  /// Multiplicative tint on fog/horizon colour.
  final double fogTintR, fogTintG, fogTintB;

  /// Multiplicative tint on direct sun colour.
  final double sunTintR, sunTintG, sunTintB;

  /// Small additive exposure adjustment (e.g. eye adaptation under redwoods).
  final double exposureBoost;

  /// Computes regional air parameters for [x], [z], [y] at local [hour] (0..24).
  static RegionalAir sample(double x, double z, double y, double hour) {
    final r = RegionSample.at(x, z, y);
    final h = hour % 24.0;

    // Morning fog bank window: forms pre-dawn, peaks 6:30..9:30, burns off by 11:30.
    // Late afternoon marine drift starts creeping back into the Gate after 17:30.
    final morningWindow =
        _smoothstep(4.8, 6.4, h) * (1.0 - _smoothstep(9.5, 11.8, h));
    final eveningDrift =
        _smoothstep(17.2, 19.2, h) * (1.0 - _smoothstep(21.0, 22.5, h)) * 0.35;
    final lowAlt = 1.0 - _smoothstep(75.0, 185.0, y);
    final fogBank =
        (r.goldenGateFogZone * (morningWindow + eveningDrift) * lowAlt).clamp(
          0.0,
          1.0,
        );

    // Subtle cool marine haze in the north vs crystal-clear golden air in the south.
    final baseMarine = r.northMarine * 0.00018 + r.montereyBay * 0.00009;
    final redwoodMist = r.redwoodCanyon * 0.00055;
    final bankFog = fogBank * 0.0032;
    final hazeDensity = baseMarine + redwoodMist + bankFog;

    // Dim green canopy light in Big Sur River redwoods (strongest when sun is up).
    final daylight =
        _smoothstep(5.5, 7.5, h) * (1.0 - _smoothstep(19.0, 20.8, h));
    final redwoodShade = r.redwoodCanyon * daylight;

    // Fog tint: cool slate-silver north, pale pearl in morning fog bank,
    // soft emerald-gold in redwoods, warm honey-gold south.
    final warm = r.southWarmth;
    final cool = r.northMarine;
    final fogTintR =
        (1.0 - 0.08 * cool + 0.12 * warm - 0.14 * redwoodShade + 0.14 * fogBank)
            .clamp(0.7, 1.3);
    final fogTintG =
        (1.0 - 0.02 * cool + 0.07 * warm + 0.08 * redwoodShade + 0.14 * fogBank)
            .clamp(0.7, 1.3);
    final fogTintB =
        (1.0 + 0.09 * cool - 0.14 * warm - 0.12 * redwoodShade + 0.15 * fogBank)
            .clamp(0.7, 1.3);

    // Direct sun colour: slightly crisp cool in northern haze, rich warm gold south.
    final sunTintR = (1.0 - 0.03 * cool + 0.07 * warm - 0.06 * redwoodShade)
        .clamp(0.85, 1.15);
    final sunTintG = (1.0 - 0.01 * cool + 0.02 * warm + 0.04 * redwoodShade)
        .clamp(0.85, 1.15);
    final sunTintB = (1.0 + 0.05 * cool - 0.11 * warm - 0.10 * redwoodShade)
        .clamp(0.80, 1.15);

    return RegionalAir(
      hazeDensity: hazeDensity,
      fogBank: fogBank,
      fogBankHeight: 92.0,
      redwoodShade: redwoodShade,
      warmth: warm,
      coolMarine: cool,
      fogTintR: fogTintR,
      fogTintG: fogTintG,
      fogTintB: fogTintB,
      sunTintR: sunTintR,
      sunTintG: sunTintG,
      sunTintB: sunTintB,
      exposureBoost: redwoodShade * 0.14,
    );
  }
}
