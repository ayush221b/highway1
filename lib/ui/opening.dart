part of 'game_ui.dart';

/// Black bars, the words, and the way past the opening.
class _Opening extends StatelessWidget {
  const _Opening(this.model);
  final GameUiModel model;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: model.pressAnyKey,
    child: _Select(model, (m) => (m.film, m.touch), (now) {
      final (film, touch) = now;
      final size = MediaQuery.sizeOf(context);
      // Cinema bars, except on an upright phone, where they would leave a strip.
      final upright = size.height > size.width;
      final bar = upright
          ? 0.0
          : math.max(0.0, (size.height - size.width / 2.39) / 2);
      final unit = math.min(size.width / 1720, size.height / 720 * 1.1);
      final quiet = _type(
        math.max(16, 23 * unit),
        color: Coast.white,
        weight: FontWeight.w500,
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Colors.black.withValues(alpha: film.black)),
          for (final top in const [true, false])
            Align(
              alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
              child: ColoredBox(
                color: Colors.black,
                child: SizedBox(height: bar, width: double.infinity),
              ),
            ),
          if (film.line > 0)
            Opacity(
              opacity: film.line,
              child: Align(
                // Over the dark bay and fog, not the bright sky.
                alignment: const Alignment(0, .54),
                child: Text(
                  'Golden Gate to Hearst Castle. ${(model.length / 1609.344).round()} miles.',
                  textAlign: TextAlign.center,
                  style: _type(
                    math.max(19, 34 * unit),
                    color: Coast.white,
                    weight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          if (film.title > 0)
            Opacity(
              opacity: film.title,
              child: Align(
                // In the sky, so the bridge stays in the picture.
                alignment: const Alignment(0, -.64),
                child: Transform.scale(
                  // Settles in, then keeps drifting towards you.
                  scale: 1 + .10 * math.exp(-film.age * 5) + .006 * film.age,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Shield(math.max(84, 190 * unit)),
                      SizedBox(width: math.max(18, 44 * unit)),
                      Text(
                        'Highway 1',
                        textScaler: TextScaler.noScaling,
                        style: _type(
                          math.max(58, 168 * unit),
                          color: Coast.white,
                          weight: FontWeight.w800,
                        ).copyWith(height: 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (film.title > 0)
            Opacity(
              opacity: film.title,
              child: Align(
                // On the dark hillside, clear of the bridge.
                alignment: const Alignment(0, .62),
                child: Text(
                  builtBy,
                  textScaler: TextScaler.noScaling,
                  style: _type(
                    math.max(20, 42 * unit),
                    color: Coast.white,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          if (film.waiting)
            Center(
              child: Text(
                !touch
                    ? 'Press any key'
                    : upright
                    ? 'Turn your phone sideways,\nthen tap to begin'
                    : 'Tap to begin',
                textAlign: TextAlign.center,
                style: quiet,
              ),
            )
          else if (film.canSkip)
            Positioned(
              right: math.max(16, 28 * unit),
              bottom: math.max(12, bar * .5 - 12),
              child: Text(
                touch ? 'Tap to skip' : 'Any key to skip',
                style: quiet,
              ),
            ),
        ],
      );
    }),
  );
}
