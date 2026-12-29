/// California street signs: octagonal STOP signs, city-styled street name
/// blades (SF white-on-black-border, HMB Caltrans green, coastal blue,
/// Carmel wood-brown), green City Limit signs with population and elevation,
/// and junction directional signs with California route shields.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import '../../core/features.dart';
import '../../core/road_line.dart';
import '../../core/solids.dart';
import '../roadside/geometry.dart';
import 'street_graph.dart';
import '../clearance.dart';
import 'street_layout.dart' show MastArmSignAnchor;
import 'street_sign_layout.dart';
import 'town_data.dart';

const _up = V3(0, 1, 0);
const _white = ui.Color(0xfffafbf5);
const _black = ui.Color(0xff141616);
const _calGreen = ui.Color(0xff00603f);
const _stopRed = ui.Color(0xffb81d18);
const _coastBlue = ui.Color(0xff0b4a7d);
const _woodBrown = ui.Color(0xff4c3624);
const _cream = ui.Color(0xfff2e9d2);

/// Pre-baked texture atlas for street signs, route shields, STOP octagons,
/// city-styled name blades, and variable bold lettering.
class StreetSignAtlas {
  StreetSignAtlas._(this.material, this._tiles, this._atlasWidth);

  final Material material;
  final Map<String, ui.Rect> _tiles;
  final double _atlasWidth;

