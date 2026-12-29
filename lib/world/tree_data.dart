import 'dart:math' as math;
import 'dart:typed_data';

import 'regions.dart';

/// Mapped species share a smaller set of adapted source models.
enum TreeSpecies {
  coastRedwood,
  montereyCypress,
  montereyPine,
  eucalyptus,
  coastLiveOak,
  valleyOak,
  westernSycamore,
  californiaFanPalm,
  canaryDatePalm,
  sfPohutukawa,
  sfLondonPlane,
  douglasFir,
  treeFern,
  coastalScrub;

  double surveyHeight(double tall, int turn, RegionSample region) {
    // Keep the mature river groves within the local canopy range.
    if (this == TreeSpecies.coastRedwood && region.redwoodCanyon > 0.3) {
      tall = math.max(tall * 1.55, 35.0 + turn % 26).clamp(35.0, 60.0);
    } else if (this == TreeSpecies.eucalyptus) {
      tall = math.max(tall * 1.15, 16.0);
    } else if (this == TreeSpecies.californiaFanPalm) {
      tall = (11.0 + (turn % 13) * 0.85);
    } else if (this == TreeSpecies.canaryDatePalm) {
      tall = (8.5 + (turn % 9) * 0.75);
    }
    return tall;
  }

  /// Selects a species for a mapped `.p` record based on real California bioregions.
  static TreeSpecies fromSurvey(
    RegionSample r,
    int rawKind,
    int turn,
    double x,
    double y,
    double z,
  ) {
    final u =
        ((turn * 73 + (x * 0.37).floor() * 31 + (z * 0.41).floor() * 19) &
            0xfff) /
        4096.0;
    if (rawKind <= 1) return TreeSpecies.coastalScrub;

    if (r.redwoodCanyon > .30) return TreeSpecies.coastRedwood;

    // Golden Gate Park & Presidio: cypress, Monterey pine, eucalyptus, tree ferns.
    if (r.goldenGatePark > 0.35) {
      if (u < 0.34) return TreeSpecies.montereyCypress;
      if (u < 0.62) return TreeSpecies.montereyPine;
      if (u < 0.84) return TreeSpecies.eucalyptus;
      return TreeSpecies.coastLiveOak;
    }

    // San Francisco Sunset / 19th Ave street trees.
    if (r.sf > 0.45) {
      if (u < 0.34) return TreeSpecies.sfPohutukawa;
      if (u < 0.60) return TreeSpecies.sfLondonPlane;
      if (u < 0.80) return TreeSpecies.montereyCypress;
      if (u < 0.91) return TreeSpecies.eucalyptus;
      return TreeSpecies.canaryDatePalm;
    }

    // Marin Headlands: windswept cypress & scrubby coastal oaks in gullies.
    if (r.marin > 0.45) {
      if (rawKind == 4 || u < 0.46) return TreeSpecies.montereyCypress;
      if (u < 0.72) return TreeSpecies.coastLiveOak;
      return TreeSpecies.eucalyptus;
    }

    // San Simeon / Hearst Ranch: oak savanna!
    if (r.sanSimeon > 0.42) {
      if (u < 0.56) return TreeSpecies.coastLiveOak;
      if (u < 0.88) return TreeSpecies.valleyOak;
      return TreeSpecies.eucalyptus;
    }

    // Monterey & Carmel: twisted Monterey cypress + Monterey pine forest!
    if (r.montereyCarmel > 0.40) {
      if (rawKind == 4 || u < 0.48) return TreeSpecies.montereyCypress;
      if (u < 0.84) return TreeSpecies.montereyPine;
      return TreeSpecies.coastLiveOak;
    }

    // Santa Cruz: palms near beach town, eucalyptus groves, redwoods inland!
    if (r.santaCruz > 0.40) {
      if (y < 36 && u < 0.24) {
        return u < 0.14
            ? TreeSpecies.californiaFanPalm
            : TreeSpecies.canaryDatePalm;
      }
      if (rawKind == 5 || (x > 92000 && u < 0.45)) {
        return TreeSpecies.coastRedwood;
      }
      if (rawKind == 6 || u < 0.52) return TreeSpecies.eucalyptus;
      if (u < 0.76) return TreeSpecies.sfLondonPlane;
      return TreeSpecies.coastLiveOak;
    }

    // Monterey Bay: cypress & eucalyptus windbreaks + coastal oaks.
    if (r.montereyBay > 0.40) {
      if (rawKind == 6 || u < 0.42) return TreeSpecies.eucalyptus;
      if (rawKind == 4 || u < 0.76) return TreeSpecies.montereyCypress;
      return TreeSpecies.coastLiveOak;
    }

    // San Mateo Coast: cypress/eucalyptus windbreaks + coastal oaks + Monterey pine.
    if (r.sanMateo > 0.40) {
      if (rawKind == 6 || u < 0.36) return TreeSpecies.eucalyptus;
      if (rawKind == 4 || u < 0.68) return TreeSpecies.montereyCypress;
      if (rawKind == 5) return TreeSpecies.douglasFir;
      return TreeSpecies.coastLiveOak;
    }

    // Big Sur coast outside the redwood valley: chaparral, canyon sycamores, oaks, firs.
    if (rawKind == 5) {
      return u < 0.58 ? TreeSpecies.douglasFir : TreeSpecies.coastRedwood;
    }
    if (rawKind == 3 && y < 120 && u < 0.34) return TreeSpecies.westernSycamore;
    if (rawKind == 4) return TreeSpecies.montereyCypress;
    if (rawKind == 6) return TreeSpecies.eucalyptus;
    return TreeSpecies.coastLiveOak;
  }

