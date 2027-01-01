part of 'game_ui.dart';

typedef DamageSides = ({double front, double rear, double left, double right});

class Bodywork {
  DamageSides? condition;
  VoidCallback? repair;
  bool startingFresh = false;
  bool storageError = false;
}

/// Keep the controls with this drive, including through settings changes.
extension DamageControls on GameUiModel {
  static final _cars = Expando<Bodywork>();
  Bodywork get bodywork => _cars[this] ??= Bodywork();
  DamageSides? get visibleDamage =>
      settings.damage == DamageMode.off ? null : bodywork.condition;

  void _startNew(double at) {
    final empty = trips.indexOf(null);
    if (empty < 0) {
      open(UiScreen.trips);
      return;
    }
    bodywork.startingFresh = true;
    try {
      if (activeTrip == null) {
        start(at);
      } else {
        startNewTrip(empty, at: at);
      }
    } finally {
      bodywork.startingFresh = false;
    }
  }
}

class _Menus extends StatelessWidget {
  const _Menus(this.model);
  final GameUiModel model;

  @override
  Widget build(BuildContext context) {
    final compact = _compact(context);
    final screen = model.screen;
    final guide = screen == UiScreen.start || screen == UiScreen.pause;
    final left =
        guide ||
        screen == UiScreen.places ||
        screen == UiScreen.journey ||
        screen == UiScreen.scenic ||
        screen == UiScreen.trips;
    final inset = compact
        ? 12.0
        : MediaQuery.sizeOf(context).height < 800
        ? 20.0
        : 32.0;
    final width = MediaQuery.sizeOf(context).width;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ModalBarrier(dismissible: false, color: Colors.transparent),
        Padding(
          padding: EdgeInsets.symmetric(
            vertical: inset,
            horizontal: left && width > 700 ? width * .065 : inset,
          ),
          child: Align(
            alignment: left ? Alignment.centerLeft : Alignment.center,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: 900,
                maxWidth: guide
                    ? (compact ? 378 : 464)
                    : screen == UiScreen.places
                    ? 560
                    : 620,
              ),
              child: switch (screen) {
                UiScreen.start || UiScreen.pause => _Guide(model),
                UiScreen.journey => _JourneyList(model),
                UiScreen.result => _LegResult(model),
                UiScreen.scenic => _ScenicList(model),
                UiScreen.scenicEnd => _ScenicEnd(model),
                UiScreen.wrecked => _wreck(context),
                UiScreen.places => _PlacesSheet(model),
                UiScreen.trips => _TripsScreen(model),
                UiScreen.credits => _credits(),
                UiScreen.speed => _SpeedSheet(model),
                UiScreen.controls => _controls(context),
                UiScreen.settings => _Preferences(model),
                UiScreen.loading || UiScreen.failure => _status(),
                _ => throw StateError('Unexpected menu $screen'),
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _controls(BuildContext context) {
    final compact = _compact(context);
    return _Sheet(
      title: 'Controls',
      onBack: model.firstDrive ? null : model.back,
      footer: model.firstDrive
          ? Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: TextButton(
                style: _button(dark: true, fill: Coast.sign),
                onPressed: model.back,
                child: const Text('Drive'),
              ),
            )
          : null,
      children: [
        for (final (i, row) in [
          ('', 'Keyboard', 'Gamepad'),
          ('Steer', 'Arrows or A / D', 'Left stick'),
          ('Accelerate', 'Up or W', 'Right trigger'),
          (
            model.settings.automatic ? 'Brake, reverse' : 'Brake',
            'Down or S',
            'Left trigger',
          ),
          if (!model.settings.automatic)
            ('Reverse from first', 'Stop, then Q twice', 'Stop, then LB twice'),
          ('Handbrake', 'Space', 'A'),
          ('Shift up / down', 'E / Q', 'RB / LB'),
          ('Road atlas', 'M', '—'),
          ('Menus', 'Arrows, then Enter', 'D-pad, then A'),
          ('Travel by map', 'J', 'X'),
          ('Change camera', 'C', 'Y'),
          ('Look behind', 'B', 'Left stick press'),
          ('Back on the road', 'R', 'B'),
          ('Photo mode', 'P', 'View'),
          ('Pause, or go back', 'Esc', 'Menu'),
        ].indexed)
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              vertical: compact ? 6 : 10,
            ),
            decoration: BoxDecoration(
              border: i == 0
                  ? const Border(bottom: BorderSide(color: Coast.line))
                  : null,
            ),
            child: Row(
              children: [
                for (final item in [row.$1, row.$2, row.$3])
                  Expanded(
                    child: Text(
                      item,
                      style: _type(
                        compact ? 15 : 17,
                        color: i == 0 ? Coast.sign : Coast.ink,
                        weight: i == 0 ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _credits() => _Sheet(
    title: 'Credits',
    onBack: model.back,
    children: [
      for (final (label, source) in const [
        ('Highway 1', builtBy),
        (
          'Roads and places',
          '© OpenStreetMap contributors\nOpen Database License (ODbL)\nopenstreetmap.org/copyright',
        ),
        ('Elevation', 'USGS 3D Elevation Program'),
        (
          'Aerial imagery',
          'USDA National Agriculture Imagery Program\nUSGS The National Map',
        ),
        (
          'Type',
          'Overpass by the Overpass Project Authors\nSIL Open Font License 1.1',
        ),
      ])
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: _type(20, color: Coast.sign, weight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                source,
                style: _type(17, weight: FontWeight.w400).copyWith(height: 1.4),
              ),
            ],
          ),
        ),
    ],
  );

  Widget _wreck(BuildContext context) => _Sheet(
    title: model.drowned ? 'The car went under' : 'The car is wrecked',
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Text(
          model.drowned
              ? 'The engine stops when water reaches the doors.'
              : 'It will not start again until it is repaired.',
          style: _type(_compact(context) ? 17 : 19),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Wrap(
          spacing: 12,
          children: [
            TextButton(
              style: _button(dark: true, fill: Coast.sign),
              onPressed: model.restart,
              child: Text(
                model.drowned
                    ? 'Carry on from the road'
                    : 'Repair and carry on',
              ),
            ),
            TextButton(
              style: _button(),
              onPressed: model.quit,
              child: const Text('Start menu'),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _status() {
    final loading = model.screen == UiScreen.loading;
    return _Select(
      model,
      (m) => (m.progress, m.failure),
      (data) => _Sheet(
        title: loading
            ? 'Loading the coast'
            : data.$2 == null
            ? "This browser can't show 3D graphics"
            : "The drive couldn't load",
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: loading
                ? Row(
                    children: [
                      Expanded(
                        child: LinearProgressIndicator(
                          value: data.$1,
                          color: Coast.sign,
                          backgroundColor: Coast.line,
                        ),
                      ),
                      if (data.$1 != null)
                        Text(
                          '  ${(data.$1! * 100).round()}%',
                          style: _type(18),
                        ),
                    ],
                  )
                : Text(
                    data.$2 ?? 'Update Chrome and turn on graphics acceleration in Settings under System. Restart Chrome, then try again. If that fails, try another device.',
                    style: _type(
                      18,
                      weight: FontWeight.w400,
                    ).copyWith(height: 1.4),
                  ),
          ),
          if (!loading && model.onRetry != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: TextButton(
                  style: _button(dark: true, fill: Coast.sign),
                  onPressed: model.onRetry,
                  child: const Text('Try again'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Choose a place with picture, one-line description, distance, and
/// "Drive there" / "Go there now" actions.
class _PlacesSheet extends StatefulWidget {
  const _PlacesSheet(this.model);
  final GameUiModel model;

  @override
  State<_PlacesSheet> createState() => _PlacesSheetState();
}

class _PlacesSheetState extends State<_PlacesSheet> {
  int? _expanded;
  final _choice = GlobalKey(), _go = FocusNode();

  @override
  void dispose() {
    _go.dispose();
    super.dispose();
  }

  void _showChoice() {
    if (_expanded == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_choice.currentContext case final row?) {
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
      if (widget.model.input == 'keys') _go.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _showChoice();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.model;
    final metric = m.settings.units == Units.metric;
    final compact = _compact(context);
    final places = m.tripPlaces;
    final narrow = MediaQuery.sizeOf(context).width < 540;
    return _Sheet(
      title: 'Choose a place',
      onBack: m.back,
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Row(
          children: [
            Text(
              '${m.visitedPlaces.length} of ${places.length} places found',
              style: _type(narrow ? 13 : 16, color: Coast.muted),
            ),
            const Spacer(),
            TextButton(
              style: _button(fill: Coast.mist, size: narrow ? 14 : 16),
              onPressed: () => m.open(UiScreen.atlas),
              child: const Text('Open atlas'),
            ),
          ],
        ),
      ),
      children: [
        for (final (i, place) in places.indexed)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextButton(
                style: _button(
                  fill: _expanded == i ? Coast.mist : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                onPressed: () {
                  if (_expanded == i) {
                    if (m.journey.leg != null) {
                      setState(() => _expanded = null);
                    } else if (m.navigator.preferMap(m.s, place.s)) {
                      m.travelByMap(place);
                    } else {
                      m.jumpTo(place);
                    }
                  } else {
                    setState(() => _expanded = i);
                    _showChoice();
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      PlaceThumbnail(
                        placeName: place.name,
                        width: narrow
                            ? 60
                            : compact
                            ? 64
                            : 84,
                        height: narrow
                            ? 46
                            : compact
                            ? 42
                            : 52,
                        radius: 5,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    place.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: _type(
                                      compact || narrow ? 16 : 18,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (m.visitedPlaces.contains(place.name)) ...[
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.check_circle,
                                    size: 16,
                                    color: Coast.sign,
                                    semanticLabel: 'Visited',
                                  ),
                                ],
                              ],
                            ),
                            if (place.description.isNotEmpty && !narrow)
                              Text(
                                place.description,
                                maxLines: _expanded == i ? 3 : 1,
                                overflow: TextOverflow.ellipsis,
                                style: _type(
                                  compact ? 14 : 16,
                                  color: Coast.muted,
                                  weight: FontWeight.w400,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatDistance(place.s, metric: metric),
                        style: _type(narrow ? 14 : 16, color: Coast.muted),
                      ),
                      const Icon(Icons.chevron_right, size: 20),
                    ],
                  ),
                ),
              ),
              if (_expanded == i)
                Container(
                  key: _choice,
                  color: Coast.mist,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (narrow)
                        Text(
                          place.description,
                          style: _type(15, color: Coast.muted),
                        ),
                      Text(
                        '${formatDistance((place.s - m.s).abs(), metric: metric)} '
                        '${place.s >= m.s ? 'south' : 'north'}  ·  '
                        '${formatDuration(m.navigator.estimateSeconds(m.s, place.s))}',
                        style: _type(16, color: Coast.sign),
                      ),
                      const SizedBox(height: 6),
                      _TravelActions(model: m, place: place, first: _go),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

String _distance(double metres, bool metric) => metric
    ? '${(metres / 1000).round()} km'
    : '${(metres / 1609.344).round()} mi';

class _Guide extends StatefulWidget {
  const _Guide(this.model);
  final GameUiModel model;

  @override
  State<_Guide> createState() => _GuideState();
}

class _GuideState extends State<_Guide> {
  bool _justSaved = false;

  Future<void> _saveNow() async {
    final ok = await widget.model.saveTrip(how: 'manual', capturePicture: true);
    if (!mounted || !ok) return;
    setState(() => _justSaved = true);
    Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _justSaved = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final compact = _compact(context);
    final pause = model.screen == UiScreen.pause;
    final savedTrip = model.continueTrip;
    final saved = savedTrip?.s ?? model.saved;
    final metric = model.settings.units == Units.metric;
    final inset = compact ? 8.0 : 18.0;
    // Everything fits a laptop window without scrolling.
    final row = compact
        ? 29.0
        : MediaQuery.sizeOf(context).height < 700
        ? 43.0
        : 50.0;

    Widget action(
      String title,
      VoidCallback? press, {
      bool primary = false,
      String? detail,
    }) => _Rank(
      primary ? 0 : 1,
      child: TextButton(
        style: _button(
          dark: !primary,
          fill: primary ? Coast.white : null,
          size: compact ? 15.5 : 21,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 16,
            vertical: compact ? 3 : (row - 24) / 2,
          ),
        ).copyWith(minimumSize: WidgetStatePropertyAll(Size.fromHeight(row))),
        onPressed: press,
        child: Row(
          children: [
            Expanded(child: Text(title)),
            if (detail != null)
              Builder(
                builder: (context) => Text(
                  detail,
                  // A quieter shade of the button's own colour, which changes
                  // when it is selected.
                  style: _type(
                    compact ? 13 : 16,
                    color: DefaultTextStyle.of(context).style.color!
                        .withValues(alpha: .78),
                  ),
                ),
              ),
            if (press != null) ...[
              const SizedBox(width: 6),
              Icon(
                primary ? Icons.arrow_forward : Icons.chevron_right,
                size: compact ? 18 : 24,
              ),
            ],
          ],
        ),
      ),
    );

    Widget continueButton() {
      if (saved == null) {
        return action('Continue', null, detail: 'No saved drive');
      }
      final place = savedTrip?.place ?? model.placeAt(saved).name;
      final sub =
          '${_distance(saved, metric)}'
          '${savedTrip != null && savedTrip.visited.isNotEmpty ? '  ·  ${savedTrip.visited.length} of ${model.places.length} places' : ''}';
      return TextButton(
        style: _button(
          dark: false,
          fill: Coast.white,
          size: compact ? 17 : 21,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 12,
            vertical: compact ? 6 : 10,
          ),
        ),
        onPressed: () {
          if (savedTrip != null) {
            model.loadTrip(savedTrip.slot);
          } else {
            model.start(saved);
          }
        },
        child: Row(
          children: [
            PlaceThumbnail(
              placeName: place,
              pictureDataUrl: savedTrip?.picture,
              width: compact ? 64 : 84,
              height: compact ? 42 : 52,
              radius: 5,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Continue',
                    style: _type(compact ? 17 : 20, weight: FontWeight.w700),
                  ),
                  Text(
                    '$place  ·  $sub',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _type(compact ? 14 : 16, color: Coast.muted),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward, size: compact ? 20 : 24),
          ],
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Coast.sign,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: Coast.white, width: 2.5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.all(inset),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    10,
                    compact ? 0 : 8,
                    10,
                    compact ? 5 : 14,
                  ),
                  child: Row(
                    children: [
                      _Shield(compact ? 40 : 68),
                      SizedBox(width: compact ? 12 : 18),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            pause ? 'Paused' : 'Highway 1',
                            style: _type(
                              compact ? 34 : 50,
                              color: Coast.white,
                              weight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Slim whole-coast progress bar on Pause screen.
                if (pause)
                  Container(
                    margin: EdgeInsets.only(bottom: compact ? 6 : 10),
                    padding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: compact ? 6 : 10,
                    ),
                    decoration: BoxDecoration(
                      color: Coast.ink,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: CoastProgressBar(
                      model: model,
                      dark: true,
                      compact:
                          compact || MediaQuery.sizeOf(context).width < 540,
                    ),
                  ),
                if (pause) ...[
                  action('Resume', model.resume, primary: true),
                  action(
                    'Road atlas',
                    () => model.open(UiScreen.atlas),
                    detail: 'M',
                  ),
                  // A scenic drive belongs to no trip, so there is nothing
                  // to save.
                  if (model.tripAside)
                    action('Scenic drives', () => model.open(UiScreen.scenic))
                  else
                    action(
                      'Save',
                      _saveNow,
                      detail: _justSaved
                          ? 'Saved'
                          : 'Trip ${model.activeSlot + 1}',
                    ),
                  action(
                    model.journey.leg == null
                        ? 'Restart here'
                        : 'Restart chapter',
                    model.restart,
                  ),
                  _Select(
                    model,
                    (m) => m.visibleDamage != null,
                    (hurt) => hurt
                        ? action('Repair car', model.bodywork.repair)
                        : const SizedBox.shrink(),
                  ),
                ] else ...[
                  continueButton(),
                  action('Story mode', () => model.open(UiScreen.journey)),
                  action('Scenic drives', () => model.open(UiScreen.scenic)),
                  action(
                    'Start from ${model.places.first.name}',
                    () => model._startNew(model.places.first.s),
                    primary: saved == null,
                  ),
                  action(
                    'Road atlas',
                    () => model.open(UiScreen.atlas),
                    detail: 'M',
                  ),
                ],
                action('Choose a place', () => model.open(UiScreen.places)),
                action(
                  'Saved trips',
                  () => model.open(UiScreen.trips),
                  detail:
                      '${model.trips.whereType<SavedTrip>().length} of ${TripSaveStore.slotCount}',
                ),
                if (pause) ...[
                  action('Photo mode', () => model.open(UiScreen.photo)),
                  action('Controls', () => model.open(UiScreen.controls)),
                ],
                action('Settings', () => model.open(UiScreen.settings)),
                if (pause)
                  action('Quit to start', model.quit)
                else
                  action(
                    'Credits',
                    () => model.open(UiScreen.credits),
                    detail: compact ? builtBy : null,
                  ),
                if (!pause && !compact)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 10, 4),
                    child: Text(builtBy, style: _type(16, color: Coast.faded)),
                  ),
                if (model.storageError || model.bodywork.storageError)
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      "Couldn't save to this browser. Changes may be lost when you leave—export a save file in Saved trips.",
                      style: _type(16, color: Coast.white),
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

class _Sheet extends StatelessWidget {
  const _Sheet({
    required this.title,
    this.onBack,
    required this.children,
    this.footer,
  });
  final String title;
  final VoidCallback? onBack;
  final List<Widget> children;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final compact = _compact(context);
    return Material(
      color: Coast.white,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: Coast.sign,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: compact ? 4 : 12,
              ),
              child: Row(
                children: [
                  if (onBack != null)
                    _Rank(
                      2,
                      child: TextButton(
                        style: _button(dark: true, padding: EdgeInsets.zero),
                        onPressed: onBack,
                        child: const Icon(
                          Icons.arrow_back,
                          semanticLabel: 'Back',
                          size: 26,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        title,
                        style: _type(
                          compact ? 24 : 30,
                          color: Coast.white,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Flexible(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: Scrollbar(
                thumbVisibility: true,
                child: SingleChildScrollView(
                  primary: true,
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
            ),
          ),
          ?footer,
        ],
      ),
    );
  }
}
