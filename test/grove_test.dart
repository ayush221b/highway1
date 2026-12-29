import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/world/tree_models.dart';

void main() {
  test('the river portrait keeps the redwood and its filtered edge', () async {
    final bytes = File('assets/world/plants.png').readAsBytesSync();
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    final pixels = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    final width = image.width;
    final size = width ~/ 4;
    expect(image.height, 6 * size);
    image.dispose();
    codec.dispose();

    // Compare with the original two-triangle card, including the half-open
    // atlas margins in grove.fmat. Check the shape at every scan line.
    expect(riverOutline.first.$1, 0);
    expect(riverOutline.last.$1, 1);
    var area = 0.0;
    for (var i = 1; i < riverOutline.length; i++) {
      final (bottom, l0, r0) = riverOutline[i - 1];
      final (top, l1, r1) = riverOutline[i];
      expect(top, greaterThan(bottom));
      area += (top - bottom) * ((r0 - l0) + (r1 - l1)) / 2;
      for (var y = 0; y < size; y++) {
        final h = (.996 - (y + .5) / size) / .984;
        if (h < bottom || h > top) continue;
        final t = (h - bottom) / (top - bottom);
        final left = (.018 + .964 * (l0 + (l1 - l0) * t)) * size;
        final right = (.018 + .964 * (r0 + (r1 - r0) * t)) * size;
        final row = (y + size) * width + size;
        for (var x = 0; x < size; x++) {
          if (x >= left + 6 && x <= right - 6) continue;
          final alpha = pixels.getUint8((row + x) * 4 + 3);
          if (alpha >= 18) fail('Clipped redwood at ($x, $y)');
        }
      }
    }
    expect(area, lessThan(.70));
  });
}
