part of 'game_ui.dart';

String _clock(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

String? _aim(GameUiModel model) {
  final j = model.journey, leg = j.leg;
  if (leg == null) return null;
  if (leg.noTouch) return '${leg.aim}  ·  Untouched';
  final left = leg.end - model.s;
  if (leg.photoHere != null && left <= 0) {
    if (leg.stop && model.speed.abs() >= .5) return 'Stop here for a photo';
    return model.touch ? 'Pause to take a photo' : 'Press P to take a photo';
  }
  final limit =
      leg.within ??
      (leg.before == null || leg.photoHere != null
          ? null
          : (leg.before! - leg.hour) * 3600 / leg.clockRate);
  if (limit != null) {
    return '${leg.aim}  ·  ${_clock(math.max(0, (limit - j.seconds).ceil()))} left';
  }
  final metric = model.settings.units == Units.metric;
  final distance = left / (metric ? 1000 : 1609.344);
  final label = distance < .1
      ? metric
            ? '${left.ceil()} m'
            : '${(left / .3048).ceil()} ft'
      : '${distance.toStringAsFixed(1)} ${metric ? 'km' : 'mi'}';
  return '${leg.aim}  ·  $label';
}

class _JourneyList extends StatelessWidget {
  const _JourneyList(this.model);
  final GameUiModel model;

  @override
  Widget build(BuildContext context) {
    final j = model.journey;
    final small = _compact(context) || MediaQuery.sizeOf(context).width < 520;
    final next = j.next;
    final title = _type(small ? 17 : 19, weight: FontWeight.w700);
    final detail = _type(small ? 15 : 17, color: Coast.muted);

    Widget row(int i) {
      final leg = j.legs[i];
      final current = i == next;
      final time = j.best(i);
      final line = Row(
        children: [
          SizedBox(
            width: 38,
            child: time == null
                ? Text(
                    '${i + 1}',
                    style: current ? title : detail,
                    textAlign: TextAlign.center,
                  )
                : const Icon(
                    Icons.check_circle,
                    color: Coast.sign,
                    semanticLabel: 'Finished',
                  ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  leg.title,
                  style: current || time != null ? title : detail,
                ),
                if (current) ...[
                  Text(leg.brief, style: _type(small ? 15 : 17)),
                  const SizedBox(height: 6),
                  _Note(leg.note, small: small),
                ],
              ],
            ),
          ),
          if (time != null) ...[
            const SizedBox(width: 8),
            Text('Best ${_clock(time.round())}', style: detail),
            const SizedBox(width: 10),
            const Icon(Icons.replay, size: 20, semanticLabel: 'Replay'),
          ],
          if (current) ...[
            const SizedBox(width: 10),
            _Rank(
              0,
              child: TextButton(
                onPressed: () => model.travelToLeg(i),
                style: _button(fill: Coast.ink, dark: true),
                child: const Text('Start'),
              ),
            ),
          ],
        ],
      );
      if (time != null && i < next) {
        return TextButton(
          style: _button(padding: const EdgeInsets.only(right: 14)),
          onPressed: () => model.travelToLeg(i),
          child: line,
        );
      }
      return Container(
        color: current ? Coast.mist : null,
        constraints: BoxConstraints(minHeight: small ? 37 : 42),
        padding: EdgeInsets.fromLTRB(0, current ? 10 : 4, 14, current ? 10 : 4),
        child: line,
      );
    }

    return _Sheet(
      title: 'Story mode',
      onBack: model.back,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
          child: Text(
            'Deliver Mrs Hudson’s car from San Francisco to Hearst Castle.',
            style: _type(small ? 16 : 19),
          ),
        ),
        for (var i = 0; i < j.legs.length; i++) row(i),
        const Divider(color: Coast.line),
        _Select(
          model,
          (m) => m.journey.secret,
          (found) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                Text(found ? '221B' : '?', style: title),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        found
                            ? 'Kilometre 221, Big Sur'
                            : 'Read your number plate',
                        style: detail,
                      ),
                      if (found) _Note(secretNote, small: small),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _LegResult extends StatelessWidget {
  const _LegResult(this.model);
  final GameUiModel model;

  @override
  Widget build(BuildContext context) {
    final j = model.journey;
    final done = j.state == LegState.done;
    final next = j.index + 1;
    final last = next == j.legs.length;
    final small = _compact(context);
    return _Sheet(
      title: j.legs[j.index].title,
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              if (done) ...[
                const Icon(Icons.check_circle, size: 32, color: Coast.sign),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  done ? 'Chapter $next of ${j.legs.length} done' : j.reason!,
                  style: _type(small ? 21 : 25, weight: FontWeight.w700),
                ),
              ),
              if (done) ...[
                const SizedBox(width: 10),
                Text(_clock(j.seconds.round()), style: _type(small ? 21 : 25)),
              ],
            ],
          ),
        ),
        if (done)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  last ? 'Car delivered to Hearst Castle.' : j.legs[next].brief,
                  style: _type(small ? 17 : 19),
                ),
                const SizedBox(height: 8),
                _Note(last ? delivered : j.legs[next].note, small: small),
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
                onPressed: () {
                  if (done && last) {
                    model
                      ..quit()
                      ..open(UiScreen.journey);
                  } else if (done) {
                    model.travelToLeg(next);
                  } else {
                    model.startLeg(j.index);
                  }
                },
                child: Text(
                  !done
                      ? 'Try again'
                      : last
                      ? 'Story mode'
                      : 'Next chapter',
                ),
              ),
              TextButton(
                style: _button(),
                onPressed: model.keepDriving,
                child: const Text('Keep driving'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A line from Mrs Hudson, signed.
class _Note extends StatelessWidget {
  const _Note(this.text, {required this.small});
  final String text;
  final bool small;

  @override
  Widget build(BuildContext context) => Text(
    '“$text” Mrs Hudson',
    style: _type(
      small ? 14 : 16,
      weight: FontWeight.w500,
    ).copyWith(fontStyle: FontStyle.italic),
  );
}
