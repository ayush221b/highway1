part of 'game_ui.dart';

class _Driving extends StatelessWidget {
  const _Driving(this.model);
  final GameUiModel model;

  @override
  Widget build(BuildContext context) => _Select(model, (m) => m.touch, (touch) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    final wide = width >= 2400;
    final narrow = width < 540;
    final small = _compact(context) || narrow;
    final gap = small ? 12.0 : (wide ? 32.0 : 26.0);
    final scale = small ? .80 : (wide ? 1.12 : 1.0);
    final mapSize = narrow
        ? const Size(168, 124)
        : small
        ? const Size(228, 142)
        : wide
        ? const Size(344, 238)
        : const Size(286, 196);
    // Scale the labels, streets and car together, keeping the same road
    // ahead in view. Leave short ultrawide windows room for the guide.
    final largeMap = wide && size.height >= 1200;
    final mapBounds = largeMap ? mapSize * 1.6 : mapSize;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Corner rotating road atlas (tap to open full-screen Atlas).
        Positioned(
          left: gap,
          bottom: touch ? null : gap,
          top: touch ? gap : null,
          width: mapBounds.width,
          height: mapBounds.height,
          child: _Select(
            model,
            (m) => (
              m.s.round(),
              (
                (m.carHeading * 18).round(),
                m.offRoad?.x.round(),
                m.offRoad?.z.round(),
              ),
              m.settings.units,
              m.atlas,
              m.atlasRelief,
              m.destination?.name,
              m.journey.leg?.end,
              m.visitedPlaces.length,
              m.guidance,
            ),
            (data) => RepaintBoundary(
              child: FittedBox(
                child: RouteStrip(
                  metres: data.$1,
                  metric: data.$3 == Units.metric,
                  road: model.road,
                  places: model.places,
                  size: mapSize,
                  atlas: data.$4,
                  relief: data.$5,
                  carHeading: model.carHeading,
                  offRoad: model.offRoad,
                  guidance: data.$9,
                  visited: model.visitedPlaces,
                  routeFromS: data.$9.hasRoute ? model.s : null,
                  routeToS: data.$9.hasRoute ? data.$9.targetS : null,
                  onTap: () => model.open(UiScreen.atlas),
                ),
              ),
            ),
          ),
        ),
        // Shorter days: "Skip to the next place" when nothing lies within ~5 min.
        Positioned(
          left: gap,
          width: largeMap ? mapBounds.width : null,
          bottom: touch ? null : gap + mapBounds.height + 10,
          top: touch ? gap + mapBounds.height + 8 : null,
          child: _Select(
            model,
            (m) => (
              m.offer?.toPlace.name,
              m.settings.units,
              (m.offer?.distanceMetres ?? 0) ~/ 100,
              m.usingPad,
            ),
            (_) {
              final offer = model.offer;
              if (offer == null) return const SizedBox.shrink();
              final to = offer.toPlace.name;
              final String text;
              if (model.scenic.next case final next?) {
                final minutes = model.scenic.drives[next].minutes;
                text = narrow
                    ? 'Next: $to'
                    : 'Next drive: $to  ·  $minutes min';
              } else {
                final dist = formatDistance(
                  offer.distanceMetres,
                  metric: model.settings.units == Units.metric,
                );
                text = narrow ? 'Map to $to' : 'Travel by map to $to  ·  $dist';
              }
              return _Plate(
                color: Coast.ink,
                child: TextButton(
                  style: _button(
                    dark: true,
                    hover: true,
                    size: small ? 14 : (largeMap ? 22 : 16),
                    padding: EdgeInsets.symmetric(
                      horizontal: small ? 10 : 14,
                      vertical: small ? 6 : 8,
                    ),
                  ),
                  onPressed: model.skipToNextPlace,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.fast_forward,
                        size: largeMap ? 26 : 18,
                        color: Coast.yellow,
                      ),
                      const SizedBox(width: 8),
                      Flexible(child: Text(text)),
                      if (!touch && !narrow) ...[
                        const SizedBox(width: 8),
                        Text(
                          model.usingPad ? 'X' : 'J',
                          style: _type(largeMap ? 22 : 16, color: Coast.faded),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        // Speed limit + speedometer + damage outline.
        Positioned(
          right: touch && !narrow ? gap + 58 : gap,
          top: touch
              ? narrow
                    ? gap + 60
                    : gap
              : null,
          bottom: touch ? null : gap,
          child: SizedBox(
            height: 92 * scale,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.max(
                  0,
                  width -
                      3 * gap -
                      (touch ? (narrow ? 0 : 58) : mapBounds.width),
                ),
              ),
              child: FittedBox(
                alignment: Alignment.centerRight,
                child: _Instruments(model),
              ),
            ),
          ),
        ),
        Positioned(
          top: !narrow
              ? gap
              : touch
              ? gap + 145
              : null,
          bottom: narrow && !touch ? gap + 92 * scale + 8 : null,
          right: narrow ? gap : gap + 52,
          child: IgnorePointer(
            child: _Select(
              model,
              (m) => m.savePulse,
              (pulse) => pulse == 0
                  ? const SizedBox.shrink()
                  : _SaveNotice(key: ValueKey(pulse)),
            ),
          ),
        ),
        Positioned(
          top: gap,
          right: gap,
          child: TextButton(
            style: _button(
              dark: true,
              hover: true,
              fill: Coast.ink,
              padding: EdgeInsets.zero,
            ),
            onPressed: model.pause,
            child: const Icon(Icons.pause, size: 28, semanticLabel: 'Pause'),
          ),
        ),
        // Top-left California Highway 1 guide sign (place, destination, guidance, Mrs Hudson note).
        Positioned(
          top: !touch
              ? gap
              : narrow
              ? gap + mapBounds.height + 56
              : gap + mapBounds.height + (largeMap ? 84 : 52),
          left: gap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.min(width - 78, touch ? 310 : (wide ? 540 : 460)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Select(
                  model,
                  (m) => (m.sign, _aim(m), m.guidance, m.settings.units),
                  (data) => _Place(
                    data.$1,
                    data.$2,
                    guidance: data.$3,
                    metric: data.$4 == Units.metric,
                    key: ValueKey(data.$1),
                  ),
                ),
                _Select(
                  model,
                  (m) => m.letter,
                  (letter) => letter == null
                      ? const SizedBox.shrink()
                      : _Letter(letter.$2, key: ValueKey(letter.$1)),
                ),
              ],
            ),
          ),
        ),
        // Film-style Arrival Title Card (quiet, once per town/landmark, with progress bar).
        Positioned(
          top: narrow
              ? gap + 95
              : small
              ? gap + 56
              : gap + 68,
          left: gap,
          right: gap,
          child: _Select(
            model,
            (m) => m.arrival,
            (notice) => notice == null
                ? const SizedBox.shrink()
                : _ArrivalTitle(
                    notice: notice,
                    model: model,
                    key: ValueKey(notice.id),
                  ),
          ),
        ),
        Positioned(
          top: gap,
          left: gap,
          right: gap,
          child: Center(
            child: _Select(
              model,
              (m) => m.speedCheckLeft,
              (left) =>
                  left == null ? const SizedBox.shrink() : _SpeedLeft(left),
            ),
          ),
        ),
        if (touch)
          Positioned(
            left: gap,
            right: gap,
            bottom: gap,
            child: _Select(
              model,
              (m) => m.settings.automatic,
              (auto) => _Touch(model, manual: !auto),
            ),
          ),
      ],
    );
  });
}

