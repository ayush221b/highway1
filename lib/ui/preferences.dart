part of 'game_ui.dart';

class _Preferences extends StatelessWidget {
  const _Preferences(this.model);
  final GameUiModel model;

  @override
  Widget build(BuildContext context) => _Select(
    model,
    (m) => (m.settings, m.storageError),
    (data) {
      final s = data.$1;
      final compact = _compact(context);
      final small = MediaQuery.sizeOf(context).width < 520;
      final labelStyle = _type(compact || small ? 16 : 18);
      final valueStyle = _type(compact || small ? 16 : 18, color: Coast.sign);
      final controlWidth = compact || small ? 255.0 : 285.0;

      Widget row(
        String label,
        Widget control, {
        required ValueChanged<int> step,
        VoidCallback? press,
      }) {
        final name = Text(label, style: labelStyle);
        return _Setting(
          step: step,
          press: press,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: small ? 8 : 16,
              vertical: compact
                  ? 1
                  : MediaQuery.sizeOf(context).height < 800
                  ? 0
                  : 5,
            ),
            child: small
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [name, control],
                  )
                : Row(
                    children: [
                      Expanded(child: name),
                      SizedBox(width: controlWidth, child: control),
                    ],
                  ),
          ),
        );
      }

      Widget choice<T>(
        String label,
        T value,
        Map<T, String> options,
        GameSettings Function(T) change,
      ) {
        final keys = options.keys.toList();
        void step(int delta) => model.changeSettings(
          change(keys[(keys.indexOf(value) + delta) % keys.length]),
        );
        return row(
          label,
          step: step,
          press: () => step(1),
          Semantics(
            label: label,
            child: ExcludeFocus(
              child: TextButton(
                style: _button(
                  size: labelStyle.fontSize!,
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => step(1),
                child: Row(
                  children: [
                    GestureDetector(
                      excludeFromSemantics: true,
                      behavior: HitTestBehavior.opaque,
                      onTap: () => step(-1),
                      child: const SizedBox.square(
                        dimension: 46,
                        child: Icon(Icons.chevron_left, size: 22),
                      ),
                    ),
                    Expanded(
                      child: Text(options[value]!, textAlign: TextAlign.center),
                    ),
                    const SizedBox.square(
                      dimension: 46,
                      child: Icon(Icons.chevron_right, size: 22),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      Widget slider(
        String label,
        double value,
        GameSettings Function(double) change, {
        double min = 0,
        double max = 1,
        int divisions = 20,
        String? display,
      }) {
        final text = display ?? '${(value * 100).round()}%';
        void step(int by) {
          final size = (max - min) / divisions;
          final at = ((value - min) / size).round() + by;
          // Seven steps of .1 come to .7000000000000001.
          final next = ((min + at * size) * 1000).roundToDouble() / 1000;
          model.changeSettings(change(next.clamp(min, max)));
        }

        return row(
          label,
          step: step,
          Row(
            children: [
              Expanded(
                child: Semantics(
                  label: label,
                  child: ExcludeFocus(
                    child: Slider(
                      value: value,
                      min: min,
                      max: max,
                      divisions: divisions,
                      semanticFormatterCallback: (v) => display == null
                          ? '${(v * 100).round()}%'
                          : v.toStringAsFixed(1),
                      activeColor: Coast.sign,
                      inactiveColor: Coast.line,
                      onChanged: (v) => model.changeSettings(change(v)),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 68,
                child: Text(text, style: valueStyle, textAlign: TextAlign.end),
              ),
            ],
          ),
        );
      }

      const toggle = {true: 'On', false: 'Off'};
      const divider = Divider(
        height: 12,
        color: Coast.line,
        indent: 16,
        endIndent: 16,
      );
      return _Sheet(
        title: 'Settings',
        onBack: model.back,
        children: [
          if (data.$2)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                "Couldn't save settings on this device.",
                style: labelStyle,
              ),
            ),
          choice('Units', s.units, const {
            Units.mph: 'mph',
            Units.metric: 'km/h',
          }, (v) => s.copyWith(units: v)),
          slider(
            'Steering sensitivity',
            s.sensitivity,
            (v) => s.copyWith(sensitivity: v),
          ),
          choice(
            'Steering help in bends',
            s.steeringHelp,
            toggle,
            (v) => s.copyWith(steeringHelp: v),
          ),
          choice('Transmission', s.automatic, const {
            true: 'Automatic',
            false: 'Manual',
          }, (v) => s.copyWith(automatic: v)),
          choice('Anti-lock brakes', s.abs, toggle, (v) => s.copyWith(abs: v)),
          choice(
            'Stability control',
            s.stabilityControl,
            toggle,
            (v) => s.copyWith(stabilityControl: v),
          ),
          choice('Damage', s.damage, const {
            DamageMode.full: 'Full',
            DamageMode.looksOnly: 'Looks only',
            DamageMode.off: 'Off',
          }, (v) => s.copyWith(damage: v)),
          divider,
          choice('Car colour', s.colour, {
            for (final colour in CarColour.values)
              if (colour.stamps <= model.journey.stamps) colour: colour.label,
          }, (v) => s.copyWith(colour: v)),
          if (model.journey.stamps < 10)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  for (final c in CarColour.values)
                    if (c.stamps > model.journey.stamps)
                      Text(
                        '${c.label}, after ${c.stamps} chapters',
                        style: _type(15, color: Coast.muted),
                      ),
                ],
              ),
            ),
          divider,
          slider(
            'Camera distance',
            s.cameraDistance,
            (v) => s.copyWith(cameraDistance: v),
            min: 2,
            max: 12,
            display: s.units == Units.mph
                ? '${(s.cameraDistance / .3048).round()} ft'
                : '${s.cameraDistance.toStringAsFixed(1)} m',
          ),
          slider(
            'Field of view',
            s.fieldOfView,
            (v) => s.copyWith(fieldOfView: v),
            min: 40,
            max: 100,
            divisions: 60,
            display: '${s.fieldOfView.round()}°',
          ),
          slider('Traffic', s.traffic, (v) => s.copyWith(traffic: v)),
          choice('Time of day', s.time, const {
            TimeOfDayMode.passing: 'Passes as you drive',
            TimeOfDayMode.morning: 'Morning',
            TimeOfDayMode.noon: 'Noon',
            TimeOfDayMode.afternoon: 'Afternoon',
            TimeOfDayMode.sunset: 'Sunset',
            TimeOfDayMode.night: 'Night',
          }, (v) => s.copyWith(time: v)),
          choice('Weather', s.weather, const {
            Weather.clear: 'Clear',
            Weather.highCloud: 'High clouds',
            Weather.marineLayer: 'Marine layer',
            Weather.rain: 'Rain',
          }, (v) => s.copyWith(weather: v)),
          divider,
          choice('Picture quality', s.quality, const {
            PictureQuality.auto: 'Auto',
            PictureQuality.high: 'High',
            PictureQuality.medium: 'Medium',
            PictureQuality.low: 'Low',
            PictureQuality.lowest: 'Lowest',
          }, (v) => s.copyWith(quality: v)),
          slider('Volume', s.volume, (v) => s.copyWith(volume: v)),
          choice(
            'Opening film',
            s.openingFilm,
            toggle,
            (v) => s.copyWith(openingFilm: v),
          ),
        ],
      );
    },
  );
}

/// One line of the settings, selected as a whole. Left and right change it.
class _Setting extends StatelessWidget {
  const _Setting({required this.step, this.press, required this.child});
  final ValueChanged<int> step;
  final VoidCallback? press;
  final Widget child;

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      _Arrow: CallbackAction<_Arrow>(
        onInvoke: (arrow) {
          if (arrow.vertical) return false;
          step(arrow.onward ? 1 : -1);
          return true;
        },
      ),
      ActivateIntent: CallbackAction<ActivateIntent>(
        onInvoke: (_) {
          press?.call();
          return null;
        },
      ),
    },
    child: Focus(
      child: Builder(
        builder: (context) => DecoratedBox(
          decoration: BoxDecoration(
            color: Focus.of(context).hasPrimaryFocus ? Coast.yellow : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: child,
        ),
      ),
    ),
  );
}
