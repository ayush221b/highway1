part of 'game_ui.dart';

/// The scenic drives in road order, every one open from the start.
class _ScenicList extends StatelessWidget {
  const _ScenicList(this.model);
  final GameUiModel model;

  @override
  Widget build(BuildContext context) {
    final drives = model.scenic.drives;
    final narrow = MediaQuery.sizeOf(context).width < 540;
    final small = _compact(context) || narrow;
    final metric = model.settings.units == Units.metric;
    String about(double metres, int minutes) =>
        '${formatDistance(metres, metric: metric)}  ·  ${formatDuration(minutes * 60)}';
    final detail = _type(small ? 14 : 16, color: Coast.muted);

    return _Sheet(
      title: 'Scenic drives',
      onBack: model.back,
      children: [
        _Rank(
          0,
          child: TextButton(
            style: _button(
              dark: true,
              fill: Coast.sign,
              size: small ? 18 : 21,
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: small ? 10 : 14,
              ),
            ),
            onPressed: () => model.travelToDrive(0, all: true),
            child: Row(
              children: [
                const Expanded(child: Text('Drive them all')),
                Text(
                  about(
                    drives.fold(0, (n, d) => n + d.length),
                    drives.fold(0, (n, d) => n + d.minutes),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.arrow_forward, size: small ? 20 : 24),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        for (final (i, drive) in drives.indexed)
          TextButton(
            style: _button(padding: const EdgeInsets.symmetric(horizontal: 6)),
            onPressed: () => model.travelToDrive(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  _ScenicPicture(drive, width: small ? 92 : 124),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          drive.title,
                          style: _type(
                            small ? 17 : 19,
                            weight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          drive.brief,
                          style: _type(
                            small ? 14 : 16,
                            color: Coast.muted,
                            weight: FontWeight.w400,
                          ),
                        ),
                        if (narrow)
                          Text(
                            about(drive.length, drive.minutes),
                            style: detail,
                          ),
                      ],
                    ),
                  ),
                  if (!narrow) ...[
                    const SizedBox(width: 10),
                    Text(about(drive.length, drive.minutes), style: detail),
                  ],
                  SizedBox(
                    width: 34,
                    child: model.scenic.done.contains(drive.slug)
                        ? const Icon(
                            Icons.check_circle,
                            size: 22,
                            color: Coast.sign,
                            semanticLabel: 'Driven',
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Taken on the drive itself, in the game.
class _ScenicPicture extends StatelessWidget {
  const _ScenicPicture(this.drive, {required this.width});
  final ScenicDrive drive;
  final double width;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: SizedBox(
      width: width,
      height: width * 9 / 16,
      child: Image.asset(
        'assets/scenic/${drive.slug}.webp',
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const ColoredBox(color: Coast.ink),
      ),
    ),
  );
}

/// After the last drive of them all, or where the road ends.
class _ScenicEnd extends StatelessWidget {
  const _ScenicEnd(this.model);
  final GameUiModel model;

  @override
  Widget build(BuildContext context) {
    final small = _compact(context);
    final scenic = model.scenic;
    final metric = model.settings.units == Units.metric;
    final far = scenic.drives.fold(0.0, (n, d) => n + d.length);
    return _Sheet(
      title: 'Scenic drives',
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              if (scenic.finishedAll) ...[
                const Icon(Icons.check_circle, size: 32, color: Coast.sign),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  scenic.finishedAll
                      ? 'You drove all ${scenic.drives.length}'
                      : 'The road ends here',
                  style: _type(small ? 21 : 25, weight: FontWeight.w700),
                ),
              ),
              if (scenic.finishedAll) ...[
                const SizedBox(width: 10),
                Text(
                  '${formatDistance(far, metric: metric)}  ·  ${formatDuration(scenic.total)}',
                  style: _type(small ? 17 : 19),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Wrap(
            spacing: 12,
            children: [
              TextButton(
                style: _button(dark: true, fill: Coast.sign),
                onPressed: () => model
                  ..quit()
                  ..open(UiScreen.scenic),
                child: const Text('Choose a drive'),
              ),
              if (!model.roadEnd)
                TextButton(
                  style: _button(),
                  onPressed: model.resume,
                  child: const Text('Keep driving'),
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
  }
}