class _Plate extends StatelessWidget {
  const _Plate({required this.child, this.leading, this.color = Coast.ink});
  final Widget? leading;
  final Widget child;
  final Color color;
  @override
  Widget build(BuildContext context) => Material(
    color: color,
    borderRadius: BorderRadius.circular(8),
    clipBehavior: Clip.antiAlias,
    child: leading == null
        ? child
        : Row(mainAxisSize: MainAxisSize.min, children: [leading!, child]),
  );
}

class _Place extends StatefulWidget {
  const _Place(
    this.name,
    this.aim, {
    this.guidance,
    this.metric = false,
    super.key,
  });
  final String? aim;
  final String name;
  final Guidance? guidance;
  final bool metric;
  @override
  State<_Place> createState() => _PlaceState();
}

class _PlaceState extends State<_Place> {
  bool visible = true;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      const Duration(seconds: 4),
      () => setState(() => visible = false),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  IconData _cueIcon(CueKind kind) => switch (kind) {
    CueKind.turnAround => Icons.u_turn_left,
    CueKind.leftBend => Icons.turn_slight_left,
    CueKind.rightBend => Icons.turn_slight_right,
    CueKind.tunnel => Icons.directions_car,
    CueKind.bridge => Icons.straight,
    CueKind.arrive => Icons.flag,
    CueKind.straight => Icons.straight,
  };

