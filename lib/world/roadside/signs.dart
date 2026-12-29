import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import 'geometry.dart';
import 'placement.dart';

const _white = ui.Color(0xfffafbf5), _black = ui.Color(0xff141616);
const _green = ui.Color(0xff00603f), _yellow = ui.Color(0xffffbf00);

/// One mipmapped sheet. The upper five rows are complete sign faces. The
/// bottom rows carry type for variable place names, mileages and bridge plates.
class SignAtlas {
  SignAtlas._(this.material, this._tiles);
  final Material material;
  final Map<String, ui.Rect> _tiles;

  static Future<SignAtlas> bake({String letters = ''}) async {
    final pics = ui.PictureRecorder(), c = ui.Canvas(pics);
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
    ui.Paragraph paragraph(String s, double size, ui.Color color) {
      final b =
          ui.ParagraphBuilder(
              ui.ParagraphStyle(
                textDirection: ui.TextDirection.ltr,
                fontFamily: 'Overpass',
                fontWeight: ui.FontWeight.w700,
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
      c.scale(w / p.maxIntrinsicWidth, h / 88);
      c.drawParagraph(
        p,
        ui.Offset(-p.maxIntrinsicWidth / 2, 43 - p.alphabeticBaseline),
      );
      c.restore();
      p.dispose();
    }

    void panel(
      ui.Color fill,
      ui.Color edge, {
      double line = 5,
      double inset = 7,
    }) {
      ui.RRect box(double n) => ui.RRect.fromRectAndRadius(
        ui.Rect.fromLTRB(n, n, 256 - n, 256 - n),
        ui.Radius.circular(17 - n * .7),
      );
      c.drawRRect(box(0), ink(fill));
      c.drawRRect(
        box(inset),
        ink(edge)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = line,
      );
    }

    for (var i = 5; i <= 85; i += 5) {
      tile('limit$i', () {
        panel(_white, _black);
        words('SPEED', 128, 50, 188, 35, _black);
        words('LIMIT', 128, 97, 169, 35, _black);
        words('$i', 128, 181, i < 10 ? 75 : 162, 98, _black);
      });
    }
    for (var i = 5; i <= 65; i += 5) {
      tile('advisory$i', () {
        panel(_yellow, _black, line: 7, inset: 10);
        words('$i', 128, 95, i < 10 ? 80 : 175, 113, _black);
        words('MPH', 128, 201, 161, 51, _black);
      });
    }
    for (final left in [false, true]) {
      tile('curve$left', () {
        c.save();
        c.translate(128, 128);
        c.rotate(math.pi / 4);
        c.scale(.707);
        c.translate(-128, -128);
        panel(_yellow, _black, line: 6, inset: 8);
        c.restore();
        if (left) {
          c.translate(256, 0);
          c.scale(-1, 1);
        }
        c.drawPath(
          ui.Path()
            ..moveTo(113, 201)
            ..lineTo(113, 131)
            ..quadraticBezierTo(113, 97, 145, 78),
          ink(_black)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 22,
        );
        c.drawPath(
          ui.Path()
            ..moveTo(114, 66)
            ..lineTo(166, 62)
            ..lineTo(157, 116)
            ..lineTo(141, 85)
            ..close(),
          ink(_black),
        );
      });
      if (left) {
        // Brown, as signs to parks and beaches are.
        tile('beach', () {
          c.scale(1, 3.7);
          c.drawRect(
            const ui.Rect.fromLTWH(0, 0, 256, 69.2),
            ink(const ui.Color(0xff5a3a1f)),
          );
          c.drawRect(
            const ui.Rect.fromLTWH(3, 3, 250, 63.2),
            ink(_white)
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = 1.8,
          );
        });
        for (final (key, angle) in const [('ahead', -.25), ('turn', 0.0)]) {
          tile(key, () {
            c.translate(128, 128);
            c.rotate(angle * math.pi);
            c.drawPath(
              ui.Path()
                ..moveTo(-96, -21)
                ..lineTo(14, -21)
                ..lineTo(14, -70)
                ..lineTo(100, 0)
                ..lineTo(14, 70)
                ..lineTo(14, 21)
                ..lineTo(-96, 21)
                ..close(),
              ink(_white),
            );
          });
        }
      }
      tile('vista$left', () {
        c.scale(1, 3.2);
        c.drawRRect(
          ui.RRect.fromRectAndRadius(
            const ui.Rect.fromLTWH(0, 0, 256, 80),
            const ui.Radius.circular(6),
          ),
          ink(const ui.Color(0xff03498d)),
        );
        c.drawRRect(
          ui.RRect.fromRectAndRadius(
            const ui.Rect.fromLTWH(3, 3, 250, 74),
            const ui.Radius.circular(4),
          ),
          ink(_white)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 2.2,
        );
        words('VISTA POINT', left ? 152 : 104, 40, 165, 22, _white);
        if (left) {
          c.translate(256, 0);
          c.scale(-1, 1);
        }
        c.translate(220, 40);
        c.rotate(-math.pi / 4);
        c.drawPath(
          ui.Path()
            ..moveTo(-22, -4)
            ..lineTo(1, -4)
            ..lineTo(-3, -15)
            ..lineTo(22, 0)
            ..lineTo(-3, 15)
            ..lineTo(1, 4)
            ..lineTo(-22, 4)
            ..close(),
          ink(_white),
        );
      });
    }
    tile('shield', () {
      // Caltrans G28-2, independent green miner's spade.
      final path = ui.Path()
        ..moveTo(128, 248)
        ..cubicTo(56, 220, 8, 168, 8, 76)
        ..lineTo(8, 42)
        ..quadraticBezierTo(128, -21, 248, 42)
        ..lineTo(248, 76)
        ..cubicTo(248, 168, 200, 220, 128, 248)
        ..close();
      c.drawPath(path, ink(_green));
      c.drawPath(
        path,
        ink(_white)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 8,
      );
      words('CALIFORNIA', 128, 62, 201, 27, _white);
      words('1', 124, 150, 64, 110, _white);
    });
    tile('guide', () {
      c.scale(1, 3.2);
      c.drawRRect(
        ui.RRect.fromRectAndRadius(
          const ui.Rect.fromLTWH(0, 0, 256, 80),
          const ui.Radius.circular(6),
        ),
        ink(_green),
      );
      c.drawRRect(
        ui.RRect.fromRectAndRadius(
          const ui.Rect.fromLTWH(3, 3, 250, 74),
          const ui.Radius.circular(4),
        ),
        ink(_white)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.9,
      );
    });
    tile(
      'post',
      () => c.drawRect(const ui.Rect.fromLTWH(0, 0, 256, 256), ink(_white)),
    );
    assert(index <= 40, 'The letters start below the fifth row');
    final runes = {for (var i = 32; i < 256; i++) i, ...letters.runes, 0xfffd};
    var k = 0;
    for (final code in runes) {
      final s = String.fromCharCode(code);
      final p = paragraph(s, 52, _white);
      final x = (k % 32) * 64.0, y = 1280 + (k ~/ 32) * 76.0;
      tiles[s] = ui.Rect.fromLTWH(
        x + 2,
        y + 2,
        math.max(5, p.maxIntrinsicWidth + 2),
        72,
      );
      c.drawParagraph(p, ui.Offset(x + 3, y + 55 - p.alphabeticBaseline));
      p.dispose();
      k++;
    }
    final picture = pics.endRecording();
    // Once the page has drawn, toImage clips anything larger than the window,
    // so draw the sheet in small squares and join their pixels.
    const wide = 2048, part = 256;
    final tall =
        (math.max(2048, 1280 + (k / 32).ceil() * 76) / part).ceil() * part;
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
    return SignAtlas._(
      UnlitMaterial(colorTexture: texture)..alphaMode = AlphaMode.mask,
      tiles,
    );
  }

  void draw(
    RoadSign sign,
    Blocks m,
    Copies copies,
    Mesh post,
    V3 origin,
    double Function(double, double) ground,
  ) {
    final p = sign.road, r = p.right;
    final small = sign.kind == SignKind.postmile;
    final curve = sign.kind == SignKind.curve;
    final bottom = small
        ? .38
        : p.kind == RoadKind.town
        ? 2.14
        : 1.53;
    final centre =
        sign.base -
        origin +
        up * (bottom + sign.height / 2 + (curve ? .65 : 0));
    for (final x in signPosts(sign)) {
      final top =
          centre +
          r * x +
          p.forward * .063 +
          up * (sign.height * (curve ? .21 : .34));
      final y =
          math.min(
            ground(top.x + origin.x, top.z + origin.z) - origin.y,
            sign.base.y - origin.y,
          ) -
          .3;
      copies.put(
        post,
        V3(top.x, y, top.z),
        r,
        height: top.y - y,
        width: small ? .6 : 1,
      );
    }
    void rect(String key, V3 at, double w, double h) {
      final uv = _tiles[key]!;
      final x = r * (w * .5), y = up * (h * .5);
      m.quad(
        at - x - y,
        at + x - y,
        at + x + y,
        at - x + y,
        u0: uv.left,
        u1: uv.right,
        v0: uv.bottom,
        v1: uv.top,
      );
    }

    void text(String s, double y, double w, double h, {double x = 0}) {
      final keys = s.runes.map(String.fromCharCode).toList();
      ui.Rect glyph(String key) => _tiles[key] ?? _tiles['�']!;
      final total = keys.fold(0.0, (a, k) => a + glyph(k).width);
      final scale = math.min(w / total, h * 2048 / 37);
      var dx = x - total * scale * .5;
      for (final k in keys) {
        final width = glyph(k).width * scale;
        if (k != ' ') {
          rect(
            _tiles.containsKey(k) ? k : '�',
            centre + r * (dx + width * .5) + up * y + sign.normal * .009,
            width,
            h * 72 / 37,
          );
        }
        dx += width;
      }
    }

    final key = switch (sign.kind) {
      SignKind.limit => 'limit${(sign.value / 5).round().clamp(1, 17) * 5}',
      SignKind.shield => 'shield',
      SignKind.curve => 'curve${sign.left}',
      SignKind.vista => 'vista${sign.left}',
      SignKind.postmile => 'post',
      SignKind.beach => 'beach',
      _ => 'guide',
    };
    m.color = vm.Vector4.all(1);
    rect(key, centre, sign.width, sign.height);
    if (curve) {
      rect('advisory${sign.value.clamp(5, 65)}', centre - up * .984, .61, .61);
    } else if (small) {
      m.color = linearColor(0x17191a);
      text('1', .261, .13, .092);
      if (sign.label.isNotEmpty) text(sign.label, .156, .175, .068);
      final s = sign.second;
      for (var i = 0; i < s.length; i++) {
        text(s[i], .058 - i * .36 / (s.length - 1), .15, .056);
      }
    } else if (sign.kind == SignKind.guide) {
      void line(String label, double y) {
        final split = label.lastIndexOf('  ');
        text(label.substring(0, split), y, sign.width - .87, .222, x: -.225);
        text(
          label.substring(split + 2),
          y,
          .525,
          .222,
          x: sign.width / 2 - .445,
        );
      }

      line(sign.label, sign.second.isEmpty ? 0 : .219);
      if (sign.second.isNotEmpty) line(sign.second, -.219);
    } else if (sign.kind == SignKind.beach) {
      text(sign.label, 0, sign.width - .95, .235, x: -.3);
      rect(
        sign.value == 1 ? 'turn' : 'ahead',
        centre + r * (sign.width / 2 - .40) + sign.normal * .009,
        .52,
        .52,
      );
    } else if (sign.kind == SignKind.bridge) {
      text(sign.label, 0, sign.width - .29, .207);
    }
  }
}

Iterable<void> buildSigns(
  SignAtlas atlas,
  List<RoadSign> signs,
  V3 origin,
  double Function(double, double) ground,
  Node into,
  Copies copies,
  Mesh post,
) sync* {
  final m = Blocks(textured: true, painted: true);
  for (final sign in signs) {
    yield null;
    atlas.draw(sign, m, copies, post, origin, ground);
    yield null;
  }
  attach(into, m, atlas.material, 'Signs', shadow: false);
  yield null;
}
