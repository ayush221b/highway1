/// Render the same instanced tree, LOD and light as the road on a neutral
/// ground plane. Example query: ?tree=redwood&distance=40
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/atmosphere.dart';
import 'package:highway1/world/growth.dart';
import 'package:highway1/world/roadside/geometry.dart';
import 'package:highway1/world/tree_models.dart';
import 'package:vector_math/vector_math.dart' as vm;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Scene.initializeStaticResources();
  final q = Uri.base.queryParameters;
  final model = TreeModel.values.byName(q['tree'] ?? 'redwood');
  final distance = double.parse(q['distance'] ?? '40');
  final height = const [
    49.0,
    14.0,
    23.0,
    26.0,
    11.0,
    16.0,
    6.0,
    12.0,
    1.4,
  ][model.index];
  final eye = V3(0, 1.55, distance);
  final scene = Scene()..antiAliasingMode = AntiAliasingMode.smaa;
  final weather = Conditions()..hour = 15.5;
  final sky = Atmosphere(scene)..rich = true;
  await sky.load(weather);
  scene.add(sky.node);
  final atlas = await Texture2D.fromAsset(
    'assets/world/plants.png',
    sampling: const TextureSampling(maxMipmapLevels: 7),
  );
  final library = await TreeLibrary.load(atlas);
  final floor = Blocks()..box(0, -1, 0, 3000, 1, 3000);
  final ground = PhysicallyBasedMaterial()
    ..baseColorFactor = vm.Vector4(.16, .15, .10, 1)
    ..roughnessFactor = .96
    ..metallicFactor = 0;
  scene.add(Node(mesh: Mesh(floor.mesh(), ground)));
  final node = Node();
  final stand = TreeStand(library, node, 0, 0, plantCards(1, trees: true));
  // Look across the windward side, clear of the overhanging crown.
  final yaw = model == TreeModel.cypress ? math.pi : .34;
  stand.plant(model, 0, 0, 0, height, yaw, height * model.width, 1, .52, 0);
  stand.follow(eye);
  scene.add(node);
  final low = math.atan(-eye.y / distance);
  // A low observer can see the near edge of a broad crown higher in the
  // frame than the tip. Include that angle when framing close portraits.
  final radius = height * model.width * .5;
  final top = math.atan((height - eye.y) / distance);
  final edge = math.atan2(height * .84 - eye.y, distance - radius);
  final high = math.max(top, edge);
  final pitch = (high + low) * .5;
  var frames = 0;
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: SceneView(
        scene,
        cameraBuilder: (_) => PerspectiveCamera(
          position: local(eye),
          target: vm.Vector3(0, eye.y + distance * math.tan(pitch), 0),
          fovRadiansY: math.max(
            model == TreeModel.shrub ? .035 : .15,
            (high - low) * 1.20,
          ),
          fovFar: 70000,
        ),
        onTick: (_, dt) {
          sky.update(dt, weather, eye, V3.zero, weather.hour);
          globalContext['spikeFrames'] = (++frames).toJS;
          globalContext['spikeInfo'] =
              '${model.name} d=$distance h=$height'.toJS;
        },
      ),
    ),
  );
}
