part of 'game_ui.dart';

/// Saved trips manager: three slots with pictures, place, time played, places
/// found, story chapter, car colour & damage, new trip, delete with confirmation,
/// export and import as JSON files.
class _TripsScreen extends StatefulWidget {
  const _TripsScreen(this.model);
  final GameUiModel model;

  @override
  State<_TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<_TripsScreen> {
  int? _confirmDeleteSlot;
  String? _statusMessage;
  bool _statusIsError = false;
  final _cancel = FocusNode();
  final _delete = [
    for (var i = 0; i < TripSaveStore.slotCount; i++) FocusNode(),
  ];

  @override
  void dispose() {
    for (final n in [_cancel, ..._delete]) {
      n.dispose();
    }
    super.dispose();
  }

  void _askToDelete(int slot) {
    setState(() => _confirmDeleteSlot = slot);
    // Pressing Enter twice must not delete a trip.
    _select(_cancel);
  }

  void _keep(int slot) {
    setState(() => _confirmDeleteSlot = null);
    _select(_delete[slot]);
  }

  void _select(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.model.touch) node.requestFocus();
      });

  static Color _swatch(String colourName) => switch (colourName) {
    'blue' => const Color(0xff235b8c),
    'pearl' => const Color(0xffe7e5dc),
    'graphite' => const Color(0xff42494f),
    'green' => const Color(0xff1d5c43),
    _ => const Color(0xffb82c2a),
  };

  void _exportSlot(int slot) {
    try {
      final trip = widget.model.trips[slot];
      if (trip == null) return;
      final json = widget.model.exportTripJson(slot);
      final slug = TripPlace.slugify(trip.place);
      downloadTextFile(json, name: 'highway1-trip-${slot + 1}-$slug.json');
      setState(() {
        _statusMessage = 'Trip ${slot + 1} exported.';
        _statusIsError = false;
      });
    } catch (e) {
      setState(() {
        _statusMessage = 'Could not export save: $e';
        _statusIsError = true;
      });
    }
  }

  Future<void> _importSave({int? targetSlot}) async {
    try {
      final text = await pickTextFile();
      if (text == null || !mounted) return;
      final imported = widget.model.importTripJson(
        text,
        targetSlot: targetSlot,
      );
      setState(() {
        _confirmDeleteSlot = null;
        _statusMessage =
            'Imported trip at ${imported.place} into Slot ${imported.slot + 1}.';
        _statusIsError = false;
      });
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.message;
        _statusIsError = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Could not read that save file.';
        _statusIsError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.model;
    final compact = _compact(context);
    final narrow = MediaQuery.sizeOf(context).width < 520;
    final metric = m.settings.units == Units.metric;

    return _Select(
      m,
      (model) => (
        model.trips
            .map((t) => (t?.savedAt.millisecondsSinceEpoch, t?.picture?.length))
            .toList()
            .join(','),
        model.activeSlot,
        model.storageError,
      ),
      (_) => _Sheet(
        title: 'Saved trips',
        onBack: m.back,
        footer: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Row(
            children: [
              TextButton(
                style: _button(fill: Coast.mist, size: compact ? 15 : 17),
                onPressed: _importSave,
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.file_upload_outlined, size: 19),
                    SizedBox(width: 6),
                    Text('Import save'),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (_statusMessage != null)
                Expanded(
                  child: Text(
                    _statusMessage!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _type(
                      compact ? 14 : 16,
                      color: _statusIsError
                          ? const Color(0xffa42820)
                          : Coast.sign,
                    ),
                  ),
                ),
            ],
          ),
        ),
        children: [
          if (m.storageError || m.bodywork.storageError)
            Container(
              margin: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Coast.yellow,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                "Couldn't save to this browser. Trips may be lost when you leave—export a save file to keep them.",
                style: _type(narrow ? 15 : 16, color: Coast.ink),
              ),
            ),
          for (var slot = 0; slot < TripSaveStore.slotCount; slot++)
            _buildSlot(context, slot, m.trips[slot], compact, narrow, metric),
        ],
      ),
    );
  }

  Widget _buildSlot(
    BuildContext context,
    int slot,
    SavedTrip? trip,
    bool compact,
    bool narrow,
    bool metric,
  ) {
    final m = widget.model;
    final active = slot == m.activeSlot && trip != null;
    final confirmingDelete = _confirmDeleteSlot == slot;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      padding: EdgeInsets.all(compact ? 10 : 12),
      decoration: BoxDecoration(
        color: active ? Coast.mist : Coast.white,
        border: Border.all(
          color: active ? Coast.sign : Coast.line,
          width: active ? 2 : 1,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: trip == null
          ? Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Trip ${slot + 1}',
                        style: _type(
                          compact ? 16 : 18,
                          weight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'Empty slot',
                        style: _type(narrow ? 14 : 16, color: Coast.muted),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  style: _button(dark: true, fill: Coast.sign, size: 16),
                  onPressed: () => m.startNewTrip(slot),
                  child: const Text('New trip'),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PlaceThumbnail(
                      placeName: trip.place,
                      pictureDataUrl: trip.picture,
                      width: narrow ? 90 : 166,
                      height: narrow ? 62 : 98,
                      radius: 6,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  trip.place,
                                  style: _type(
                                    compact ? 17 : 20,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Text(
                                'Trip ${slot + 1}',
                                style: _type(
                                  narrow ? 14 : 16,
                                  color: Coast.muted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${_distance(trip.s, metric)}  ·  '
                            '${trip.visited.length} of ${m.tripPlaces.length} places\n'
                            'Chapter ${trip.storyChapter} of ${m.journey.legs.length}  ·  ${formatPlayedTime(trip.timePlayed)}',
                            style: _type(narrow ? 14 : 16, color: Coast.muted),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  color: _swatch(trip.colour),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Coast.ink,
                                    width: 1,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '${_colourLabel(trip.colour)}  ·  ${trip.damageSummary}'
                                  '${trip.milesDriven > 100 ? '  ·  ${formatDistance(trip.milesDriven, metric: metric)}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: _type(
                                    narrow ? 14 : 16,
                                    color: Coast.ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (confirmingDelete)
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, e) {
                      if (e is! KeyDownEvent ||
                          e.logicalKey != LogicalKeyboardKey.escape &&
                              e.logicalKey != LogicalKeyboardKey.backspace) {
                        return KeyEventResult.ignored;
                      }
                      _keep(slot);
                      return KeyEventResult.handled;
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Coast.white,
                        border: Border.all(color: const Color(0xffb82c2a)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Text(
                            'Delete Trip ${slot + 1} at ${trip.place}?',
                            style: _type(
                              narrow ? 15 : 16,
                              weight: FontWeight.w700,
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                focusNode: _cancel,
                                style: _button(size: 16),
                                onPressed: () => _keep(slot),
                                child: const Text('Cancel'),
                              ),
                              const SizedBox(width: 6),
                              TextButton(
                                style: _button(
                                  dark: true,
                                  fill: const Color(0xffa42820),
                                  size: 16,
                                ),
                                onPressed: () {
                                  final deleted = m.deleteTrip(slot);
                                  setState(() {
                                    _confirmDeleteSlot = null;
                                    _statusMessage = deleted
                                        ? 'Trip ${slot + 1} deleted.'
                                        : 'Could not delete this trip.';
                                    _statusIsError = !deleted;
                                  });
                                },
                                child: const Text('Delete'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _Rank(
                        active ? 0 : 1,
                        child: TextButton(
                          style: _button(
                            dark: true,
                            fill: Coast.sign,
                            size: 16,
                          ),
                          onPressed: () => m.loadTrip(slot),
                          child: const Text('Continue'),
                        ),
                      ),
                      TextButton(
                        style: _button(fill: Coast.white, size: 16),
                        onPressed: () => _exportSlot(slot),
                        child: const Text('Export'),
                      ),
                      TextButton(
                        focusNode: _delete[slot],
                        style: _button(size: 16),
                        onPressed: () => _askToDelete(slot),
                        child: const Text('Delete'),
                      ),
                    ],
                  ),
              ],
            ),
    );
  }

  String _colourLabel(String name) => CarColour.values
      .firstWhere((c) => c.name == name, orElse: () => CarColour.red)
      .label;
}

/// Animated Atlas Travel Scene used for "Skip to the next place" and joining
/// story chapters: the atlas frames the coast from departure to destination
/// while the route line runs along Highway 1 and the miles pass.
class _TravelScene extends StatelessWidget {
  const _TravelScene(this.model);
  final GameUiModel model;

  @override
  Widget build(
    BuildContext context,
  ) => _Select(model, (m) => (m.travelPlan, (m.travelProgress * 200).round()), (
    data,
  ) {
    final plan = data.$1;
    if (plan == null) return const SizedBox.shrink();
    final t = model.travelProgress.clamp(0.0, 1.0);
    final eased = Curves.easeInOutCubic.transform(t);
    final currentS = plan.fromS + (plan.toS - plan.fromS) * eased;
    final totalDist = (plan.toS - plan.fromS).abs();
    final passedDist = (currentS - plan.fromS).abs();
    final metric = model.settings.units == Units.metric;
    final size = MediaQuery.sizeOf(context);
    final portrait = size.width < 640;
    final compact = _compact(context) || portrait;
    final a = model.atlas;

    // Compute viewport framing fromS .. toS cleanly on the real atlas.
    final frame = a == null ? null : _fit(a, size, plan.fromS, plan.toS);
    final cur = a?.worldAtS(currentS);
    final heading =
        (cur?.heading ?? 0) + (plan.toS >= plan.fromS ? 0 : math.pi);
    return Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(
          painter: AtlasPainter(
            atlas: a,
            relief: model.atlasRelief,
            places: model.tripPlaces,
            rotation: frame?.angle ?? 0,
            centerX: frame?.center.dx ?? 0,
            centerZ: frame?.center.dy ?? 0,
            metresPerPixel: frame?.mpp ?? 10,
            carX: cur?.x,
            carZ: cur?.z,
            carHeading: heading,
            routeFromS: plan.fromS,
            routeToS: currentS,
            visited: model.visitedPlaces,
            selectedPlaceName: plan.toName,
            showLandmarks: true,
            showSideRoads: (frame?.mpp ?? 0) < 32,
            road: model.road,
            fallbackS: currentS,
          ),
        ),
        // Quiet header card showing route and passing miles.
        Positioned(
          left: compact ? 14 : 28,
          top: compact ? 14 : 28,
          right: compact ? 14 : null,
          child: _Plate(
            color: Coast.ink,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 14 : 20,
                vertical: compact ? 10 : 14,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Shield(compact ? 28 : 34),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          portrait
                              ? '${plan.fromName}\n→  ${plan.toName}'
                              : '${plan.fromName}  →  ${plan.toName}',
                          style: _type(
                            compact ? 18 : 23,
                            color: Coast.white,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${formatDistance(passedDist, metric: metric)} of ${formatDistance(totalDist, metric: metric)}'
                    '${plan.subtitle != null && plan.subtitle!.isNotEmpty ? '  ·  ${plan.subtitle}' : ''}',
                    style: _type(compact ? 15 : 16, color: Coast.yellow),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  });
}