  static TreeSpecies parkTree(int kind, int seed) {
    if (kind == 6) return eucalyptus;
    if (kind == 4) return montereyCypress;
    return switch (seed % 5) {
      0 || 1 => montereyCypress,
      2 || 3 => montereyPine,
      _ => eucalyptus,
    };
  }

  /// Integer species codes from vegetation() in tool/route/towns.py.
  static TreeSpecies fromTag(String tag, RegionSample r, int seed) {
    if (r.redwoodCanyon > .30) return TreeSpecies.coastRedwood;
    final t = tag.trim().toLowerCase();
    switch (t) {
      case '0':
        if (r.goldenGatePark > .35 || r.montereyCarmel > .4) {
          return seed % 5 < 3
              ? TreeSpecies.montereyCypress
              : TreeSpecies.montereyPine;
        }
        if (r.sf > 0.35) {
          final m = seed.abs() % 10;
          if (m < 5) return TreeSpecies.sfPohutukawa;
          if (m < 8) return TreeSpecies.sfLondonPlane;
          return TreeSpecies.coastLiveOak;
        }
        return seed.isEven
            ? TreeSpecies.coastLiveOak
            : TreeSpecies.sfLondonPlane;
      case '1':
        return TreeSpecies.californiaFanPalm;
      case '2':
        return TreeSpecies.montereyPine;
      case '3':
        return TreeSpecies.montereyCypress;
      case '4':
        return TreeSpecies.eucalyptus;
      case '5':
        return TreeSpecies.coastRedwood;
    }
    if (t.contains('redwood') || t.contains('sequoia')) {
      return TreeSpecies.coastRedwood;
    }
    if (t.contains('cypress')) return TreeSpecies.montereyCypress;
    if (t.contains('pine')) return TreeSpecies.montereyPine;
    if (t.contains('euc')) return TreeSpecies.eucalyptus;
    if (t.contains('sycamore') || t.contains('platanus')) {
      return r.sf > 0.4
          ? TreeSpecies.sfLondonPlane
          : TreeSpecies.westernSycamore;
    }
    if (t.contains('date')) return TreeSpecies.canaryDatePalm;
    if (t.contains('palm')) return TreeSpecies.californiaFanPalm;
    if (t.contains('fern')) return TreeSpecies.treeFern;
    if (t.contains('metro') || t.contains('pohutukawa')) {
      return TreeSpecies.sfPohutukawa;
    }
    if (t.contains('plane')) return TreeSpecies.sfLondonPlane;
    if (t.contains('fir')) return TreeSpecies.douglasFir;
    if (t.contains('valley')) return TreeSpecies.valleyOak;
    if (t.contains('oak')) return TreeSpecies.coastLiveOak;
    return fromSurvey(r, 3, seed & 255, seed.toDouble(), 25, seed.toDouble());
  }
}