  @override
  Widget build(BuildContext context) {
    final small = _compact(context);
    final g = widget.guidance;
    final activeNav = g != null && g.hasRoute && !g.isStoryGoal;
    final showAlways = widget.aim != null || activeNav;
    final narrow = MediaQuery.sizeOf(context).width < 540;
    final distText = g != null && narrow
        ? formatDistance(g.remainingMetres, metric: widget.metric)
        : g != null
        ? '${formatDistance(g.remainingMetres, metric: widget.metric)}  ·  ${formatDuration(g.etaSeconds)}'
        : '';

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: showAlways || (visible && widget.name.isNotEmpty) ? 1 : 0,
        duration: const Duration(milliseconds: 650),
        child: _Plate(
          color: g != null && g.wrongWay ? Coast.ink : Coast.sign,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 16, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if ((activeNav && g.cueKind != CueKind.straight) ||
                    (g != null && g.wrongWay))
                  Container(
                    width: small ? 32 : 42,
                    height: small ? 32 : 42,
                    decoration: BoxDecoration(
                      color: g.wrongWay
                          ? Coast.yellow
                          : const Color(0xff004c39),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(
                      _cueIcon(g.cueKind),
                      color: g.wrongWay ? Coast.ink : Coast.white,
                      size: small ? 22 : 28,
                    ),
                  )
                else
                  _Shield(small ? 32 : 44),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (g != null && g.wrongWay) ...[
                        Text(
                          'Turn around when it is safe',
                          style: _type(
                            small ? 16 : 20,
                            color: Coast.yellow,
                            weight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'To ${g.targetName}  ·  $distText',
                          style: _type(small ? 14 : 16, color: Coast.white),
                        ),
                      ] else if (activeNav) ...[
                        Text(
                          g.cueKind == CueKind.straight
                              ? g.currentPlace
                              : g.instruction,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _type(
                            small ? 16 : 20,
                            color: Coast.white,
                            weight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'To ${g.targetName}  ·  $distText',
                          maxLines: narrow ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: _type(small ? 14 : 16, color: Coast.yellow),
                        ),
                      ] else ...[
                        Text(
                          widget.name,
                          style: _type(small ? 18 : 24, color: Coast.white),
                        ),
                        if (widget.aim case final aim?)
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              aim,
                              style: _type(
                                small ? 16 : 19,
                                color: Coast.yellow,
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Film-style quiet arrival title card with one-line place description and
/// slim whole-coast progress bar. Shown once per visit.
class _ArrivalTitle extends StatefulWidget {
  const _ArrivalTitle({required this.notice, required this.model, super.key});

  final ArrivalNotice notice;
  final GameUiModel model;

  @override
  State<_ArrivalTitle> createState() => _ArrivalTitleState();
}

class _ArrivalTitleState extends State<_ArrivalTitle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _holdTimer;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
      reverseDuration: const Duration(milliseconds: 700),
    )..forward();
    _holdTimer = Timer(const Duration(milliseconds: 4600), () {
      if (!mounted) return;
      _controller.reverse().whenComplete(() {
        if (mounted) setState(() => _gone = true);
      });
    });
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const SizedBox.shrink();
    final small = _compact(context);
    final n = widget.notice;
    return IgnorePointer(
      child: FadeTransition(
        opacity: _controller,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: small ? 360 : 540),
            child: _Plate(
              color: Coast.ink,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: small ? 16 : 24,
                  vertical: small ? 12 : 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (n.isDestination)
                      Text(
                        'Arrived',
                        style: _type(
                          small ? 13 : 16,
                          color: Coast.yellow,
                          weight: FontWeight.w700,
                        ),
                      ),
                    Text(
                      n.name,
                      textAlign: TextAlign.center,
                      style: _type(
                        small ? 24 : 34,
                        color: Coast.white,
                        weight: FontWeight.w700,
                      ),
                    ),
                    if (n.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        n.description,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _type(
                          small ? 14 : 16,
                          color: Coast.faded,
                          weight: FontWeight.w400,
                        ),
                      ),
                    ],
                    if (n.scenic case final drive?) ...[
                      if (drive.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          drive,
                          style: _type(small ? 15 : 18, color: Coast.yellow),
                        ),
                      ],
                    ] else ...[
                      const SizedBox(height: 12),
                      CoastProgressBar(
                        model: widget.model,
                        dark: true,
                        compact: true,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Quiet, brief "Saved" notice shown when auto-save or manual save runs.
class _SaveNotice extends StatefulWidget {
  const _SaveNotice({super.key});

  @override
  State<_SaveNotice> createState() => _SaveNoticeState();
}

class _SaveNoticeState extends State<_SaveNotice>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _timer;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 450),
    )..forward();
    _timer = Timer(const Duration(milliseconds: 2100), () {
      if (!mounted) return;
      _controller.reverse().whenComplete(() {
        if (mounted) setState(() => _gone = true);
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const SizedBox.shrink();
    return IgnorePointer(
      child: FadeTransition(
        opacity: _controller,
        child: _Plate(
          color: Coast.ink,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.check, size: 16, color: Coast.yellow),
                const SizedBox(width: 5),
                Text('Saved', style: _type(16, color: Coast.white)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A note that stays long enough to read, then leaves the road alone.
class _Letter extends StatefulWidget {
  const _Letter(this.text, {super.key});
  final String text;
  @override
  State<_Letter> createState() => _LetterState();
}

class _LetterState extends State<_Letter> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _timer;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
      reverseDuration: const Duration(milliseconds: 650),
      value: 1,
    );
    _timer = Timer(const Duration(seconds: 11), () {
      if (!mounted) return;
      _controller.reverse().whenComplete(() {
        if (mounted) setState(() => _gone = true);
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const SizedBox.shrink();
    return IgnorePointer(
      child: FadeTransition(
        opacity: _controller,
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _Plate(
            color: Coast.white,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 16, 10),
              child: _Note(widget.text, small: _compact(context)),
            ),
          ),
        ),
      ),
    );
  }
}

class _Instruments extends StatelessWidget {
  const _Instruments(this.model);
  final GameUiModel model;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _Select(
        model,
        (m) => ((m.speedLimit / .44704).round(), m.settings.units),
        (data) => data.$1 <= 0
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(right: 10),
                child: _SpeedLimit(data.$1, data.$2 == Units.metric),
              ),
      ),
      _Plate(
        leading: _Select(model, (m) => m.visibleDamage, (sides) {
          if (sides == null) return const SizedBox.shrink();
          final hurt = [
            if (sides.front > 0) 'front',
            if (sides.left > 0) 'left',
            if (sides.right > 0) 'right',
            if (sides.rear > 0) 'rear',
          ];
          return Padding(
            padding: const EdgeInsets.only(left: 14),
            child: Semantics(
              label: 'Damage to the ${hurt.join(', ')}',
              child: CustomPaint(
                size: const Size(30, 56),
                painter: _DamageOutline(sides),
              ),
            ),
          );
        }),
        child: SizedBox(
          width: 192,
          height: 92,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
            child: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: _Select(
                          model,
                          (m) => (
                            (m.speed.abs() *
                                    (m.settings.units == Units.metric
                                        ? 3.6
                                        : 1 / .44704))
                                .round(),
                            m.settings.units,
                          ),
                          (reading) => FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  '${reading.$1}',
                                  style: _type(
                                    56,
                                    color: Coast.white,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  reading.$2 == Units.metric ? 'km/h' : 'mph',
                                  style: _type(18, color: Coast.white),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _Select(model, (m) => (m.gear, m.settings.automatic), (
                        data,
                      ) {
                        final label = switch (data.$1) {
                          -1 => 'R',
                          0 => 'N',
                          final g => data.$2 ? 'D$g' : '$g',
                        };
                        return Text(
                          label,
                          semanticsLabel: 'Gear $label',
                          style: _type(24, color: Coast.yellow),
                        );
                      }),
                    ],
                  ),
                ),
                _Select(
                  model,
                  (m) => (m.rpm / math.max(1, m.redline) * 164)
                      .clamp(0, 164)
                      .round(),
                  (pixels) => RepaintBoundary(
                    child: LinearProgressIndicator(
                      value: pixels / 164,
                      minHeight: 4,
                      color: Coast.yellow,
                      backgroundColor: Coast.muted,
                      semanticsLabel: 'Engine speed',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

class _DamageOutline extends CustomPainter {
  const _DamageOutline(this.sides);
  final DamageSides sides;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6
      ..color = Coast.faded;
    // Slanted windscreen and a short rear window orient the outline.
    canvas.drawPath(
      Path()
        ..moveTo(5, 15)
        ..quadraticBezierTo(15, 12, 25, 15)
        ..lineTo(22, 22)
        ..lineTo(8, 22)
        ..close()
        ..moveTo(8, 36)
        ..lineTo(22, 36)
        ..lineTo(24, 41)
        ..lineTo(6, 41)
        ..close(),
      line,
    );
    void panel(double amount, Path path) {
      line
        ..strokeWidth = amount > 0 ? 4 : 2
        ..color = amount == 0
            ? Coast.faded
            : Color.lerp(Coast.yellow, const Color(0xffff5346), amount)!;
      canvas.drawPath(path, line);
    }

    panel(
      sides.front,
      Path()
        ..moveTo(3, 7)
        ..cubicTo(4, 0, 26, 0, 27, 7),
    );
    panel(
      sides.rear,
      Path()
        ..moveTo(3, 50)
        ..cubicTo(3, 55, 27, 55, 27, 50),
    );
    for (final x in [2.0, 28.0]) {
      panel(
        x == 2 ? sides.left : sides.right,
        Path()
          ..moveTo(x, 11)
          ..lineTo(x, 46),
      );
    }
  }

  @override
  bool shouldRepaint(_DamageOutline oldDelegate) => sides != oldDelegate.sides;
}

class _SpeedLimit extends StatelessWidget {
  const _SpeedLimit(this.mph, this.metric);
  final int mph;
  final bool metric;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Speed limit $mph mph',
    excludeSemantics: true,
    child: Container(
      width: 68,
      height: 92,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Coast.white,
        borderRadius: BorderRadius.circular(7),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: Coast.ink, width: 2.5),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Center(
          child: FittedBox(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'SPEED\nLIMIT',
                  textAlign: TextAlign.center,
                  style: _type(16, weight: FontWeight.w800).copyWith(height: 1),
                ),
                Text(
                  '$mph',
                  style: _type(
                    metric ? 34 : 40,
                    weight: FontWeight.w700,
                  ).copyWith(height: 1),
                ),
                if (metric) Text('mph', style: _type(16).copyWith(height: 1)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Rotating real road-atlas corner map while driving. Always shows where you
/// are, the real coastline and side streets, the next bend, where you are
/// going, and how far. Tapping opens the full-screen atlas (M).
class RouteStrip extends StatelessWidget {
  const RouteStrip({
    super.key,
    required this.metres,
    required this.road,
    required this.places,
    required this.metric,
    required this.size,
    this.atlas,
    this.relief,
    this.carHeading = math.pi,
    this.offRoad,
    this.guidance,
    this.visited = const {},
    this.routeFromS,
    this.routeToS,
    this.onTap,
  });

  final int metres;
  final RoadModel? road;
  final List<RoadPlace> places;
  final bool metric;
  final Size size;
  final AtlasData? atlas;
  final ui.Image? relief;
  final double carHeading;
  final ({double x, double z})? offRoad;
  final Guidance? guidance;
  final Set<String> visited;
  final double? routeFromS, routeToS;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final g = guidance;
    final next = places.firstWhere(
      (p) => p.s > metres,
      orElse: () => places.last,
    );
    final whereNow =
        g?.currentPlace ??
        places.lastWhere((p) => p.s <= metres, orElse: () => places.first).name;
    final dirCode = g == null ? 'S' : (g.headingSouth ? 'S' : 'N');
    final targetName = g?.targetName ?? next.name;
    final remaining = g?.remainingMetres ?? math.max(0.0, next.s - metres);
    final dist = formatDistance(remaining, metric: metric);
    final compactMap = size.width < 250;

    double cx = 0, cz = 0;
    double? carX, carZ;
    final a = atlas;
    if (a != null) {
      final on = a.worldAtS(metres.toDouble());
      final pos = offRoad ?? (x: on.x, z: on.z);
      cx = pos.x;
      cz = pos.z;
      carX = pos.x;
      carZ = pos.z;
    }

    final mpp = compactMap ? 6.4 : 4.8;

    return Semantics(
      button: onTap != null,
      label: 'Road atlas map, $whereNow, $targetName $dist',
      child: GestureDetector(
        onTap: onTap,
        child: _Plate(
          color: Coast.ink,
          child: SizedBox.fromSize(
            size: size,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top strip: where you are right now + CA-1 direction + M cue.
                ColoredBox(
                  color: Coast.sign,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compactMap ? 7 : 10,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Text(
                          '1 $dirCode',
                          style: _type(
                            compactMap ? 12 : 16,
                            color: Coast.yellow,
                            weight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            whereNow,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _type(
                              compactMap ? 12.5 : 16,
                              color: Coast.white,
                              weight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (!compactMap && onTap != null)
                          Text('M', style: _type(16, color: Coast.faded)),
                      ],
                    ),
                  ),
                ),
                // Rotating real atlas viewport.
                Expanded(
                  child: ClipRect(
                    child: CustomPaint(
                      size: Size.infinite,
                      painter: AtlasPainter(
                        atlas: a,
                        relief: relief,
                        centerX: cx,
                        centerZ: cz,
                        metresPerPixel: mpp,
                        rotation: -carHeading,
                        carX: carX,
                        carZ: carZ,
                        carHeading: carHeading,
                        routeFromS: routeFromS,
                        routeToS: routeToS,
                        visited: visited,
                        showLabels: !compactMap,
                        showLandmarks: false,
                        showSideRoads: true,
                        cornerMode: true,
                        road: road,
                        fallbackS: metres.toDouble(),
                      ),
                    ),
                  ),
                ),
                // Bottom strip: where you are going and how far.
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compactMap ? 7 : 10,
                    vertical: 5,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        g != null && g.hasRoute
                            ? Icons.navigation
                            : Icons.arrow_forward,
                        size: compactMap ? 13 : 15,
                        color: g != null && g.hasRoute
                            ? Coast.yellow
                            : Coast.faded,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          targetName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _type(
                            compactMap ? 13 : 16,
                            color: Coast.white,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        dist,
                        style: _type(
                          compactMap ? 13 : 16,
                          color: Coast.yellow,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Touch extends StatefulWidget {
  const _Touch(this.model, {required this.manual});
  final GameUiModel model;
  final bool manual;
  @override
  State<_Touch> createState() => _TouchState();
}

class _TouchState extends State<_Touch> {
  final Set<int> _gas = {}, _brake = {};
  int? _steering;
  double _steer = 0;

  void _send({int shift = 0}) => widget.model.onTouch?.call(
    DriveInput(
      throttle: _gas.isEmpty ? 0 : 1,
      brake: _brake.isEmpty ? 0 : 1,
      steer: _steer,
      shiftUp: shift > 0,
      shiftDown: shift < 0,
    ),
  );

  @override
  void dispose() {
    widget.model.onTouch?.call(const DriveInput());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final small = _compact(context) || width < 550;
    final steeringWidth = math.min(width * .38, small ? 194.0 : 236.0);
    final height = small ? 66.0 : 92.0;

    void steer(PointerEvent event) {
      if (!mounted || _steering != event.pointer) return;
      setState(
        () => _steer = (event.localPosition.dx * 2 / steeringWidth - 1).clamp(
          -1,
          1,
        ),
      );
      _send();
    }

    void release(PointerEvent event) {
      if (!mounted || _steering != event.pointer) return;
      _steering = null;
      setState(() => _steer = 0);
      _send();
    }

    Widget pedal(String label, Set<int> held) {
      void change(int pointer, bool down) {
        if (!mounted) return;
        setState(() => down ? held.add(pointer) : held.remove(pointer));
        _send();
      }

      return Listener(
        onPointerDown: (e) => change(e.pointer, true),
        onPointerCancel: (e) => change(e.pointer, false),
        onPointerUp: (e) => change(e.pointer, false),
        child: _Plate(
          color: held.isEmpty ? Coast.ink : Coast.sign,
          child: SizedBox(
            width: math.min(width * .19, small ? 88 : 112),
            height: height,
            child: Center(
              child: Text(
                label,
                style: _type(small ? 18 : 22, color: Coast.white),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Listener(
          onPointerDown: (e) {
            _steering ??= e.pointer;
            steer(e);
          },
          onPointerMove: steer,
          onPointerCancel: release,
          onPointerUp: release,
          child: _Plate(
            child: SizedBox(
              width: steeringWidth,
              height: height,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Icon(Icons.chevron_left, color: Coast.white, size: 36),
                      Icon(Icons.chevron_right, color: Coast.white, size: 36),
                    ],
                  ),
                  Align(
                    alignment: Alignment(_steer, 0),
                    child: const Icon(
                      Icons.drag_indicator,
                      semanticLabel: 'Steer',
                      size: 32,
                      color: Coast.yellow,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const Spacer(),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (widget.manual)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    for (final shift in [-1, 1])
                      TextButton(
                        style: _button(dark: true, fill: Coast.ink),
                        onPressed: () => _send(shift: shift),
                        child: Text(shift > 0 ? 'Shift +' : 'Shift −'),
                      ),
                  ],
                ),
              ),
            Row(
              children: [
                pedal('Brake', _brake),
                const SizedBox(width: 8),
                pedal('Gas', _gas),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
