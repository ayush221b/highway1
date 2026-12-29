import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A still illustration confined to the standalone preview. The game provides
/// its own live scene behind GameUi.
class DemoCoast extends CustomPainter {
  const DemoCoast();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 1600, size.height / 900);
    final random = math.Random(17);
    final paint = Paint();
    void shape(int color, List<Offset> points) {
      canvas.drawPath(
        Path()..addPolygon(points, true),
        paint..color = Color(color),
      );
    }

    void line(int color, double width, double x, double y, double u, double v) {
      canvas.drawLine(
        Offset(x, y),
        Offset(u, v),
        paint
          ..color = Color(color)
          ..strokeWidth = width,
      );
    }

    void oval(int color, double x, double y, double w, double h) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: w, height: h),
        paint..color = Color(color),
      );
    }

    // Clear sky, sea haze and banks of low cloud.
    void light(double top, double bottom, int a, int b) {
      for (var y = top; y < bottom; y += 3) {
        canvas.drawRect(
          Rect.fromLTWH(0, y, 1600, 4),
          paint
            ..color = Color.lerp(
              Color(a),
              Color(b),
              (y - top) / (bottom - top),
            )!,
        );
      }
    }

    light(0, 390, 0xff62adcf, 0xffffedce);
    oval(0xfffff6da, 1262, 223, 114, 114);
    shape(0xfff5f1dc, const [
      Offset(0, 144),
      Offset(84, 137),
      Offset(113, 129),
      Offset(228, 130),
      Offset(299, 141),
      Offset(358, 140),
      Offset(413, 145),
      Offset(678, 159),
      Offset(0, 155),
    ]);
    shape(0xfffdf5dd, const [
      Offset(828, 298),
      Offset(1000, 285),
      Offset(1118, 287),
      Offset(1195, 277),
      Offset(1350, 280),
      Offset(1418, 259),
      Offset(1495, 250),
      Offset(1531, 253),
      Offset(1600, 239),
      Offset(1600, 301),
    ]);
    shape(0xffebe7d5, const [
      Offset(1020, 309),
      Offset(1260, 291),
      Offset(1349, 295),
      Offset(1528, 273),
      Offset(1600, 274),
      Offset(1600, 307),
    ]);
    for (var i = 0; i < 36; i++) {
      final x = random.nextDouble() * 1600;
      final y = 312 + random.nextDouble() * 63;
      oval(
        0x90fff8e1,
        x,
        y,
        30 + random.nextDouble() * 260,
        1 + random.nextDouble() * 3,
      );
    }
    for (final (x, y, s) in const [
      (1068.0, 201.0, 1.0),
      (1014.0, 182.0, .65),
      (1098.0, 163.0, .72),
    ]) {
      shape(0xff425f68, [
        Offset(x - 16 * s, y - 5 * s),
        Offset(x - 5 * s, y - 3 * s),
        Offset(x, y),
        Offset(x + 5 * s, y - 4 * s),
        Offset(x + 14 * s, y - 5 * s),
        Offset(x + 7 * s, y - 2 * s),
        Offset(x, y + 4 * s),
        Offset(x - 6 * s, y - s),
      ]);
    }

    // Sun on the Pacific, with a few offshore rocks.
    light(390, 900, 0xff7fb1bb, 0xff126674);
    for (var i = 0; i < 1700; i++) {
      final x = 610 + random.nextDouble() * 1000;
      final y = 392 + random.nextDouble() * 430;
      final reflection =
          (x - 1262).abs() < random.nextDouble() * (68 + (y - 392) * .64);
      line(
        reflection
            ? 0xcffff6cf
            : i.isEven
            ? 0x66c9ebdc
            : 0x38255a6b,
        1 + (y - 392) / 250,
        x,
        y,
        x + random.nextDouble() * (y - 365) * .23,
        y,
      );
    }
    for (final (x, y, w) in const [
      (1490.0, 565.0, 80.0),
      (1425.0, 572.0, 21.0),
      (1225.0, 505.0, 47.0),
      (1335.0, 653.0, 65.0),
      (1551.0, 712.0, 152.0),
    ]) {
      oval(0xffb6deda, x, y, w * 1.65, w * .13);
      shape(0xff425a60, [
        Offset(x - w * .5, y),
        Offset(x - w * .3, y - w * .16),
        Offset(x - w * .2, y - w * .15),
        Offset(x - w * .12, y - w * .27),
        Offset(x + w * .14, y - w * .28),
        Offset(x + w * .5, y),
      ]);
      shape(0xff8e8980, [
        Offset(x - w * .12, y - w * .27),
        Offset(x + w * .14, y - w * .28),
        Offset(x + w * .5, y),
        Offset(x + w * .2, y),
      ]);
      oval(0xffe6f3de, x + w * .19, y + 1, w * .88, w * .038);
    }

    // Receding headlands.
    shape(0xffa4b7ac, const [
      Offset(0, 130),
      Offset(506, 218),
      Offset(625, 260),
      Offset(720, 252),
      Offset(750, 261),
      Offset(829, 257),
      Offset(913, 297),
      Offset(942, 293),
      Offset(1017, 321),
      Offset(1077, 334),
      Offset(1112, 350),
      Offset(1149, 353),
      Offset(1205, 382),
      Offset(1286, 395),
      Offset(0, 400),
    ]);
    shape(0xff829c95, const [
      Offset(0, 135),
      Offset(393, 175),
      Offset(572, 239),
      Offset(670, 249),
      Offset(741, 284),
      Offset(794, 301),
      Offset(820, 294),
      Offset(899, 326),
      Offset(973, 339),
      Offset(1085, 390),
      Offset(1146, 404),
      Offset(1154, 412),
      Offset(0, 420),
    ]);
    shape(0xff607d78, const [
      Offset(0, 112),
      Offset(357, 179),
      Offset(512, 226),
      Offset(604, 259),
      Offset(661, 266),
      Offset(708, 277),
      Offset(800, 342),
      Offset(864, 351),
      Offset(935, 380),
      Offset(987, 389),
      Offset(1030, 417),
      Offset(1049, 433),
      Offset(0, 435),
    ]);
    shape(0xff84906b, const [
      Offset(293, 201),
      Offset(512, 226),
      Offset(604, 259),
      Offset(661, 266),
      Offset(708, 277),
      Offset(745, 303),
      Offset(687, 294),
      Offset(725, 345),
      Offset(639, 298),
      Offset(551, 263),
    ]);
    shape(0xff486564, const [
      Offset(0, 89),
      Offset(303, 182),
      Offset(423, 242),
      Offset(466, 238),
      Offset(502, 251),
      Offset(596, 280),
      Offset(652, 316),
      Offset(756, 346),
      Offset(794, 379),
      Offset(849, 396),
      Offset(882, 422),
      Offset(932, 428),
      Offset(997, 478),
      Offset(0, 499),
    ]);
    shape(0xff999458, const [
      Offset(153, 165),
      Offset(335, 231),
      Offset(446, 255),
      Offset(509, 284),
      Offset(572, 288),
      Offset(671, 339),
      Offset(702, 373),
      Offset(612, 327),
      Offset(587, 341),
      Offset(516, 326),
      Offset(468, 351),
      Offset(293, 315),
    ]);
    shape(0xffbdab72, const [
      Offset(862, 396),
      Offset(935, 392),
      Offset(983, 396),
      Offset(1085, 419),
      Offset(1117, 442),
      Offset(1169, 451),
      Offset(1175, 469),
      Offset(1211, 481),
      Offset(1080, 480),
      Offset(981, 460),
    ]);
    shape(0xff58635a, const [
      Offset(888, 418),
      Offset(962, 412),
      Offset(1050, 427),
      Offset(1084, 452),
      Offset(1152, 463),
      Offset(1162, 480),
      Offset(1207, 482),
      Offset(1068, 499),
      Offset(924, 486),
    ]);
    shape(0xff777360, const [
      Offset(987, 422),
      Offset(1091, 447),
      Offset(1125, 457),
      Offset(1121, 469),
      Offset(1149, 481),
      Offset(1093, 476),
      Offset(1086, 460),
      Offset(1049, 454),
      Offset(1057, 469),
    ]);
    shape(0xffd4e3ce, const [
      Offset(1160, 480),
      Offset(1219, 482),
      Offset(1188, 483),
      Offset(1133, 494),
      Offset(1090, 491),
      Offset(1161, 487),
    ]);

    // Arch visible across the inlet.
    final arch = Path()
      ..moveTo(703, 424)
      ..lineTo(1004, 405)
      ..lineTo(1004, 497)
      ..lineTo(986, 497)
      ..cubicTo(971, 396, 765, 410, 729, 515)
      ..lineTo(703, 515)
      ..close();
    canvas.drawPath(arch, paint..color = const Color(0xffc0b59b));
    for (var i = 0; i <= 12; i++) {
      final t = i / 12;
      final x = 711 + t * 285;
      line(
        0xff67736c,
        8,
        x,
        433 - 19 * t,
        x,
        434 - 19 * t + 59 * math.pow(2 * t - 1, 2),
      );
    }
    line(0xffe4d3ac, 6, 695, 424, 1020, 403);
    for (final x in [734.0, 965.0]) {
      line(0xffe1ceb1, 9, x, 415 - (x - 734) * .065, x, 501);
    }

    // Near rock face and dry grass.
    shape(0xff364c43, const [
      Offset(0, 99),
      Offset(217, 143),
      Offset(294, 211),
      Offset(428, 264),
      Offset(539, 339),
      Offset(592, 347),
      Offset(668, 407),
      Offset(755, 441),
      Offset(809, 484),
      Offset(938, 510),
      Offset(1041, 529),
      Offset(1086, 565),
      Offset(1155, 605),
      Offset(1220, 686),
      Offset(1600, 793),
      Offset(1600, 900),
      Offset(0, 900),
    ]);
    shape(0xffa69254, const [
      Offset(0, 318),
      Offset(292, 301),
      Offset(471, 344),
      Offset(565, 399),
      Offset(638, 410),
      Offset(700, 448),
      Offset(773, 462),
      Offset(896, 494),
      Offset(949, 571),
      Offset(600, 516),
      Offset(0, 672),
    ]);
    shape(0xffd8ad61, const [
      Offset(0, 413),
      Offset(394, 420),
      Offset(557, 431),
      Offset(652, 442),
      Offset(757, 459),
      Offset(840, 495),
      Offset(960, 596),
      Offset(1050, 632),
      Offset(1600, 786),
      Offset(1600, 900),
      Offset(0, 900),
    ]);
    for (var i = 0; i < 1900; i++) {
      final x = random.nextDouble() * 1600;
      final y = 411 + x * x * .00015 + random.nextDouble() * 100;
      final w = 2 + random.nextDouble() * 18;
      oval(
        [0xff465738, 0xff797b43, 0xffaca14e, 0xffd79637][i % 4],
        x,
        y,
        w,
        w * .6,
      );
    }

    // The lane boundaries share one perspective curve.
    Offset road(double t, double lateral) {
      final y = 445 + 455 * t;
      final x = 625 + 402 * (1 - math.exp(-t * 9)) - 525 * t + 100 * t * t;
      return Offset(x + lateral * (9 + 776 * t), y);
    }

    void ribbon(double a, double b, int color) {
      final points = <Offset>[];
      for (final side in [a, b]) {
        for (var i = 0; i <= 120; i++) {
          final p = road(side == a ? i / 120 : 1 - i / 120, side);
          points.add(p);
        }
      }
      shape(color, points);
    }

    ribbon(-1.2, 1.22, 0xffac8960);
    ribbon(-1.12, 1.13, 0xff666765);
    ribbon(-.99, 1, 0xff585c5f);
    ribbon(.15, .37, 0x268c8580);
    ribbon(.68, .85, 0x248c8580);
    ribbon(-1, -.968, 0xfffdf2d6);
    ribbon(.97, 1, 0xfffff4d7);
    ribbon(-.047, -.016, 0xfff6be46);
    ribbon(.016, .047, 0xfff6be46);
    for (var i = 1; i <= 15; i++) {
      final t = 1 / (1 + i * .53);
      for (final side in [-.06, .06]) {
        final point = road(t, side);
        oval(0xffffe39d, point.dx, point.dy, 11 * t, 4 * t);
      }
    }
    // Shoulder barrier, converging with the white edge line.
    Offset rail(double t, double height) =>
        road(t, 1.17) - Offset(0, (t * 125 + 3) * height);
    for (var i = 44; i >= 0; i--) {
      final t = 1 / (1 + i * .32);
      final p = rail(t, 0), q = rail(t, 1.15);
      line(0xff3b453e, 45 * t, q.dx, q.dy, p.dx, p.dy);
      line(0xff9f8155, 13 * t, q.dx + 17 * t, q.dy, p.dx + 17 * t, p.dy);
      line(
        0xfffaf1cb,
        17 * t,
        q.dx - 7 * t,
        q.dy + 6 * t,
        q.dx - 7 * t,
        q.dy + 27 * t,
      );
    }
    for (final (color, h1, h2) in const [
      (0xff525b58, .92, .49),
      (0xffe7d5af, 1.0, .91),
      (0xffaaa795, .87, .76),
      (0xff98998b, .58, .51),
    ]) {
      final points = <Offset>[];
      for (final edge in [h1, h2]) {
        for (var i = 0; i <= 100; i++) {
          final point = rail(edge == h1 ? i / 100 : 1 - i / 100, edge);
          points.add(point);
        }
      }
      shape(color, points);
    }

    // Windswept cypress silhouettes in the near field.
    for (final (x, y, s) in const [
      (595.0, 439.0, .26),
      (492.0, 417.0, .55),
      (259.0, 433.0, .88),
      (73.0, 470.0, 1.32),
    ]) {
      shape(0xff323e34, [
        Offset(x - 15 * s, y),
        Offset(x - 35 * s, y - 110 * s),
        Offset(x - 81 * s, y - 189 * s),
        Offset(x - 24 * s, y - 141 * s),
        Offset(x - 4 * s, y - 237 * s),
        Offset(x + 9 * s, y - 141 * s),
        Offset(x + 86 * s, y - 178 * s),
        Offset(x + 7 * s, y - 102 * s),
        Offset(x + 22 * s, y),
      ]);
      for (var i = 0; i < 70; i++) {
        final dx = random.nextDouble() * 350 - 160;
        final dy = -236 + dx * dx * .0028 + random.nextDouble() * 42;
        oval(
          i < 50 ? 0xff233e33 : 0xff314a33,
          x + dx * s,
          y + dy * s,
          (36 + random.nextDouble() * 82) * s,
          (23 + random.nextDouble() * 41) * s,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(DemoCoast oldDelegate) => false;
}