  static Future<StreetSignAtlas> bake() async {
    final pics = ui.PictureRecorder();
    final c = ui.Canvas(pics);
    final tiles = <String, ui.Rect>{};
    var index = 0;

    void tile(String key, void Function() draw) {
      final x = (index % 8) * 256.0 + 6, y = (index ~/ 8) * 256.0 + 6;
      tiles[key] = ui.Rect.fromLTWH(x, y, 244, 244);
      c.save();
      c.translate(x, y);
      c.scale(244 / 256);
      draw();
      c.restore();
      index++;
    }

    ui.Paint ink(ui.Color color) => ui.Paint()..color = color;
    ui.Paragraph paragraph(
      String s,
      double size,
      ui.Color color, {
      ui.FontWeight weight = ui.FontWeight.w700,
    }) {
      final b =
          ui.ParagraphBuilder(
              ui.ParagraphStyle(
                textDirection: ui.TextDirection.ltr,
                fontFamily: 'Overpass',
                fontWeight: weight,
                fontSize: size,
              ),
            )
            ..pushStyle(ui.TextStyle(color: color))
            ..addText(s);
      return b.build()..layout(const ui.ParagraphConstraints(width: 2048));
    }

    void words(
      String s,
      double x,
      double y,
      double w,
      double h,
      ui.Color color,
    ) {
      final p = paragraph(s, 120, color);
      c.save();
      c.translate(x, y);
      c.scale(w / math.max(1.0, p.maxIntrinsicWidth), h / 88);
      c.drawParagraph(
        p,
        ui.Offset(-p.maxIntrinsicWidth / 2, 43 - p.alphabeticBaseline),
      );
      c.restore();
      p.dispose();
    }

    // 0: Octagonal STOP sign (R1-1).
    tile('stop', () {
      ui.Path octagon(double inset) {
        final a = inset, b = 256 - inset;
        final cut = (b - a) * 0.293;
        return ui.Path()
          ..moveTo(a + cut, a)
          ..lineTo(b - cut, a)
          ..lineTo(b, a + cut)
          ..lineTo(b, b - cut)
          ..lineTo(b - cut, b)
          ..lineTo(a + cut, b)
          ..lineTo(a, b - cut)
          ..lineTo(a, a + cut)
          ..close();
      }

      c.drawPath(octagon(4), ink(_stopRed));
      c.drawPath(
        octagon(13),
        ink(_white)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 7,
      );
      words('STOP', 128, 128, 192, 74, _white);
    });

    // 1..5: California State Route spade shields (1, 92, 35, 84, 17).
    for (final numStr in const ['1', '92', '35', '84', '17']) {
      tile('ca_$numStr', () {
        final path = ui.Path()
          ..moveTo(128, 248)
          ..cubicTo(56, 220, 8, 168, 8, 76)
          ..lineTo(8, 42)
          ..quadraticBezierTo(128, -21, 248, 42)
          ..lineTo(248, 76)
          ..cubicTo(248, 168, 200, 220, 128, 248)
          ..close();
        c.drawPath(path, ink(_calGreen));
        c.drawPath(
          path,
          ink(_white)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 8,
        );
        words('CALIFORNIA', 128, 62, 196, 26, _white);
        words(numStr, 128, 152, numStr.length == 1 ? 66 : 132, 108, _white);
      });
    }

    // 6: Caltrans green panel (City Limit & Junction Guide).
    void bladePanel(ui.Color fill, ui.Color border) {
      c.scale(1, 3.2);
      c.drawRRect(
        ui.RRect.fromRectAndRadius(
          const ui.Rect.fromLTWH(0, 0, 256, 80),
          const ui.Radius.circular(6),
        ),
        ink(fill),
      );
      c.drawRRect(
        ui.RRect.fromRectAndRadius(
          const ui.Rect.fromLTWH(3, 3, 250, 74),
          const ui.Radius.circular(4),
        ),
        ink(border)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
    }

    tile('panel_green', () => bladePanel(_calGreen, _white));
    tile('panel_sf', () => bladePanel(_white, _black));
    tile('panel_coast', () => bladePanel(_coastBlue, _white));
    tile('panel_wood', () => bladePanel(_woodBrown, _cream));

    // Directional arrows (right, left, up).
    void arrow(double angle) {
      c.save();
      c.translate(128, 128);
      c.rotate(angle);
      final p = ui.Path()
        ..moveTo(-88, -18)
        ..lineTo(14, -18)
        ..lineTo(-8, -62)
        ..lineTo(94, 0)
        ..lineTo(-8, 62)
        ..lineTo(14, 18)
        ..lineTo(-88, 18)
        ..close();
      c.drawPath(p, ink(_white));
      c.restore();
    }

    tile('arrow_right', () => arrow(0));
    tile('arrow_left', () => arrow(math.pi));
    tile('arrow_up', () => arrow(-math.pi / 2));

    // 13: Bus Stop sign (Muni / California blue & white).
    tile('bus_stop', () {
      c.drawRRect(
        ui.RRect.fromRectAndRadius(
          const ui.Rect.fromLTWH(16, 4, 224, 248),
          const ui.Radius.circular(14),
        ),
        ink(_white),
      );
      c.drawRRect(
        ui.RRect.fromRectAndRadius(
          const ui.Rect.fromLTWH(24, 12, 208, 92),
          const ui.Radius.circular(8),
        ),
        ink(_coastBlue),
      );
      words('BUS', 128, 60, 148, 52, _white);
      words('STOP', 128, 165, 162, 52, _coastBlue);
    });

    // ASCII glyphs starting at y = 512 (extra-bold 62 px for crisp legibility at 40+ m).
    var k = 0;
    for (var code = 32; code < 127; code++) {
      final s = String.fromCharCode(code);
      final p = paragraph(s, 60, _white, weight: ui.FontWeight.w900);
      final x = (k % 32) * 64.0, y = 512 + (k ~/ 32) * 76.0;
      tiles[s] = ui.Rect.fromLTWH(
        x + 1,
        y + 1,
        math.max(8, p.maxIntrinsicWidth + 3),
        74,
      );
      c.drawParagraph(p, ui.Offset(x + 2, y + 58 - p.alphabeticBaseline));
      p.dispose();
      k++;
    }

    final picture = pics.endRecording();
    const wide = 2048, tall = 1024, part = 256;
    final pixels = Uint8List(wide * tall * 4);
    for (var top = 0; top < tall; top += part) {
      for (var left = 0; left < wide; left += part) {
        final cut = ui.PictureRecorder();
        ui.Canvas(cut)
          ..translate(-left.toDouble(), -top.toDouble())
          ..drawPicture(picture);
        final square = cut.endRecording();
        final image = await square.toImage(part, part);
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        final from = data!.buffer.asUint8List(data.offsetInBytes);
        for (var y = 0; y < part; y++) {
          final to = ((top + y) * wide + left) * 4;
          pixels.setRange(to, to + part * 4, from, y * part * 4);
        }
        image.dispose();
        square.dispose();
      }
    }
    picture.dispose();

    final texture = Texture2D.fromPixels(pixels, wide, tall);
    for (final entry in tiles.entries.toList()) {
      final r = entry.value;
      tiles[entry.key] = ui.Rect.fromLTRB(
        r.left / wide,
        r.top / tall,
        r.right / wide,
        r.bottom / tall,
      );
    }
    return StreetSignAtlas._(
      UnlitMaterial(colorTexture: texture)
        ..alphaMode = AlphaMode.mask
        ..doubleSided = true,
      tiles,
      wide.toDouble(),
    );
  }

  /// Draws a textured quad from [key] facing [normal] with right axis [right].
  void drawTile(
    Blocks m,
    String key,
    V3 center,
    V3 right,
    double w,
    double h, {
    vm.Vector4? tint,
  }) {
    final uv = _tiles[key];
    if (uv == null) return;
    m.color = tint ?? vm.Vector4.all(1);
    final x = right * (w * 0.5), y = _up * (h * 0.5);
    m.quad(
      center - x - y,
      center + x - y,
      center + x + y,
      center - x + y,
      u0: uv.left,
      u1: uv.right,
      v0: uv.bottom,
      v1: uv.top,
    );
  }

  /// Renders a string centered at [center] on a sign face whose outward normal
  /// is `right x up`.
  void drawText(
    Blocks m,
    String text,
    V3 center,
    V3 right,
    V3 normal,
    double maxWidth,
    double charHeight, {
    vm.Vector4? color,
  }) {
    if (text.isEmpty) return;
    final keys = [
      for (final r in text.runes)
        _tiles.containsKey(String.fromCharCode(r))
            ? String.fromCharCode(r)
            : ' ',
    ];
    final totalU = keys.fold(0.0, (a, k) => a + (_tiles[k]?.width ?? 0.01));
    if (totalU <= 0) return;
    final scale = math.min(maxWidth / totalU, charHeight * _atlasWidth / 44.0);
    var dx = -totalU * scale * 0.5;
    m.color = color ?? vm.Vector4.all(1);
    for (final k in keys) {
      final uv = _tiles[k]!;
      final w = uv.width * scale;
      if (k != ' ') {
        drawTile(
          m,
          k,
          // Offset 0.032 m in front of the sign face so letters NEVER z-fight at 40-150 m!
          center + right * (dx + w * 0.5) + normal * 0.032,
          right,
          w,
          charHeight * 74 / 44,
          tint: color,
        );
      }
      dx += w;
    }
  }

  /// Panel key & ink colour for each California town's street name sign style.
  static (String panel, vm.Vector4 ink) bladeStyle(String? townStyle) =>
      switch (townStyle) {
        'city' => ('panel_sf', vm.Vector4(0.012, 0.014, 0.016, 1.0)),
        'coast' => ('panel_coast', vm.Vector4.all(1)),
        'big-sur' || 'bay' => ('panel_wood', linearColor(0xf2e9d2)),
        _ => ('panel_green', vm.Vector4.all(1)), // coast-farm (Half Moon Bay)
      };

  /// Abbreviates street suffixes cleanly like real California street blades.
  static String abbreviateStreet(String name) {
    final upper = name.trim().toUpperCase();
    return upper
        .replaceAll(RegExp(r'\bSTREET\b'), 'ST')
        .replaceAll(RegExp(r'\bAVENUE\b'), 'AVE')
        .replaceAll(RegExp(r'\bBOULEVARD\b'), 'BLVD')
        .replaceAll(RegExp(r'\bROAD\b'), 'RD')
        .replaceAll(RegExp(r'\bDRIVE\b'), 'DR')
        .replaceAll(RegExp(r'\bLANE\b'), 'LN')
        .replaceAll(RegExp(r'\bPLACE\b'), 'PL')
        .replaceAll(RegExp(r'\bCOURT\b'), 'CT');
  }

  /// Builds all street signs for one tile: STOP signs, city-styled corner &
  /// overhead street name signs, green City Limit signs, and destination
  /// junction signs with California route shields. Also emits solid [Post]
  /// collision posts for every placed sign post!
  Iterable<void> buildTileSigns({
    required Clearance clearance,
    required StreetGraph graph,
    required double Function(double x, double z) ground,
    required V3 origin,
    required Node midNode,
    required Blocks smallProps,
    required Blocks postProto,
    required List<MastArmSignAnchor> armSigns,
    required List<Post> solidPosts,
    required List<TownInfo> towns,
    required RoadLine? highway,
    required RoadFeatures? features,
  }) sync* {
    // Batch ALL sign faces for the tile into ONE single non-shadowing mesh!
    final midSigns = Blocks(textured: true, painted: true, capacity: 4096);
    final detailSigns = midSigns;
    final (panelKey, inkColor) = bladeStyle(graph.tile.town?.style);

    yield* planStreetSigns(
      clearance,
      graph,
      ground,
      towns,
      highway,
      features,
      solidPosts: solidPosts,
      drawPost: (post, width) => smallProps.stamp(
        postProto,
        V3(post.x, post.low, post.z) - origin,
        const V3(1, 0, 0),
        height: post.high - post.low,
        width: width,
      ),
      stop: (pos, faceToward) {
        final y = ground(pos.x, pos.z);
        final r = xzRight(faceToward * -1);
        final center = V3(
          pos.x - origin.x,
          y + 2.45 - origin.y,
          pos.z - origin.z,
        );
        drawTile(midSigns, 'stop', center, r, 0.76, 0.76);
      },
      blade: (corner, j) {
        final y = ground(corner.x, corner.z);

        final primary = abbreviateStreet(j.streetNames[0]);
        final cross = abbreviateStreet(j.streetNames[1]);
        final dir0 = j.arms.first.outDir;
        final dir1 = xzRight(dir0);

        for (final (idx, label, axis) in [
          (0, primary, dir0),
          (1, cross, dir1),
        ]) {
          final w = (label.length * 0.17 + 0.48).clamp(1.25, 2.45);
          const h = 0.36;
          final cPos = V3(
            corner.x - origin.x,
            y + 2.95 + idx * 0.39 - origin.y,
            corner.z - origin.z,
          );
          // Two-sided blade readable from 40 m in both directions.
          for (final sign in const [1.0, -1.0]) {
            final r = axis * sign;
            final n = r.cross(_up).unit;
            final face = cPos + n * 0.028;
            drawTile(detailSigns, panelKey, face, r, w, h);
            drawText(
              detailSigns,
              label,
              face,
              r,
              n,
              w - 0.18,
              0.21,
              color: inkColor,
            );
          }
        }
      },
      bus: (signPos, stop) {
        final y = ground(signPos.x, signPos.z);
        final center = V3(
          signPos.x - origin.x,
          y + 2.35 - origin.y,
          signPos.z - origin.z,
        );
        drawTile(detailSigns, 'bus_stop', center, stop.right, 0.38, 0.48);
      },
      city: (town, p, base) =>
          _drawCityLimitSign(midSigns, town, p, base, ground, origin),
      guide: (p, base, shield, line1, line2, arrowKey) =>
          _drawJunctionGuideSign(
            midSigns,
            p: p,
            base: base,
            shieldKey: shield,
            line1: line1,
            line2: line2,
            arrowKey: arrowKey,
            ground: ground,
            origin: origin,
          ),
    );
    // 3. Overhead street name signs mounted cleanly ABOVE each mast arm bar!
    //    Large high-contrast double-sided blades readable from 60-80 m.
    for (var ai = 0; ai < armSigns.length; ai++) {
      final anchor = armSigns[ai];
      if (ai % 12 == 11) yield null;
      final label = abbreviateStreet(anchor.label);
      if (label.isEmpty) continue;
      final w = (label.length * 0.27 + 0.85).clamp(2.1, 3.85);
      const h = 0.62;
      final pos = V3(
        anchor.worldPos.x - origin.x,
        anchor.worldPos.y - origin.y,
        anchor.worldPos.z - origin.z,
      );
      for (final side in const [1.0, -1.0]) {
        final r = anchor.armRight * side;
        final n = r.cross(_up).unit;
        final face = pos + n * 0.032;
        drawTile(midSigns, panelKey, face, r, w, h);
        drawText(midSigns, label, face, r, n, w - 0.32, 0.35, color: inkColor);
      }
    }
    yield null;

    if (!midSigns.empty) {
      midNode.add(
        Node(name: 'StreetSigns', mesh: Mesh(midSigns.mesh(), material))
          ..shadowCastingMode = ShadowCastingMode.off,
      );
    }
    yield null;
  }

  void _drawCityLimitSign(
    Blocks m,
    TownInfo town,
    RoadPoint p,
    V3 base,
    double Function(double x, double z) ground,
    V3 origin,
  ) {
    final y = ground(base.x, base.z);
    final name = town.name.toUpperCase();
    final hasPop = town.population > 0;
    final popText = hasPop ? 'POP ${_formatCommas(town.population)}' : '';
    final elevText = 'ELEV ${town.elevationFt} FT';

    final w = math.max(2.35, name.length * 0.165 + 0.65);
    final h = hasPop ? 1.28 : 0.96;
    final bottom = 2.15;
    final center = V3(
      base.x - origin.x,
      y + bottom + h * 0.5 - origin.y,
      base.z - origin.z,
    );
    final r = p.right;
    final n = r.cross(_up).unit;

    drawTile(m, 'panel_green', center, r, w, h);
    if (hasPop) {
      drawText(m, name, center + _up * 0.33, r, n, w - 0.32, 0.24);
      drawText(m, 'CITY LIMIT', center + _up * 0.08, r, n, w - 0.55, 0.14);
      drawText(m, popText, center - _up * 0.16, r, n, w - 0.45, 0.18);
      drawText(m, elevText, center - _up * 0.39, r, n, w - 0.55, 0.17);
    } else {
      drawText(m, name, center + _up * 0.20, r, n, w - 0.32, 0.24);
      drawText(m, elevText, center - _up * 0.18, r, n, w - 0.50, 0.18);
    }
  }

  void _drawJunctionGuideSign(
    Blocks m, {
    required RoadPoint p,
    required V3 base,
    required String? shieldKey,
    required String line1,
    required String line2,
    required String arrowKey,
    required double Function(double x, double z) ground,
    required V3 origin,
  }) {
    final y = ground(base.x, base.z);
    final maxChars = math.max(line1.length, line2.length);
    final w = math.max(
      2.95,
      maxChars * 0.145 + (shieldKey != null ? 1.25 : 0.8),
    );
    const h = 1.24;
    const bottom = 2.25;
    final center = V3(
      base.x - origin.x,
      y + bottom + h * 0.5 - origin.y,
      base.z - origin.z,
    );
    final r = p.right;
    final n = r.cross(_up).unit;

    drawTile(m, 'panel_green', center, r, w, h);
    if (shieldKey != null) {
      drawTile(
        m,
        shieldKey,
        center - r * (w * 0.35) + _up * 0.22 + n * 0.024,
        r,
        0.58,
        0.58,
      );
      drawText(m, line1, center + r * 0.28 + _up * 0.24, r, n, w * 0.62, 0.22);
    } else {
      drawText(m, line1, center + _up * 0.24, r, n, w - 0.4, 0.23);
    }
    drawText(m, line2, center - r * 0.18 - _up * 0.24, r, n, w * 0.72, 0.20);
    drawTile(
      m,
      arrowKey,
      center + r * (w * 0.38) - _up * 0.24 + n * 0.024,
      r,
      0.34,
      0.34,
    );
  }

  static String _formatCommas(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }
}
