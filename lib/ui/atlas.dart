part of 'game_ui.dart';

/// Cartographic palette matched to California road atlases and [Coast].
abstract final class _AtlasColors {
  static const ocean = Color(0xffb8d3dd);
  static const shoreline = Color(0xff5b8999);
  static const land = Color(0xfff1ede1);
  static const creek = Color(0xff84b0bf);
  static const sideRoad = Color(0xffffffff);
  static const sideRoadCasing = Color(0xffc8c1b3);
  static const arterial = Color(0xfffff9eb);
  static const arterialCasing = Color(0xffaba291);
  static const waterLabel = Color(0xff4a7686);
}

/// Renders the real vector + shaded-relief California Highway 1 atlas.
/// Used in all three places: full-screen atlas, rotating corner map, and
/// the shorter-days travel scene.
class AtlasPainter extends CustomPainter {
  AtlasPainter({
    this.places,
    required this.atlas,
    required this.relief,
    required this.centerX,
    required this.centerZ,
    required this.metresPerPixel,
    this.rotation = 0,
    this.carX,
    this.carZ,
    this.carHeading = math.pi,
    this.routeFromS,
    this.routeToS,
    this.visited = const {},
    this.selectedPlaceName,
    this.storyGoalS,
    this.storyGoalTitle,
    this.showLabels = true,
    this.showLandmarks = true,
    this.showSideRoads = true,
    this.cornerMode = false,
    this.road,
    this.fallbackS = 0,
  });

  final List<TripPlace>? places;
  final Map<Rect, TripPlace> _targets = {};
  TripPlace? hitPlace(Offset pt) {
    for (final entry in _targets.entries) {
      if (entry.key.contains(pt)) return entry.value;
    }
    return null;
  }

  final AtlasData? atlas;
  final ui.Image? relief;
  final double centerX, centerZ, metresPerPixel, rotation;
  final double? carX, carZ;
  final double carHeading;
  final double? routeFromS, routeToS;
  final Set<String> visited;
  final String? selectedPlaceName;
  final double? storyGoalS;
  final String? storyGoalTitle;
  final bool showLabels, showLandmarks, showSideRoads, cornerMode;
  final RoadModel? road;
  final double fallbackS;

  Offset worldToScreen(double x, double z, Size size) {
    final dx = (x - centerX) / metresPerPixel;
    final dz = (z - centerZ) / metresPerPixel;
    final cx = size.width * 0.5;
    final cy = cornerMode ? size.height * 0.68 : size.height * 0.5;
    if (rotation == 0) return Offset(cx + dx, cy + dz);
    final c = math.cos(rotation), s = math.sin(rotation);
    return Offset(cx + dx * c - dz * s, cy + dx * s + dz * c);
  }

