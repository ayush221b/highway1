// The streamed world without a car: a camera that follows the road.
// ?hour=18.5&weather=clear|marineLayer|highCloud|rain&rich=1
// &sweep=60 runs one day every 60 seconds. &toggle=5 toggles quality
// every five seconds. &wet=0 starts a shower with a dry road.
// ?place=name or ?s=metres&speed=m/s&up=&back=&side=&look=&route=route/
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import '../core/features.dart';
import 'atmosphere.dart';
import 'world.dart';

final _q = Uri.base.queryParameters;
double _opt(String k, double d) => double.tryParse(_q[k] ?? '') ?? d;

void main() => runApp(
  const Directionality(textDirection: TextDirection.ltr, child: WorldView()),
);

class WorldView extends StatefulWidget {
  const WorldView({super.key});
  @override
  State<WorldView> createState() => _WorldViewState();
}

class _WorldViewState extends State<WorldView> {
  final scene = Scene();
  World? world;
  final conditions = Conditions()
    ..hour = _opt('hour', _opt('sweep', 0) > 0 ? 0 : 16.5)
    ..weather = Weather.values.byName(_q['weather'] ?? 'clear')
    ..wetness = _opt('wet', _q['weather'] == 'rain' ? .75 : 0)
    ..visibility = _opt('visibility', 14000);
  late final sky = Atmosphere(scene)
    ..rich = _opt('rich', _opt('ao', 1)) == 1
    ..bearingOverride = double.tryParse(_q['sun'] ?? '');
  final lamps = [
    for (final side in [-.7, .7])
      (
        side,
        Node(),
        SpotLight(
          color: vm.Vector3(1, .9, .72),
          range: 95,
          innerConeAngle: .11,
          outerConeAngle: .55,
          falloffExponent: 1.27,
        ),
      ),
  ];
  var sweepTime = 0.0;
  final _timer = _opt('measure', 0) == 1 ? Stopwatch() : null;
  double s = _opt('s', 0), time = 0;
  var frames = 0, shown = 0;
  V3 eye = V3.zero;

  @override
  void initState() {
    super.initState();
    _load().catchError(
      (Object e, StackTrace t) => debugPrint('World failed: $e\n$t'),
    );
  }

  Future<void> _load() async {
    await Scene.initializeStaticResources();
    final w = await World.load(scene, base: _q['route'] ?? 'route/');
    if (_q['place'] case final name?) {
      final features = RoadFeatures.fromJson(
        await w.files.json('features.json'),
      );
      s += features.placeNamed(name).s;
    }
    // Keep two-metre ground samples around the driver. Beyond the next
    // bend the sky and sea need the frame time more than the distant mesh.
    w.patches.splits = const [620, 300, 150];
    await sky.load(conditions);
    scene.add(sky.node);
    for (final (_, node, lamp) in lamps) {
      scene.add(node..addComponent(SpotLightComponent(lamp)));
    }
    if (_opt('grow', 1) == 0) w.growth.reach = 0;
    _aim(w);
    w.centreOn(eye);
    setState(() => world = w);
  }

  void _aim(World w) {
    final p = w.south.at(s);
    eye =
        p.position +
        p.right * _opt('side', 1.7) +
        p.forward * -_opt('back', 0) +
        V3(0, _opt('up', 1.35), 0);
  }

  Camera _camera(Duration _) {
    final w = world!, p = w.south.at(s + _opt('look', 30));
    final target = _q.containsKey('bearing')
        ? eye +
              V3(
                math.sin(_opt('bearing', 0) * math.pi / 180),
                math.tan(_opt('pitch', 0) * math.pi / 180),
                -math.cos(_opt('bearing', 0) * math.pi / 180),
              )
        : p.position + p.right * _opt('side', 1.7) + V3(0, 1.1, 0);
    vm.Vector3 rel(V3 v) => vm.Vector3(v.x - w.origin.x, v.y, v.z - w.origin.z);
    return PerspectiveCamera(
      position: rel(eye),
      target: rel(target),
      fovRadiansY: _opt('fov', 56) * math.pi / 180,
      fovFar: 70000,
    );
  }

  void _tick(Duration _, double dt) {
    final w = world!;
    time += dt;
    s += dt * _opt('speed', 0);
    if (s > w.south.length - 60) s = 60;
    _aim(w);
    w.update(eye, time, budget: _opt('budget', 2.5));
    if (shown > 30) sweepTime += dt;
    final sweep = _opt('sweep', 0), toggle = _opt('toggle', 0);
    if (sweep > 0) {
      conditions.hour = (_opt('hour', 0) + 24 * sweepTime / sweep) % 24;
    }
    if (toggle > 0) sky.rich = (sweepTime / toggle).floor().isEven;
    if (w.pending == 0) sky.surfaceAt ??= w.isWater;
    final timer = _timer;
    timer
      ?..reset()
      ..start();
    sky.update(dt, conditions, eye, w.origin, conditions.hour);
    if (timer != null) {
      timer.stop();
      globalContext['skyMicros'] = timer.elapsedMicroseconds.toJS;
    }
    w.pavement.parameters.setFloat('wetness', sky.wetness);
    final p = w.south.at(s);
    for (final (side, node, lamp) in lamps) {
      final pos =
          p.position +
          p.right * (side + _opt('side', 1.7)) +
          p.forward * .75 +
          const V3(0, .68, 0) -
          w.origin;
      node.position = vm.Vector3(pos.x, pos.y, pos.z);
      lamp.direction = vm.Vector3(p.forward.x, p.grade - .07, p.forward.z);
      lamp.intensity = _opt('lamps', 125) * sky.night;
    }
    frames++;
    // The measuring script waits for the first full picture.
    if (shown > 0 || (w.pending == 0 && frames > 30)) shown++;
    globalContext['skyPair'] = sky.photoPair.toJS;
    globalContext['spikeFrames'] = shown.toJS;
    globalContext['spikeInfo'] =
        'hour=${conditions.hour.toStringAsFixed(3)} elapsed=${sweepTime.toStringAsFixed(3)} s=${s.round()} tiles=${w.tileCount} patches=${w.patches.count} pending=${w.pending} frames=$frames'
            .toJS;
  }

  @override
  Widget build(BuildContext context) => world == null
      ? const Center(
          child: Text(
            'Loading the coast',
            style: TextStyle(color: Color(0xFFFFFFFF)),
          ),
        )
      : SceneView(scene, cameraBuilder: _camera, onTick: _tick);
}