/// Order matches tool/plants/trees.py and the nine tiles of trunks.jpg.
/// Width and breast diameter are fractions of the height, before applying
/// the mapped crown width. The trunk stays independent of that measurement.
enum TreeModel {
  redwood(.265, .030, 5, .15, .32, .17),
  cypress(1.19, .037, 12, .15, .26, .13),
  pine(.57, .033, 4, .23, .36, .15),
  gum(.52, .027, 10, .25, .39, .29),
  oak(1.36, .058, 8, .21, .30, .12),
  palm(.32, .024, 16, .33, .44, .16),
  ornamental(.82, .033, 8, .20, .36, .17),
  plane(.91, .034, 11, .37, .52, .16),
  shrub(1.49, .043, 0, .20, .31, .12);

  const TreeModel(this.width, this.diameter, this.cell, this.r, this.g, this.b);
  final double width, diameter, r, g, b;
  final int cell;

  double radius(double height) {
    final r = height * diameter * .5;
    return this == redwood ? math.min(1.1, r) : r;
  }

  static TreeModel of(TreeSpecies species) => switch (species) {
    TreeSpecies.coastRedwood || TreeSpecies.douglasFir => redwood,
    TreeSpecies.montereyCypress => cypress,
    TreeSpecies.montereyPine => pine,
    TreeSpecies.eucalyptus => gum,
    TreeSpecies.coastLiveOak || TreeSpecies.valleyOak => oak,
    TreeSpecies.californiaFanPalm ||
    TreeSpecies.canaryDatePalm ||
    TreeSpecies.treeFern => palm,
    TreeSpecies.sfPohutukawa => ornamental,
    TreeSpecies.westernSycamore || TreeSpecies.sfLondonPlane => plane,
    TreeSpecies.coastalScrub => shrub,
  };
}

/// A packed mesh has one shared vertex stream. Wood comes first and the
/// leaf cards follow. Combining them keeps a whole tree in one draw.
class TreeMesh {
  TreeMesh._(
    this.model,
    this.middle,
    this.positions,
    this.normals,
    this.uv,
    this.metadata,
    this.indices,
    this.leafTriangles,
  );
  final TreeModel model;
  final bool middle;
  final Float32List positions, normals, uv, metadata;
  final Uint16List indices;
  final int leafTriangles;

  static Iterable<TreeMesh> decode(ByteData data) sync* {
    if (data.getUint32(0) != 0x54524531) {
      throw const FormatException('Expected TRE1 tree meshes');
    }
    var offset = 4;
    int word(int at) => data.getUint16(at, Endian.little);
    for (final model in TreeModel.values) {
      for (var k = 0; k < 4; k++) {
        final count = word(offset), wood = word(offset + 2);
        final triangles = word(offset + 4), leaves = word(offset + 6);
        offset += 8;
        final positions = Float32List(count * 3),
            normals = Float32List(count * 3);
        final uv = Float32List(count * 2), metadata = Float32List(count * 2);
        for (var i = 0; i < count; i++, offset += 14) {
          for (var a = 0; a < 3; a++) {
            positions[3 * i + a] =
                data.getInt16(offset + a * 2, Endian.little) / 16384;
            normals[3 * i + a] = data.getInt8(offset + 6 + a) / 127;
          }
          uv[2 * i] = word(offset + 10) / 32768;
          uv[2 * i + 1] = word(offset + 12) / 32768;
          metadata[2 * i] = (k.isOdd ? 2 : 0) + (i < wood ? 0.0 : 1.0);
          metadata[2 * i + 1] = model.index.toDouble();
        }
        final indices = Uint16List(triangles * 3);
        for (var i = 0; i < indices.length; i++, offset += 2) {
          indices[i] = word(offset);
        }
        yield TreeMesh._(
          model,
          k.isOdd,
          positions,
          normals,
          uv,
          metadata,
          indices,
          leaves,
        );
      }
    }
    if (offset != data.lengthInBytes) {
      throw const FormatException('Extra tree data');
    }
  }
}