  @override
  void paint(Canvas canvas, Size size) {
    _targets.clear();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(_AtlasColors.ocean, BlendMode.src);

    final a = atlas;
    if (a == null) {
      _paintFallback(canvas, size);
      canvas.restore();
      return;
    }

    final origin = Offset(
      size.width * 0.5,
      cornerMode ? size.height * 0.68 : size.height * 0.5,
    );
    final scale = 1.0 / metresPerPixel;

    // World-space transform for geometry and relief raster.
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    if (rotation != 0) canvas.rotate(rotation);
    canvas.scale(scale, scale);
    canvas.translate(-centerX, -centerZ);

    final fine = metresPerPixel < 48;
    final large = size.width >= 1800;
    final stops = places ?? a.places;
    final diagM =
        math.sqrt(size.width * size.width + size.height * size.height) *
        metresPerPixel *
        0.75;

    // 1. Seamless inland California paper base (so ultrawide viewports never
    //    show ocean east of the relief raster), then shaded relief + forest.
    canvas.drawColor(_AtlasColors.land, BlendMode.src);
    if (relief != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        relief!.width.toDouble(),
        relief!.height.toDouble(),
      );
      final dst = Rect.fromLTRB(a.minX, a.minZ, a.maxX, a.maxZ);
      canvas.drawImageRect(
        relief!,
        src,
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }

    // 2. Razor-sharp vector ocean/bay mask + islands (even-odd punches islands
    //    out so shaded relief shows on Angel Island, Alcatraz, Alameda, etc.).
    //    In corner mode, stride distant coastline vertices so rendering stays < 0.3 ms.
    final coast = fine ? a.coastFine : a.coastCoarse;
    final islands = fine ? a.islandsFine : a.islandsCoarse;
    if (coast.length >= 4) {
      final nearPad = diagM + 6000;
      final waterPath = Path()..fillType = PathFillType.evenOdd;
      final shorePath = Path();
      waterPath.moveTo(coast[0], coast[1]);
      shorePath.moveTo(coast[0], coast[1]);
      var lastX = coast[0], lastZ = coast[1];
      for (var i = 2; i < coast.length; i += 2) {
        final x = coast[i], z = coast[i + 1];
        if (cornerMode) {
          final near =
              (x - centerX).abs() < nearPad && (z - centerZ).abs() < nearPad;
          if (!near &&
              (x - lastX).abs() + (z - lastZ).abs() < 4000 &&
              i < coast.length - 2) {
            continue;
          }
        }
        waterPath.lineTo(x, z);
        shorePath.lineTo(x, z);
        lastX = x;
        lastZ = z;
      }
      // Close west/north/south so Pacific Ocean fills cleanly on ultrawide.
      waterPath
        ..lineTo(a.maxX + 60000, a.maxZ + 350000)
        ..lineTo(a.minX - 900000, a.maxZ + 350000)
        ..lineTo(a.minX - 900000, a.minZ - 350000)
        ..lineTo(coast[0], a.minZ - 350000)
        ..close();

      for (final isl in islands) {
        if (isl.length < 6) continue;
        if (cornerMode &&
            ((isl[0] - centerX).abs() > nearPad + 12000 ||
                (isl[1] - centerZ).abs() > nearPad + 12000)) {
          continue;
        }
        waterPath.moveTo(isl[0], isl[1]);
        shorePath.moveTo(isl[0], isl[1]);
        for (var i = 2; i < isl.length; i += 2) {
          waterPath.lineTo(isl[i], isl[i + 1]);
          shorePath.lineTo(isl[i], isl[i + 1]);
        }
        waterPath.close();
        shorePath.close();
      }
      canvas.drawPath(waterPath, Paint()..color = _AtlasColors.ocean);

      // Crisp coastal shoreline stroke.
      canvas.drawPath(
        shorePath,
        Paint()
          ..color = _AtlasColors.shoreline
          ..style = PaintingStyle.stroke
          ..strokeWidth = (cornerMode ? 1.5 : 1.15) * metresPerPixel
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 3. Creeks & streams.
    if (metresPerPixel < 75 && a.creeks.isNotEmpty) {
      final creekPaint = Paint()
        ..color = _AtlasColors.creek
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * metresPerPixel
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final creekPath = Path();
      for (final c in a.creeks) {
        if (c.length < 4) continue;
        creekPath.moveTo(c[0], c[1]);
        for (var i = 2; i < c.length; i += 2) {
          creekPath.lineTo(c[i], c[i + 1]);
        }
      }
      canvas.drawPath(creekPath, creekPaint);
    }

    // 4. Real side roads near towns (visible when zoomed in or in corner map).
    if (showSideRoads && metresPerPixel < 42) {
      final minorPath = Path();
      final majorPath = Path();
      final showLocal = metresPerPixel < 18;
      for (final sr in a.sideRoadsInBox(
        centerX - diagM,
        centerZ - diagM,
        centerX + diagM,
        centerZ + diagM,
      )) {
        if (!showLocal && sr.widthClass < 2) continue;
        final pts = sr.points;
        if (pts.length < 4) continue;
        final target = sr.widthClass >= 2 ? majorPath : minorPath;
        target.moveTo(pts[0], pts[1]);
        for (var i = 2; i < pts.length; i += 2) {
          target.lineTo(pts[i], pts[i + 1]);
        }
      }
      if (showLocal) {
        final localW = (cornerMode ? 2.4 : 1.8) * metresPerPixel;
        canvas.drawPath(
          minorPath,
          Paint()
            ..color = _AtlasColors.sideRoadCasing
            ..style = PaintingStyle.stroke
            ..strokeWidth = localW + 1.0 * metresPerPixel
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawPath(
          minorPath,
          Paint()
            ..color = _AtlasColors.sideRoad
            ..style = PaintingStyle.stroke
            ..strokeWidth = localW
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
      final majorW = (cornerMode ? 3.8 : 2.6) * metresPerPixel;
      canvas.drawPath(
        majorPath,
        Paint()
          ..color = _AtlasColors.arterialCasing
          ..style = PaintingStyle.stroke
          ..strokeWidth = majorW + 1.4 * metresPerPixel
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        majorPath,
        Paint()
          ..color = _AtlasColors.arterial
          ..style = PaintingStyle.stroke
          ..strokeWidth = majorW
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 5. Highway 1 bold (white atlas casing + California green stroke).
    //    Windowed around the car in corner mode to keep per-frame vertices tiny.
    final hw = fine ? a.highwayFine : a.highwayCoarse;
    final hwMinS = cornerMode ? fallbackS - diagM * 2.2 : -1e9;
    final hwMaxS = cornerMode ? fallbackS + diagM * 2.2 : 1e9;
    if (hw.length >= 6) {
      final hwPath = Path();
      var started = false;
      for (var i = 0; i < hw.length; i += 3) {
        final ps = hw[i + 2];
        if (ps < hwMinS) continue;
        if (ps > hwMaxS) break;
        if (!started) {
          hwPath.moveTo(hw[i], hw[i + 1]);
          started = true;
        } else {
          hwPath.lineTo(hw[i], hw[i + 1]);
        }
      }
      final stroke =
          (cornerMode
              ? 5.6
              : large
              ? 6.0
              : 4.0) *
          metresPerPixel;
      canvas.drawPath(
        hwPath,
        Paint()
          ..color = Coast.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke + (cornerMode ? 3.0 : 2.2) * metresPerPixel
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      final ink = Paint()
        ..color = cornerMode ? Coast.sign : Coast.muted
        ..style = PaintingStyle.stroke
        ..strokeWidth = cornerMode ? stroke : stroke * .65
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(hwPath, ink);
      if (!cornerMode) {
        final scenic = Path();
        final byName = {for (final p in stops) p.name: p.s};
        for (final (first, last) in const [
          ('Vista Point', 'Pigeon Point'),
          ('Carmel-by-the-Sea', 'McWay Falls'),
        ]) {
          final from = byName[first], to = byName[last];
          if (from == null || to == null) continue;
          final begin = a.worldAtS(from), end = a.worldAtS(to);
          scenic.moveTo(begin.x, begin.z);
          for (var i = 0; i < hw.length; i += 3) {
            if (hw[i + 2] <= from) continue;
            if (hw[i + 2] >= to) break;
            scenic.lineTo(hw[i], hw[i + 1]);
          }
          scenic.lineTo(end.x, end.z);
        }
        canvas.drawPath(
          scenic,
          ink
            ..color = Coast.white
            ..strokeWidth = stroke * 2.3,
        );
        canvas.drawPath(
          scenic,
          ink
            ..color = Coast.sign
            ..strokeWidth = stroke * 1.55,
        );
      }
    }

    // 6. Active navigation route / travel line (works southbound & northbound!).
    if (routeFromS != null && routeToS != null && hw.length >= 6) {
      final sLo = math.max(math.min(routeFromS!, routeToS!), hwMinS);
      final sHi = math.min(math.max(routeFromS!, routeToS!), hwMaxS);
      if (sHi - sLo > 5) {
        final routePath = Path();
        final pStart = a.worldAtS(sLo);
        routePath.moveTo(pStart.x, pStart.z);
        for (var i = 0; i < hw.length; i += 3) {
          final ps = hw[i + 2];
          if (ps <= sLo) continue;
          if (ps >= sHi) break;
          routePath.lineTo(hw[i], hw[i + 1]);
        }
        final pEnd = a.worldAtS(sHi);
        routePath.lineTo(pEnd.x, pEnd.z);

        final rStroke =
            (cornerMode
                ? 6.6
                : large
                ? 7.0
                : 5.0) *
            metresPerPixel;
        canvas.drawPath(
          routePath,
          Paint()
            ..color = Coast.ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = rStroke + 3.2 * metresPerPixel
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawPath(
          routePath,
          Paint()
            ..color = Coast.yellow
            ..style = PaintingStyle.stroke
            ..strokeWidth = rStroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }

    canvas.restore(); // Back to upright screen pixels!

    // 7. Screen-space ocean/bay names (full atlas only; positioned cleanly away from coast labels).
    final usedRects = <Rect>[
      if (carX != null && carZ != null)
        Rect.fromCircle(center: worldToScreen(carX!, carZ!, size), radius: 16),
      if (!cornerMode) Rect.fromLTWH(size.width - 68, 0, 68, 205),
    ];
    if (showLabels && !cornerMode) {
      _paintWaterLabel(canvas, size, 'Pacific Ocean', 32000, -48000, usedRects);
      if (metresPerPixel < 260) {
        _paintWaterLabel(
          canvas,
          size,
          'San Francisco Bay',
          53300,
          -188450,
          usedRects,
        );
        _paintWaterLabel(
          canvas,
          size,
          'Monterey Bay',
          96000,
          -83000,
          usedRects,
        );
      }
    }

    // Reserve the rectangles for symbols that were actually drawn.
    final icons = <String>{};
    if (showLandmarks && !cornerMode) {
      for (final lm in a.landmarks) {
        final pt = worldToScreen(lm.x, lm.z, size);
        if (pt.dx < -30 ||
            pt.dx > size.width + 30 ||
            pt.dy < -30 ||
            pt.dy > size.height + 30) {
          continue;
        }
        final symbol = Rect.fromCircle(center: pt, radius: large ? 21 : 15);
        if (lm.name != selectedPlaceName &&
            usedRects.any((r) => r.overlaps(symbol))) {
          continue;
        }
        icons.add(lm.name);
        canvas.save();
        canvas.translate(pt.dx, pt.dy);
        canvas.scale(large ? 2 : 1.45);
        _paintLandmarkIcon(
          canvas,
          Offset.zero,
          lm.name == 'Golden Gate Bridge' ? 11 : lm.icon,
        );
        canvas.restore();
        usedRects.add(symbol);
      }
    }

    // 9. Story chapter goal pin.
    if (storyGoalS != null) {
      final gp = a.worldAtS(storyGoalS!);
      final pt = worldToScreen(gp.x, gp.z, size);
      if (pt.dx > -24 &&
          pt.dx < size.width + 24 &&
          pt.dy > -24 &&
          pt.dy < size.height + 24) {
        _paintGoalPin(canvas, pt, Coast.yellow, Coast.ink);
        usedRects.add(Rect.fromLTWH(pt.dx - 10, pt.dy - 24, 20, 24));
      }
    }

    // 10. Place pins & carefully placed non-overlapping labels.
    if (showLabels || !cornerMode) {
      final sortedPlaces = List<TripPlace>.of(stops)
        ..sort((x, y) {
          final selX = x.name == selectedPlaceName ? 10 : 0;
          final selY = y.name == selectedPlaceName ? 10 : 0;
          return (selY + y.priority).compareTo(selX + x.priority);
        });

      for (final p in sortedPlaces) {
        final pt = worldToScreen(p.x, p.z, size);
        if (pt.dx < -20 ||
            pt.dx > size.width + 20 ||
            pt.dy < -20 ||
            pt.dy > size.height + 20) {
          continue;
        }
        final isSelected = p.name == selectedPlaceName;
        final isVisited = visited.contains(p.name);
        final minPriority = cornerMode
            ? (metresPerPixel < 16 ? 1 : 2)
            : (metresPerPixel > 155
                  ? 3
                  : metresPerPixel > 65
                  ? 2
                  : 1);
        if (!isSelected && p.priority < minPriority) continue;

        final hasIcon = icons.contains(p.name);
        // The car at Vista Point sits beside the Headlands pin. Keep
        // that label even when the arrow takes the place of the marker.
        final underCar =
            carX != null &&
            carZ != null &&
            (worldToScreen(carX!, carZ!, size) - pt).distance < 23;
        if (!hasIcon &&
            !isSelected &&
            !(underCar && p.priority >= 2 && !cornerMode) &&
            usedRects.any(
              (r) => r.overlaps(Rect.fromCircle(center: pt, radius: 7)),
            )) {
          continue;
        }
        if (!cornerMode) _targets[Rect.fromCircle(center: pt, radius: 16)] = p;
        // Place dot marker.
        final radius = hasIcon
            ? (large ? 21.0 : 15.0)
            : isSelected
            ? 7.5
            : p.priority >= 3
            ? 5.0
            : 3.8;
        if (hasIcon && isSelected) {
          canvas.drawCircle(
            pt,
            radius,
            Paint()
              ..color = Coast.yellow
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4,
          );
        }
        if (!hasIcon) {
          canvas.drawCircle(
            pt,
            radius + 1.8,
            Paint()..color = isSelected ? Coast.ink : Coast.white,
          );
          canvas.drawCircle(
            pt,
            radius,
            Paint()
              ..color = isSelected
                  ? Coast.yellow
                  : isVisited
                  ? Coast.sign
                  : Coast.white,
          );
          if (!isVisited && !isSelected) {
            canvas.drawCircle(
              pt,
              radius,
              Paint()
                ..color = Coast.muted
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.6,
            );
          }
        }
        if (!hasIcon) {
          usedRects.add(Rect.fromCircle(center: pt, radius: radius));
        }
        if (!showLabels) continue;
        final fontSize = cornerMode
            ? (size.width > 300 ? 16.0 : 12.0)
            : isSelected || p.priority >= 3
            ? (large
                  ? 26.0
                  : size.width < 500
                  ? 16.0
                  : 18.0)
            : large
            ? 21.0
            : 16.0;
        final tp = TextPainter(
          text: TextSpan(
            text: p.name,
            style: _type(
              fontSize,
              color: isSelected
                  ? Coast.ink
                  : isVisited
                  ? Coast.sign
                  : Coast.ink,
              weight: isSelected || p.priority >= 3
                  ? FontWeight.w700
                  : FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();

        // Give the road room beneath horizontal labels in rotated views.
        final step = underCar ? 32.0 : radius + 9;
        final above = Offset(pt.dx - tp.width * .5, pt.dy - step - tp.height);
        final below = Offset(pt.dx - tp.width * .5, pt.dy + step);
        final candidates = [
          // Leave the bay to the east for Alcatraz.
          if (rotation == 0 && p.name == 'Golden Gate Bridge')
            Offset(pt.dx - step - tp.width, pt.dy - tp.height * .5),
          if (rotation != 0) ...[
            above,
            below,
            // Leave room for names near either end of a rotated coast.
            if (tp.width < size.width - 24)
              for (final y in [above.dy, below.dy])
                Offset(above.dx.clamp(12.0, size.width - tp.width - 12), y),
          ],
          Offset(pt.dx + step, pt.dy - tp.height * .5),
          Offset(pt.dx - step - tp.width, pt.dy - tp.height * .5),
          if (rotation == 0) ...[above, below],
          for (final x in [pt.dx + step, pt.dx - step - tp.width]) ...[
            Offset(x, pt.dy - step - tp.height),
            Offset(x, pt.dy + step),
          ],
        ];
        Offset? chosen;
        for (final pos in candidates) {
          final rect = (pos & tp.size).inflate(5);
          if (rect.left < 6 ||
              rect.top < 6 ||
              rect.right > size.width - 6 ||
              rect.bottom > size.height - 6) {
            continue;
          }
          if (!usedRects.any((r) => r.overlaps(rect))) {
            chosen = pos;
            usedRects.add(rect);
            break;
          }
        }
        if (chosen != null) {
          // Crisp light atlas halo behind text for legibility over hillshade.
          final halo = TextPainter(
            text: TextSpan(
              text: p.name,
              style:
                  _type(
                    fontSize,
                    weight: isSelected || p.priority >= 3
                        ? FontWeight.w700
                        : FontWeight.w600,
                  ).copyWith(
                    foreground: Paint()
                      ..style = PaintingStyle.stroke
                      ..strokeWidth = 3.2
                      ..strokeJoin = StrokeJoin.round
                      ..color = const Color(0xeef5f2eb),
                  ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          halo.paint(canvas, chosen);
          tp.paint(canvas, chosen);
          if (!cornerMode) _targets[(chosen & tp.size).inflate(4)] = p;
        }
      }
    }

    // 11. Car marker (upright directional arrow).
    if (carX != null && carZ != null) {
      final pt = worldToScreen(carX!, carZ!, size);
      _paintCarArrow(
        canvas,
        pt,
        carHeading + rotation,
        cornerMode ? 1.05 : 0.95,
      );
    }

    canvas.restore();
  }

  void _paintWaterLabel(
    Canvas canvas,
    Size size,
    String text,
    double x,
    double z,
    List<Rect> usedRects,
  ) {
    final pt = worldToScreen(x, z, size);
    if (pt.dx < 0 || pt.dx > size.width || pt.dy < 0 || pt.dy > size.height) {
      return;
    }
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: _type(
          size.width > 1800 ? 26 : 16,
          color: _AtlasColors.waterLabel,
          weight: FontWeight.w600,
        ).copyWith(fontStyle: FontStyle.italic, height: 1.25),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();
    final pos = pt - Offset(tp.width * 0.5, tp.height * 0.5);
    final box = (pos & tp.size).inflate(4);
    if (box.left < 0 ||
        box.top < 0 ||
        box.right > size.width ||
        box.bottom > size.height ||
        usedRects.any((r) => r.overlaps(box))) {
      return;
    }
    usedRects.add(box);
    tp.paint(canvas, pos);
  }

  void _paintLandmarkIcon(Canvas canvas, Offset pt, int icon) {
    if (icon == 0) return;
    final bg = Paint()..color = const Color(0xeef6f3ec);
    final stroke = Paint()
      ..color = Coast.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawCircle(pt, 9, bg);
    canvas.drawCircle(
      pt,
      9,
      Paint()
        ..color = Coast.sign
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
    canvas.save();
    canvas.translate(pt.dx, pt.dy);
    switch (icon) {
      case 11: // Golden Gate suspension span
        stroke.color = const Color(0xffad3723);
        canvas.drawPath(
          Path()
            ..moveTo(-6, 2)
            ..lineTo(6, 2)
            ..moveTo(-3, 4)
            ..lineTo(-3, -4)
            ..quadraticBezierTo(0, 3, 3, -4)
            ..lineTo(3, 4)
            ..moveTo(-6, 1)
            ..lineTo(-3, -4)
            ..moveTo(3, -4)
            ..lineTo(6, 1),
          stroke,
        );
      case 1: // Bridge arch / towers
        canvas.drawPath(
          Path()
            ..moveTo(-5.5, 2)
            ..lineTo(5.5, 2)
            ..moveTo(-4, 4)
            ..quadraticBezierTo(0, -4.5, 4, 4)
            ..moveTo(-4, 2)
            ..lineTo(-4, -3)
            ..moveTo(4, 2)
            ..lineTo(4, -3),
          stroke,
        );
      case 2: // Lighthouse
        canvas.drawPath(
          Path()
            ..moveTo(-2.5, 4.5)
            ..lineTo(-1.3, -3.5)
            ..lineTo(1.3, -3.5)
            ..lineTo(2.5, 4.5)
            ..close()
            ..moveTo(-4.5, -3.5)
            ..lineTo(-2.5, -3.5)
            ..moveTo(2.5, -3.5)
            ..lineTo(4.5, -3.5),
          stroke,
        );
      case 3: // Tunnel portal
        canvas.drawPath(
          Path()
            ..moveTo(-4.5, 4)
            ..lineTo(-4.5, -1)
            ..quadraticBezierTo(0, -5.5, 4.5, -1)
            ..lineTo(4.5, 4),
          stroke,
        );
      case 4: // Sutro Tower
        canvas.drawPath(
          Path()
            ..moveTo(-3.5, 4.5)
            ..lineTo(0, -4.5)
            ..lineTo(3.5, 4.5)
            ..moveTo(0, -4.5)
            ..lineTo(0, 4.5)
            ..moveTo(-2.5, 0)
            ..lineTo(2.5, 0),
          stroke,
        );
      case 5: // Coaster waves
        canvas.drawPath(
          Path()
            ..moveTo(-5.5, 3)
            ..quadraticBezierTo(-2.8, -4.5, 0, 1)
            ..quadraticBezierTo(2.8, -3, 5.5, 3)
            ..moveTo(-5.5, 4)
            ..lineTo(5.5, 4),
          stroke,
        );
      case 6: // Moss Landing twin stacks
        canvas.drawPath(
          Path()
            ..moveTo(-3, 4.5)
            ..lineTo(-2.5, -4)
            ..moveTo(2.5, 4.5)
            ..lineTo(2, -4)
            ..moveTo(-5, 4.5)
            ..lineTo(5, 4.5),
          stroke,
        );
      case 7: // Waterfall
        canvas.drawPath(
          Path()
            ..moveTo(-5, -3)
            ..lineTo(-1, -3)
            ..lineTo(-1, 4)
            ..moveTo(1.5, -3)
            ..lineTo(1.5, 4)
            ..moveTo(-2, 4.5)
            ..quadraticBezierTo(1, 2.8, 4.5, 4.5),
          stroke,
        );
      case 8: // Hearst Castle twin towers
        canvas.drawPath(
          Path()
            ..moveTo(-5, 4)
            ..lineTo(-5, -3)
            ..lineTo(-2.5, -3)
            ..lineTo(-2.5, 0)
            ..lineTo(2.5, 0)
            ..lineTo(2.5, -3)
            ..lineTo(5, -3)
            ..lineTo(5, 4)
            ..close(),
          stroke,
        );
      case 9: // Cypress / Redwood tree
        canvas.drawPath(
          Path()
            ..moveTo(0, 4.5)
            ..lineTo(0, -4)
            ..moveTo(-3.5, 1.5)
            ..lineTo(0, -4)
            ..lineTo(3.5, 1.5),
          stroke,
        );
      default: // Harbor anchor
        canvas.drawPath(
          Path()
            ..moveTo(0, -4)
            ..lineTo(0, 4)
            ..moveTo(-3, -1.5)
            ..lineTo(3, -1.5)
            ..moveTo(-4, 1.5)
            ..quadraticBezierTo(0, 5.5, 4, 1.5),
          stroke,
        );
    }
    canvas.restore();
  }

  void _paintGoalPin(Canvas canvas, Offset pt, Color fill, Color border) {
    final pin = Path()
      ..moveTo(pt.dx, pt.dy)
      ..lineTo(pt.dx - 7, pt.dy - 14)
      ..arcToPoint(
        Offset(pt.dx + 7, pt.dy - 14),
        radius: const Radius.circular(8),
      )
      ..close();
    canvas.drawPath(
      pin,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(pin, Paint()..color = fill);
    canvas.drawCircle(Offset(pt.dx, pt.dy - 14), 2.5, Paint()..color = border);
  }

  void _paintCarArrow(Canvas canvas, Offset pt, double angle, double scale) {
    canvas.save();
    canvas.translate(pt.dx, pt.dy);
    canvas.rotate(angle);
    canvas.scale(scale);
    final marker = Path()
      ..moveTo(0, -11)
      ..lineTo(8, 8)
      ..lineTo(0, 4)
      ..lineTo(-8, 8)
      ..close();
    canvas.drawPath(
      marker,
      Paint()
        ..color = Coast.ink
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 4.2,
    );
    canvas.drawPath(marker, Paint()..color = Coast.yellow);
    canvas.restore();
  }

  /// Renders a real coast-and-road fallback when binary atlas assets have not
  /// yet loaded (e.g. headless widget tests), so the map is never an empty box.
  void _paintFallback(Canvas canvas, Size size) {
    final car = Offset(size.width * 0.5, size.height * 0.68);
    // Split west (Pacific Ocean) and east (California coast land).
    final land = Path()
      ..moveTo(size.width * 0.34, 0)
      ..quadraticBezierTo(
        size.width * 0.30,
        size.height * 0.5,
        size.width * 0.38,
        size.height,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(land, Paint()..color = _AtlasColors.land);
    canvas.drawPath(
      Path()
        ..moveTo(size.width * 0.34, 0)
        ..quadraticBezierTo(
          size.width * 0.30,
          size.height * 0.5,
          size.width * 0.38,
          size.height,
        ),
      Paint()
        ..color = _AtlasColors.shoreline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final path = Path();
    final r = road;
    final here = r?.at(fallbackS.clamp(0, r.length).toDouble());
    for (var i = -18; i <= 36; i++) {
      final sample = fallbackS + i * 22.0;
      final Offset pt;
      if (r != null && here != null) {
        final delta =
            r.at(sample.clamp(0, r.length).toDouble()).position - here.position;
        final ahead = delta.dot(here.forward);
        final right = delta.dot(here.right);
        pt = car + Offset(right, -ahead) * (size.height / 750);
      } else {
        pt =
            car +
            Offset(
              (math.sin(sample / 160) - math.sin(fallbackS / 160)) *
                  size.width *
                  0.14,
              -i * size.height / 42,
            );
      }
      if (i == -18) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = Coast.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7.5
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = routeFromS != null ? Coast.yellow : Coast.sign
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.6
        ..strokeJoin = StrokeJoin.round,
    );
    _paintCarArrow(canvas, car, 0, 1.0);
  }

  @override
  bool shouldRepaint(AtlasPainter old) =>
      !cornerMode ||
      old.atlas != atlas ||
      old.relief != relief ||
      (old.centerX - centerX).abs() > 0.5 ||
      (old.centerZ - centerZ).abs() > 0.5 ||
      (old.metresPerPixel - metresPerPixel).abs() > 0.05 ||
      (old.rotation - rotation).abs() > 0.005 ||
      old.carX != carX ||
      old.carZ != carZ ||
      (old.carHeading - carHeading).abs() > 0.01 ||
      old.routeFromS != routeFromS ||
      old.routeToS != routeToS ||
      old.visited.length != visited.length ||
      old.selectedPlaceName != selectedPlaceName ||
      old.storyGoalS != storyGoalS ||
      old.fallbackS != fallbackS;
}

/// Slim whole-coast progress bar: San Francisco to Hearst Castle with the
/// ten stretches, miles driven, and places found. Shown on pause, in the
/// atlas, and at arrivals (never permanently on the driving HUD).
class CoastProgressBar extends StatelessWidget {
  const CoastProgressBar({
    super.key,
    required this.model,
    this.dark = false,
    this.compact = false,
  });

  final GameUiModel model;
  final bool dark, compact;

  @override
  Widget build(BuildContext context) {
    final len = math.max(1.0, model.length);
    final fraction = (model.s / len).clamp(0.0, 1.0);
    final dest = model.destination;
    final destFraction = dest == null ? null : (dest.s / len).clamp(0.0, 1.0);
    final stretches = model.navigator.stretches;
    final currentStretch = model.navigator.stretchAt(model.s);
    final metric = model.settings.units == Units.metric;
    final driven = _distance(model.s, metric);
    final found = model.visitedPlaces.length;
    final total = model.tripPlaces.length;
    final fg = dark ? Coast.white : Coast.ink;
    final sub = dark ? Coast.faded : Coast.muted;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                currentStretch.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _type(
                  compact ? 13 : 17,
                  color: fg,
                  weight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '$driven  ·  $found of $total places',
              style: _type(compact ? 12.5 : 16, color: sub),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 16,
          child: CustomPaint(
            painter: _CoastLinePainter(
              fraction: fraction,
              destFraction: destFraction,
              stretches: stretches,
              totalLength: len,
              visitedFractions: [
                for (final p in model.tripPlaces)
                  if (model.visitedPlaces.contains(p.name))
                    (p.s / len).clamp(0.0, 1.0),
              ],
              dark: dark,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              model.places.first.name,
              style: _type(compact ? 12 : 16, color: sub),
            ),
            Text(
              '${currentStretch.index + 1} of 10',
              style: _type(compact ? 12 : 16, color: sub),
            ),
            Text('Hearst Castle', style: _type(compact ? 12 : 16, color: sub)),
          ],
        ),
      ],
    );
  }
}

class _CoastLinePainter extends CustomPainter {
  const _CoastLinePainter({
    required this.fraction,
    required this.destFraction,
    required this.stretches,
    required this.totalLength,
    required this.visitedFractions,
    required this.dark,
  });

  final double fraction, totalLength;
  final double? destFraction;
  final List<CoastStretch> stretches;
  final List<double> visitedFractions;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    final left = 6.0, right = size.width - 6.0;
    final span = math.max(1.0, right - left);
    double xOf(double f) => left + f.clamp(0.0, 1.0) * span;

    // Base slim line.
    canvas.drawLine(
      Offset(left, cy),
      Offset(right, cy),
      Paint()
        ..color = dark ? const Color(0xff385e64) : Coast.line
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );

    // Ten stretch ticks.
    final tickPaint = Paint()
      ..color = dark ? const Color(0xff5b878c) : Coast.muted
      ..strokeWidth = 1.2;
    for (final st in stretches) {
      final tx = xOf(st.startS / totalLength);
      canvas.drawLine(Offset(tx, cy - 4.5), Offset(tx, cy + 4.5), tickPaint);
    }

    // Active route segment if navigating.
    if (destFraction != null) {
      canvas.drawLine(
        Offset(xOf(fraction), cy),
        Offset(xOf(destFraction!), cy),
        Paint()
          ..color = Coast.yellow
          ..strokeWidth = 3.5
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        Offset(xOf(destFraction!), cy),
        4,
        Paint()..color = Coast.yellow,
      );
    }

    // Visited places marked along the coast.
    final dotColor = dark ? Coast.faded : Coast.sign;
    for (final vf in visitedFractions) {
      canvas.drawCircle(Offset(xOf(vf), cy), 2.5, Paint()..color = dotColor);
    }

    // Current car position.
    final cx = xOf(fraction);
    canvas.drawCircle(
      Offset(cx, cy),
      6.5,
      Paint()..color = dark ? Coast.ink : Coast.white,
    );
    canvas.drawCircle(Offset(cx, cy), 4.8, Paint()..color = Coast.yellow);
  }

  @override
  bool shouldRepaint(_CoastLinePainter old) =>
      (old.fraction - fraction).abs() > 0.001 ||
      old.destFraction != destFraction ||
      old.visitedFractions.length != visitedFractions.length ||
      old.dark != dark;
}

/// Use the saved frame when available. Older saves and the place picker
/// share the game's postcard for the nearest stop.
class PlaceThumbnail extends StatelessWidget {
  const PlaceThumbnail({
    super.key,
    required this.placeName,
    this.pictureDataUrl,
    this.width = 96,
    this.height = 54,
    this.radius = 6,
  });

  final String placeName;
  final String? pictureDataUrl;
  final double width, height, radius;

  @override
  Widget build(BuildContext context) {
    final slug = TripPlace.slugify(placeName);
    Widget inner;
    final bytes = _decodeDataUrl(pictureDataUrl);
    if (bytes != null) {
      inner = Image.memory(
        bytes,
        width: width,
        height: height,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _assetOrFallback(slug),
      );
    } else {
      inner = _assetOrFallback(slug);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(width: width, height: height, child: inner),
    );
  }

  Widget _assetOrFallback(String slug) {
    if (slug.isEmpty) return _fallback();
    return Image.asset(
      'assets/atlas/places/$slug.jpg',
      width: width,
      height: height,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => _fallback(),
    );
  }

  Widget _fallback() => ColoredBox(
    color: Coast.ink,
    child: Center(
      child: Icon(
        Icons.terrain,
        color: Coast.faded,
        size: height.isFinite ? height * 0.48 : 48,
      ),
    ),
  );

  static Uint8List? _decodeDataUrl(String? url) {
    if (url == null) return null;
    final comma = url.indexOf(',');
    if (comma < 0) return null;
    try {
      return base64Decode(url.substring(comma + 1));
    } catch (_) {
      return null;
    }
  }
}

/// Full-screen interactive California Highway 1 Road Atlas (opened via M or
/// tapping the corner map).
class _AtlasScreen extends StatefulWidget {
  const _AtlasScreen(this.model);
  final GameUiModel model;

  @override
  State<_AtlasScreen> createState() => _AtlasScreenState();
}

/// Fit the road, including its bends, rather than the raster's bounding box.
/// The compass rotates with the page. All names stay upright.
typedef _Frame = ({Offset center, double mpp, double angle});

Offset _rotate(Offset p, double angle) {
  final c = math.cos(angle), s = math.sin(angle);
  return Offset(p.dx * c - p.dy * s, p.dy * c + p.dx * s);
}

_Frame _fit(AtlasData atlas, Size size, double from, double to) {
  final lo = math.min(from, to), hi = math.max(from, to);
  final start = atlas.worldAtS(lo), end = atlas.worldAtS(hi);
  final axis = Offset(end.x - start.x, end.z - start.z);
  final angle = size.aspectRatio > 1.25 ? .17 - axis.direction : 0.0;
  var bounds = Rect.fromPoints(
    _rotate(Offset(start.x, start.z), angle),
    _rotate(Offset(end.x, end.z), angle),
  );
  final road = atlas.highwayCoarse;
  for (var i = 0; i < road.length; i += 3) {
    if (road[i + 2] < lo) continue;
    if (road[i + 2] > hi) break;
    bounds = bounds.expandToInclude(
      _rotate(Offset(road[i], road[i + 1]), angle) & Size.zero,
    );
  }
  final pad = math.min(size.shortestSide * .18, 100.0);
  final scale = math.max(
    bounds.width / math.max(1, size.width - pad * 2.6),
    bounds.height / math.max(1, size.height - pad * 2),
  );
  return (
    center: _rotate(bounds.center, -angle),
    mpp: math.max(4.0, scale),
    angle: angle,
  );
}

enum _Region { local, north, south, all }

class _AtlasScreenState extends State<_AtlasScreen>
    with SingleTickerProviderStateMixin {
  GameUiModel get m => widget.model;
  TripPlace? get chapterGoal =>
      m.journey.leg == null ? null : m.tripPlaceNamed(m.guidance.targetName);
  late TripPlace selected;
  _Region region = _Region.local;
  bool listing = false;
  Size viewport = Size.zero;
  late _Frame frame;
  double dragScale = 1;
  Offset lastFocal = Offset.zero;

  final _mapNode = FocusNode(), _row = FocusNode(), _go = FocusNode();
  late final _HeldKeys _keys;

  static final _left = {LogicalKeyboardKey.keyA},
      _right = {LogicalKeyboardKey.keyD},
      _up = {LogicalKeyboardKey.keyW},
      _down = {LogicalKeyboardKey.keyS};

  @override
  void dispose() {
    _keys.dispose();
    for (final n in [_mapNode, _row, _go, _nearby]) {
      n.dispose();
    }
    super.dispose();
  }

  /// The map's own keys. They work wherever the selection is.
  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (_keys.key(e)) return KeyEventResult.handled;
    if (e is! KeyDownEvent ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed) {
      return KeyEventResult.ignored;
    }
    switch (e.logicalKey) {
      case LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1:
        _region(_Region.north);
      case LogicalKeyboardKey.digit2 || LogicalKeyboardKey.numpad2:
        _region(_Region.south);
      case LogicalKeyboardKey.digit3 || LogicalKeyboardKey.numpad3:
        _region(_Region.all);
      case LogicalKeyboardKey.keyC:
        _toCar();
      case LogicalKeyboardKey.keyL:
        _list(!listing);
      case LogicalKeyboardKey.escape || LogicalKeyboardKey.backspace
          when listing:
        _list(false);
      default:
        return KeyEventResult.ignored;
    }
    m.input = 'keys';
    return KeyEventResult.handled;
  }

  void _list(bool open) {
    m.log?.event('map_places', {'open': open});
    setState(() => listing = open);
    _then(() {
      if (open && _row.context != null) {
        unawaited(Scrollable.ensureVisible(_row.context!, alignment: .4));
      }
      if (!m.touch) (open ? _row : _mapNode).requestFocus();
    });
  }

  void _then(VoidCallback act) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) act();
      });

  /// Steps along the road to the next place. The map stays where it is until
  /// the place would leave the picture.
  bool _step(bool south) {
    final all = m.tripPlaces, i = all.indexOf(selected) + (south ? 1 : -1);
    if (i < 0 || i >= all.length) return false;
    final p = all[i];
    final at =
        _rotate(Offset(p.x, p.z) - frame.center, frame.angle) / frame.mpp +
        viewport.center(Offset.zero);
    final keep = EdgeInsets.symmetric(
      horizontal: viewport.width * .12,
      vertical: viewport.height * .14,
    ).deflateRect(Offset.zero & viewport);
    setState(() {
      selected = p;
      if (!keep.contains(at)) {
        frame = (center: Offset(p.x, p.z), mpp: frame.mpp, angle: frame.angle);
      }
    });
    m.onSelected?.call('Map: ${p.name}');
    return true;
  }

  void _toCar() {
    final car = m.carPlace, size = viewport;
    _region(_Region.local);
    if (size.isEmpty) return;
    _frame(size);
    if (car == null) return;
    frame = (center: Offset(car.x, car.z), mpp: frame.mpp, angle: 0);
  }

  @override
  void initState() {
    super.initState();
    _keys = _HeldKeys(
      this,
      {
        for (final k in [_left, _right, _up, _down, _plus, _minus]) ...k,
      },
      (held, dt) {
        if (viewport.isEmpty) return;
        final by = Offset(held(_right) - held(_left), held(_down) - held(_up));
        frame = (
          center:
              frame.center +
              _rotate(by, -frame.angle) *
                  (frame.mpp * viewport.shortestSide * .9 * dt),
          mpp: frame.mpp,
          angle: frame.angle,
        );
        _zoom(math.exp((held(_minus) - held(_plus)) * 1.6 * dt));
      },
    );
    final gap = m.navigator.crossing(
      m.s,
      m.guidance.headingSouth,
      m.destination,
    );
    selected =
        chapterGoal ??
        gap ??
        m.destination ??
        m.tripPlaces.firstWhere(
          (p) => p.s > m.s + 500 && p.priority == 3,
          orElse: () => m.tripPlaces.last,
        );
  }

  void _focus(TripPlace p) {
    m.log?.event('map_place', {'place': p.name});
    setState(() {
      listing = false;
      selected = p;
      region = _Region.local;
      viewport = Size.zero;
    });
    if (m.input == 'keys' && !_adjacent) _then(_go.requestFocus);
  }

  /// Walking down the neighbours keeps the selection on them.
  bool get _adjacent => _nearby.hasFocus;
  final _nearby = FocusNode(skipTraversal: true, canRequestFocus: false);

  void _region(_Region value) {
    m.log?.event('map_region', {'region': value.name});
    setState(() {
      region = value;
      viewport = Size.zero;
      listing = false;
      selected = switch (value) {
        _Region.north => m.tripPlaceNamed('Golden Gate Bridge')!,
        _Region.south => m.tripPlaceNamed('Bixby Creek Bridge')!,
        _Region.all => chapterGoal ?? m.destination ?? selected,
        _Region.local => m.tripPlaces.reduce(
          (a, b) => (a.s - m.s).abs() <= (b.s - m.s).abs() ? a : b,
        ),
      };
    });
  }

  void _frame(Size size) {
    if (size == viewport) return;
    viewport = size;
    final a = m.atlas;
    if (a == null) {
      frame = (center: Offset.zero, mpp: 12, angle: 0);
      return;
    }
    final p = selected;
    final start = a.worldAtS(p.s);
    final onRoad = Offset(start.x, start.z);
    final pin = Offset(p.x, p.z);
    final inBay = p.s <= m.route.placeNamed('Lake Street').s;
    final center = inBay ? m.tripPlaceNamed('Golden Gate Bridge')! : p;
    final localCenter = inBay
        ? Offset(center.x + (size.width < 500 ? 0 : 1000), center.z + 500)
        : (onRoad + pin) / 2;
    final height = inBay ? 13800.0 : 22000.0;
    frame = switch (region) {
      _Region.local when p == chapterGoal => _fit(
        a,
        size,
        m.journey.leg!.start,
        m.journey.leg!.end,
      ),
      _Region.local when m.navigator.preferMap(m.s, p.s) => _fit(
        a,
        size,
        m.s,
        p.s,
      ),
      _Region.local => (
        center: localCenter,
        mpp: math.max(
          height / size.height,
          (inBay ? 15000.0 : 11000.0) / size.width,
        ),
        angle: 0.0,
      ),
      _Region.north => _fit(a, size, 0, m.navigator.pigeon!.s),
      _Region.south => _fit(
        a,
        size,
        m.navigator.carmel!.s,
        m.route.placeNamed('McWay Falls').s,
      ),
      _Region.all => _fit(a, size, 0, m.length),
    };
  }

  void _zoom(double factor, {Offset? focal}) {
    final scale = (frame.mpp * factor)
        .clamp(1.5, math.max(800.0, frame.mpp))
        .toDouble();
    final at =
        (focal ?? viewport.center(Offset.zero)) - viewport.center(Offset.zero);
    setState(
      () => frame = (
        center: _nearRoad(
          frame.center + _rotate(at, -frame.angle) * (frame.mpp - scale),
          scale,
        ),
        mpp: scale,
        angle: frame.angle,
      ),
    );
  }

  /// Keeps some of the road in the picture, so nobody is left looking at sea.
  Offset _nearRoad(Offset center, double mpp) {
    final road = m.atlas?.highwayCoarse;
    if (road == null || road.length < 3) return center;
    var near = Offset(road[0], road[1]);
    for (var i = 3; i < road.length; i += 3) {
      final p = Offset(road[i], road[i + 1]);
      if ((p - center).distanceSquared < (near - center).distanceSquared) {
        near = p;
      }
    }
    final away = center - near, most = viewport.shortestSide * .42 * mpp;
    return away.distance <= most ? center : near + away / away.distance * most;
  }

  /// The map with its arrow keys, outlined while they are its own.
  Widget _map() => _Rank(
    0,
    hover: false,
    name: 'Map: ${selected.name}',
    child: Actions(
      actions: {
        _Arrow: CallbackAction<_Arrow>(onInvoke: (a) => _step(a.onward)),
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            m.log?.event('map_place', {'place': selected.name});
            _go.requestFocus();
            return null;
          },
        ),
      },
      child: Focus(
        focusNode: _mapNode,
        child: Builder(
          builder: (context) => DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Focus.of(context).hasPrimaryFocus
                  ? Border.all(color: Coast.yellow, width: 4)
                  : null,
            ),
            child: _chart(),
          ),
        ),
      ),
    ),
  );

  Widget _chart() => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      _frame(size);
      final car = m.carPlace;
      final leg = m.journey.leg;
      final route = leg?.end ?? m.destination?.s;
      final painter = AtlasPainter(
        atlas: m.atlas,
        relief: m.atlasRelief,
        places: m.tripPlaces,
        centerX: frame.center.dx,
        centerZ: frame.center.dy,
        metresPerPixel: frame.mpp,
        rotation: frame.angle,
        carX: car?.x,
        carZ: car?.z,
        carHeading: m.carHeading,
        routeFromS: route == null ? null : m.s,
        routeToS: route,
        visited: m.visitedPlaces,
        selectedPlaceName: selected.name,
        storyGoalS: leg?.end,
        road: m.road,
        fallbackS: m.s,
      );
      Widget tool(IconData icon, String label, VoidCallback action) =>
          IconButton(
            icon: Icon(icon),
            tooltip: label,
            onPressed: action,
            style: _button(padding: EdgeInsets.zero),
          );
      return Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                _zoom(
                  e.scrollDelta.dy > 0 ? 1.18 : 0.85,
                  focal: e.localPosition,
                );
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) {
                final name = painter.hitPlace(d.localPosition);
                if (name != null) _focus(name);
              },
              onScaleStart: (d) {
                dragScale = frame.mpp;
                lastFocal = d.localFocalPoint;
              },
              onScaleUpdate: (d) {
                final delta = d.localFocalPoint - lastFocal;
                lastFocal = d.localFocalPoint;
                _zoom(dragScale / frame.mpp / d.scale, focal: lastFocal);
                frame = (
                  center: _nearRoad(
                    frame.center - _rotate(delta, -frame.angle) * frame.mpp,
                    frame.mpp,
                  ),
                  mpp: frame.mpp,
                  angle: frame.angle,
                );
              },
              child: CustomPaint(painter: painter, size: size),
            ),
          ),
          Positioned(
            right: 12,
            top: 12,
            // Buttons of their own, not part of the map they lie on.
            child: _Rank(
              1,
              child: Actions(
                actions: {
                  _Arrow: CallbackAction<_Arrow>(onInvoke: (_) => false),
                },
                child: Material(
                  color: Coast.white,
                  borderRadius: BorderRadius.circular(6),
                  child: Column(
                    children: [
                      if (frame.angle != 0)
                        Transform.rotate(
                          angle: frame.angle,
                          child: const Padding(
                            padding: EdgeInsets.all(8),
                            child: Icon(
                              Icons.navigation,
                              color: Coast.sign,
                              semanticLabel: 'North',
                            ),
                          ),
                        ),
                      tool(Icons.add, 'Zoom in', () => _zoom(.7)),
                      tool(Icons.remove, 'Zoom out', () => _zoom(1.4)),
                      tool(Icons.my_location, 'Center on car', _toCar),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (!m.touch && size.width >= 700 && size.height >= 420)
            const Positioned(left: 14, bottom: 14, child: _MapKeys()),
          if (leg != null)
            Positioned(
              top: 12,
              left: 12,
              right: 72,
              child: Align(
                alignment: Alignment.topLeft,
                child: _Plate(
                  color: Coast.ink,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      'Chapter ${m.journey.index + 1}  ·  ${leg.aim}',
                      style: _type(16, color: Coast.white),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final phone = size.width < 720;
    final short = size.height < 560;
    final large = size.width >= 2400;
    final inset = large ? 24.0 : 12.0;
    final small = phone || short;
    Widget area(_Region r, String label, String key) => TextButton(
      style: _button(
        dark: region != r,
        fill: region == r ? Coast.white : null,
        size: small
            ? 15
            : large
            ? 23
            : 17,
        padding: EdgeInsets.symmetric(horizontal: small ? 8 : 16),
      ),
      onPressed: () => _region(r),
      child: _named(label, key),
    );
    final regions = Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        area(
          _Region.north,
          small ? 'Golden Gate' : 'Golden Gate to Pigeon Point',
          '1',
        ),
        area(_Region.south, small ? 'Big Sur' : 'Carmel to McWay Falls', '2'),
        area(_Region.all, 'Whole coast', '3'),
      ],
    );
    final header = ColoredBox(
      color: Coast.sign,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: phone ? 4 : inset,
                vertical: small
                    ? 0
                    : large
                    ? 16
                    : 8,
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: m.back,
                    style: _button(dark: true, padding: EdgeInsets.zero),
                    icon: const Icon(Icons.arrow_back, semanticLabel: 'Back'),
                  ),
                  if (!phone) ...[
                    _Shield(large ? 52 : 34),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(
                      size.width < 460 ? 'Atlas' : 'Highway 1 Atlas',
                      maxLines: 1,
                      style: _type(
                        small
                            ? 20
                            : large
                            ? 34
                            : 24,
                        color: Coast.white,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (!phone) regions,
                  if (!small) const Spacer(),
                  if (m.destination != null && m.journey.leg == null)
                    TextButton(
                      onPressed: () => setState(m.clearDestination),
                      style: _button(dark: true, size: large ? 21 : 16),
                      child: const Text('Clear route'),
                    ),
                  TextButton(
                    style: _button(
                      dark: true,
                      fill: Coast.ink,
                      size: large ? 21 : 16,
                    ),
                    onPressed: () => _list(!listing),
                    child: _named(listing ? 'Back to map' : 'Places', 'L'),
                  ),
                ],
              ),
            ),
            if (phone) regions,
          ],
        ),
      ),
    );
    final list = _AtlasPlaceList(
      model: m,
      selected: selected,
      row: _row,
      onSelect: _focus,
    );
    final details = _PlaceDetails(
      model: m,
      place: selected,
      go: _go,
      nearby: _nearby,
      onSelect: _focus,
    );
    final progress = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: inset,
        vertical: short ? 4 : 10,
      ),
      child: CoastProgressBar(model: m, compact: small),
    );
    final page = ColoredBox(
      color: Coast.white,
      child: Column(
        children: [
          header,
          Expanded(
            child: phone
                ? (listing
                      ? list
                      : Column(
                          children: [
                            Expanded(child: _map()),
                            details,
                          ],
                        ))
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _map()),
                      SizedBox(
                        width: short ? 314 : (size.width * .30).clamp(374, 820),
                        child: listing
                            ? list
                            : Column(
                                children: [
                                  Expanded(
                                    child: SingleChildScrollView(
                                      child: details,
                                    ),
                                  ),
                                  if (!short) progress,
                                ],
                              ),
                      ),
                    ],
                  ),
          ),
          if (phone) progress,
          if (short && !phone) progress,
        ],
      ),
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _key,
      child: page,
    );
  }

  /// A button's name, and the key that does the same.
  Widget _named(String label, String key) =>
      m.touch || MediaQuery.sizeOf(context).width < 1200
      ? Text(label)
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label),
            const SizedBox(width: 10),
            Opacity(opacity: .7, child: Text(key)),
          ],
        );
}

/// What the keyboard does on the map.
class _MapKeys extends StatelessWidget {
  const _MapKeys();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: _Plate(
      color: Coast.ink,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, (key, does)) in const [
              ('Arrows', 'next place'),
              ('Enter', 'choose'),
              ('W A S D', 'move'),
              ('+ −', 'zoom'),
              ('C', 'your car'),
            ].indexed) ...[
              if (i > 0) const SizedBox(width: 20),
              Text(key, style: _type(16, color: Coast.white)),
              const SizedBox(width: 6),
              Text(
                does,
                style: _type(16, color: Coast.faded, weight: FontWeight.w400),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _AtlasPlaceList extends StatelessWidget {
  const _AtlasPlaceList({
    required this.model,
    required this.selected,
    required this.row,
    required this.onSelect,
  });

  final GameUiModel model;
  final TripPlace? selected;

  /// Belongs to the line of the [selected] place.
  final FocusNode row;
  final ValueChanged<TripPlace> onSelect;

  @override
  Widget build(BuildContext context) {
    final metric = model.settings.units == Units.metric;
    return Material(
      color: Coast.white,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: Coast.ink,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(
                '${model.visitedPlaces.length} of ${model.tripPlaces.length} places found',
                style: _type(17, color: Coast.white),
              ),
            ),
          ),
          Expanded(
            // Every line exists from the start, so the arrow keys can reach
            // the ones out of sight.
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(6),
              child: Column(
                children: [
                  for (final (i, p) in model.tripPlaces.indexed) ...[
                    if (i > 0) const Divider(height: 1, color: Coast.line),
                    _line(context, p, metric),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(BuildContext context, TripPlace p, bool metric) {
    final visited = model.visitedPlaces.contains(p.name);
    final active = selected?.name == p.name;
    final dist = (p.s - model.s).abs();
    final dir = p.s >= model.s ? 'S' : 'N';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: TextButton(
        focusNode: active ? row : null,
        style: _button(
          fill: active ? Coast.mist : null,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        ),
        onPressed: () => onSelect(p),
        child: Row(
          children: [
            PlaceThumbnail(placeName: p.name, width: 68, height: 44, radius: 4),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _type(16, weight: FontWeight.w700),
                        ),
                      ),
                      if (visited)
                        const Icon(
                          Icons.check_circle,
                          size: 16,
                          color: Coast.sign,
                          semanticLabel: 'Visited',
                        ),
                    ],
                  ),
                  if (p.description.isNotEmpty &&
                      MediaQuery.sizeOf(context).width > 1000)
                    Text(
                      p.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: _type(
                        16,
                        color: Coast.muted,
                        weight: FontWeight.w400,
                      ),
                    ),
                  Text(
                    '${formatDistance(dist, metric: metric)} $dir',
                    style: _type(16, color: Coast.sign),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaceDetails extends StatelessWidget {
  const _PlaceDetails({
    required this.model,
    required this.place,
    required this.go,
    required this.nearby,
    required this.onSelect,
  });

  /// The first way of travelling there, and the group of neighbours.
  final FocusNode go, nearby;
  final ValueChanged<TripPlace> onSelect;
  final GameUiModel model;
  final TripPlace place;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final large = size.width >= 2400;
    final small = size.height < 560 || size.width < 720;
    final metric = model.settings.units == Units.metric;
    final distance = (place.s - model.s).abs();
    final time = formatDuration(
      model.navigator.estimateSeconds(model.s, place.s),
    );
    final direction = place.s >= model.s ? 'south' : 'north';
    final detail = distance < 50
        ? (place.view ? 'In view from here' : 'You’re here')
        : '${place.view ? 'Seen from the road, ' : ''}'
              '${formatDistance(distance, metric: metric)} $direction  ·  $time';
    final pad = large
        ? 32.0
        : small
        ? 12.0
        : 20.0;
    final index = model.tripPlaces.indexOf(place);
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          place.name,
          style: _type(
            large
                ? 38
                : small
                ? 20
                : 28,
            weight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          detail,
          style: _type(
            large
                ? 24
                : small
                ? 15
                : 18,
            color: Coast.sign,
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!small)
          AspectRatio(
            aspectRatio: large ? 16 / 9 : 2.1,
            child: PlaceThumbnail(
              placeName: place.name,
              width: double.infinity,
              height: double.infinity,
              radius: 0,
            ),
          ),
        Padding(
          padding: EdgeInsets.all(pad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (small)
                Row(
                  children: [
                    PlaceThumbnail(
                      placeName: place.name,
                      width: 94,
                      height: 62,
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: info),
                  ],
                )
              else
                info,
              if (place.description.isNotEmpty) ...[
                SizedBox(height: pad * .6),
                Text(
                  place.description,
                  style: _type(
                    large
                        ? 24
                        : small
                        ? 15
                        : 18,
                    color: Coast.muted,
                    weight: FontWeight.w500,
                  ),
                ),
              ],
              SizedBox(height: pad),
              _TravelActions(model: model, place: place, first: go),
              if (!small) ...[
                SizedBox(height: pad),
                const Divider(color: Coast.line, height: 1),
                Focus(
                  focusNode: nearby,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final i in [
                        if (large) index - 2,
                        index - 1,
                        index + 1,
                        if (large) index + 2,
                        if (large) index + 3,
                      ])
                        if (i >= 0 && i < model.tripPlaces.length)
                          _AdjacentPlace(
                            // Pressing "next" again goes on to the one after.
                            key: ValueKey(i - index),
                            place: model.tripPlaces[i],
                            previous: i < index,
                            away: (model.tripPlaces[i].s - model.s).abs(),
                            metric: metric,
                            onSelect: onSelect,
                          ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AdjacentPlace extends StatelessWidget {
  const _AdjacentPlace({
    super.key,
    required this.place,
    required this.previous,
    required this.away,
    required this.metric,
    required this.onSelect,
  });

  /// Metres of road between it and the car.
  final double away;
  final ValueChanged<TripPlace> onSelect;
  final TripPlace place;
  final bool previous, metric;
  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.sizeOf(context).width >= 2400;
    return TextButton(
      onPressed: () => onSelect(place),
      style: _button(
        padding: EdgeInsets.symmetric(vertical: large ? 18 : 10, horizontal: 4),
      ),
      child: Row(
        children: [
          PlaceThumbnail(
            placeName: place.name,
            width: large ? 144 : 74,
            height: large ? 81 : 46,
          ),
          const SizedBox(width: 14),
          Expanded(child: Text(place.name, style: _type(large ? 23 : 17))),
          if (large)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(
                formatDistance(away, metric: metric),
                style: _type(19, color: Coast.muted),
              ),
            ),
          Icon(
            previous ? Icons.arrow_upward : Icons.arrow_downward,
            semanticLabel: previous ? 'Previous place' : 'Next place',
          ),
        ],
      ),
    );
  }
}

class _TravelActions extends StatelessWidget {
  const _TravelActions({
    required this.model,
    required this.place,
    required this.first,
  });

  /// Belongs to the button that comes first.
  final FocusNode first;
  final GameUiModel model;
  final TripPlace place;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final large = size.width >= 2400;
    final small = size.height < 560 || size.width < 720;
    final mapFirst =
        model.journey.leg == null &&
        model.navigator.preferMap(model.s, place.s);
    Widget action(String title, VoidCallback fn, bool primary) => TextButton(
      focusNode: primary ? first : null,
      style: _button(
        dark: primary,
        fill: primary ? Coast.sign : Coast.mist,
        size: large
            ? 24
            : small
            ? 15
            : 18,
        padding: EdgeInsets.symmetric(horizontal: 6, vertical: large ? 18 : 10),
      ),
      onPressed: fn,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (primary && mapFirst) ...[
            Icon(Icons.map_outlined, size: large ? 24 : 17),
            const SizedBox(width: 6),
          ],
          Flexible(child: Text(title)),
        ],
      ),
    );
    if (model.journey.leg != null) {
      return action('Resume chapter', model.resume, true);
    }
    final drive = action(
      place.view ? 'Drive to the view' : 'Drive there',
      () => model.navigateTo(place),
      !mapFirst,
    );
    final go = action(
      place.view ? 'Go to the view' : 'Go there now',
      () => mapFirst ? model.travelByMap(place) : model.jumpTo(place),
      mapFirst,
    );
    return Row(
      children: [
        Expanded(child: mapFirst ? go : drive),
        const SizedBox(width: 8),
        Expanded(child: mapFirst ? drive : go),
      ],
    );
  }
}
