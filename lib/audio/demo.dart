/// flutter build web --wasm --no-web-resources-cdn -t lib/audio/demo.dart
/// Serve build/web on localhost, or run node tool/audio_check.mjs.
library;

import 'dart:js_interop';

// Same web-only dependency as game_audio.dart.
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../core/contracts.dart';
import 'game_audio.dart';

void main() {
  if (Uri.base.queryParameters.containsKey('check')) {
    _offlineAudio = _bindOffline.toJS;
    return;
  }

  final document = web.document..title = 'Highway 1 sound';
  document.head!.append(web.HTMLStyleElement()..textContent = _styles);
  final main = document.createElement('main');
  document.body!.append(main);
  final header = document.createElement('header');
  final play = web.HTMLButtonElement()..textContent = 'Start sound';
  header
    ..append(document.createElement('h1')..textContent = document.title)
    ..append(play);
  main.append(header);

  final frame = AudioFrame()..masterVolume = .65;
  GameAudio? audio;
  var last = 0.0;
  var request = 0;
  late final JSFunction tick;
  tick = ((double time) {
    if (audio == null) return;
    audio!.update(frame, (time - last) / 1000);
    last = time;
    request = web.window.requestAnimationFrame(tick);
  }).toJS;

  play.onClick.listen((_) async {
    play.disabled = true;
    try {
      if (audio == null) {
        final sound = GameAudio();
        await sound.start();
        audio = sound;
        last = web.window.performance.now();
        request = web.window.requestAnimationFrame(tick);
        play.textContent = 'Stop sound';
      } else {
        web.window.cancelAnimationFrame(request);
        final sound = audio!;
        audio = null;
        await sound.dispose();
        play.textContent = 'Start sound';
      }
    } finally {
      play.disabled = false;
    }
  });

  final driving = document.createElement('section');
  final surroundings = document.createElement('section');
  main
    ..append(driving)
    ..append(surroundings);

  void slider(
    web.Element parent,
    String name,
    void Function(double) change, {
    double value = 0,
    int max = 100,
    int step = 1,
    String unit = '%',
    (String, String)? choices,
  }) {
    final row = web.HTMLLabelElement();
    final input = web.HTMLInputElement()
      ..type = 'range'
      ..min = '0'
      ..max = max.toString()
      ..step = step.toString()
      ..valueAsNumber = value
      ..setAttribute('aria-label', name);
    final readout = document.createElement('strong');
    void refresh() {
      final v = input.valueAsNumber;
      final text = choices == null
          ? '${v.round()}$unit'
          : v == 0
          ? choices.$1
          : choices.$2;
      readout.textContent = text;
      input.setAttribute('aria-valuetext', text);
      change(v);
    }

    input.onInput.listen((_) => refresh());
    refresh();
    row
      ..append(document.createElement('span')..textContent = name)
      ..append(readout)
      ..append(input);
    parent.append(row);
  }

  void heading(web.Element parent, String name) =>
      parent.append(document.createElement('h2')..textContent = name);

  heading(driving, 'Driving');
  slider(
    driving,
    'Engine speed',
    (v) => frame.rpm = v,
    value: frame.rpm,
    max: 8000,
    step: 10,
    unit: ' rpm',
  );
  slider(driving, 'Throttle', (v) => frame.throttle = v / 100);
  slider(
    driving,
    'Speed',
    (v) => frame.speed = v / 3.6,
    max: 320,
    unit: ' km/h',
  );
  heading(driving, 'Tyres and impacts');
  slider(driving, 'Tyre slip', (v) => frame.tireSlip = v / 100);
  slider(driving, 'Gravel', (v) => frame.offRoad = v / 100);
  slider(driving, 'Impact', (v) => frame.impact = v, max: 20, unit: ' m/s');

  heading(surroundings, 'Surroundings');
  slider(surroundings, 'Surf', (v) => frame.surf = v / 100);
  slider(surroundings, 'Rain', (v) => frame.rain = v / 100);
  slider(surroundings, 'Tunnel', (v) => frame.tunnel = v / 100);
  heading(surroundings, 'Playback');
  slider(
    surroundings,
    'Listen from',
    (v) => frame.insideCar = v == 1,
    max: 1,
    choices: ('Outside', 'Inside'),
  );
  slider(
    surroundings,
    'Pause',
    (v) => frame.paused = v == 1,
    max: 1,
    choices: ('Off', 'On'),
  );
  slider(
    surroundings,
    'Volume',
    (v) => frame.masterVolume = v / 100,
    value: 100 * frame.masterVolume,
  );
}

const _styles = '''
  /* The Flutter web host installs an empty view and locks body scrolling.
     Put these native controls above it and allow scrolling on small screens. */
  body { position: static !important; overflow: visible !important;
         touch-action: auto !important; margin: 0; color: #192929; background: #f5f8f9;
         font: 16px/1.4 system-ui, sans-serif; accent-color: #00634c; }
  main { position: relative; z-index: 1; max-width: 880px; margin: 0 auto; padding: 24px;
         display: grid; grid-template-columns: repeat(2, minmax(0, 1fr));
         gap: 26px 64px; }
  header { grid-column: 1 / -1; display: flex; flex-wrap: wrap; gap: 12px;
           align-items: center; justify-content: space-between;
           border-bottom: 1px solid #bacbc9; padding-bottom: 18px; }
  h1 { margin: 0; font-size: clamp(24px, 4vw, 32px); }
  h2 { margin: 0 0 16px; font-size: 20px; }
  label + h2 { margin-top: 26px; }
  button { font: inherit; font-weight: 600; border: none; border-radius: 5px;
           padding: 10px 20px; background: #00634c; color: white; cursor: pointer; }
  button:hover { background: #004936; }
  label { display: grid; grid-template-columns: 1fr auto; margin-top: 14px; }
  strong { color: #005d46; font-variant-numeric: tabular-nums; font-weight: 600; }
  input { grid-column: 1 / -1; width: 100%; margin: 0; height: 32px; cursor: pointer; }
  @media (max-width: 640px) {
    main { grid-template-columns: 1fr; padding: 16px; }
  }
''';

// The checker owns the offline clock. Keep DOM events and drawing out of the
// measurement, but include copying the frame and crossing into Wasm.
@JS('offlineAudio')
external set _offlineAudio(JSFunction value);

extension type _Input(JSObject _) implements JSObject {
  external double get rpm;
  external double get throttle;
  external double get speed;
  external double get tireSlip;
  external double get offRoad;
  external double get impact;
  external double get surf;
  external double get rain;
  external double get tunnel;
  external double? get sand;
  external double? get wading;
  external double? get under;
  external double? get splash;
  external bool? get coughing;
  external double get masterVolume;
  external bool get insideCar;
  external bool get paused;
}

JSFunction _bindOffline(web.OfflineAudioContext context) {
  final audio = GameAudio.offline(context);
  final frame = AudioFrame();
  return ((_Input input, double dt) {
    frame
      ..rpm = input.rpm
      ..throttle = input.throttle
      ..speed = input.speed
      ..tireSlip = input.tireSlip
      ..offRoad = input.offRoad
      ..impact = input.impact
      ..surf = input.surf
      ..rain = input.rain
      ..tunnel = input.tunnel
      ..sand = input.sand ?? 0
      ..wading = input.wading ?? 0
      ..under = input.under ?? 0
      ..splash = input.splash ?? 0
      ..coughing = input.coughing ?? false
      ..masterVolume = input.masterVolume
      ..insideCar = input.insideCar
      ..paused = input.paused;
    audio.update(frame, dt);
  }).toJS;
}
