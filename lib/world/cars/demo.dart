// Tap to cycle the six camera positions, or open ?view=inside etc.
// ?light selects the smaller player model. ?fleet runs with eight of each type.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Material;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import 'player_car_view.dart';
import 'traffic_view.dart';

enum _View { front, rear, inside, night, cars, trucks }

final _query = Uri.base.queryParameters;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Scene.initializeStaticResources();
  final demo = _Demo();
  await demo.load();
  runApp(
    MaterialApp(
      title: 'Highway 1',
      debugShowCheckedModeBanner: false,
      home: GestureDetector(
        onTap: demo.next,
        behavior: HitTestBehavior.opaque,
        child: SceneView(
          demo.scene,
          cameraBuilder: (_) => demo.camera,
          onTick: demo.tick,
          warmUp: true,
        ),
      ),
    ),
  );
}

class _Demo {
  final scene = Scene();
  late final PlayerCarView player;
  late final TrafficView traffic;
  late final EnvironmentMap sky;
  late Camera camera;
  var view = _View.values.asNameMap()[_query['view']] ?? _View.front;
  int frames = 0;
  final cars = <TrafficCar>[];

  Future<void> load() async {
    player = await PlayerCarView.load(light: _query.containsKey('light'));
    traffic = await TrafficView.load();
    scene
      ..add(player.node)
      ..add(traffic.node);
    await _road();
    sky = await EnvironmentMap.fromEquirectImageAsset(
      assetPath: 'assets/world/sky/afternoon.hdr',
    );
    _compose();
  }

  void next() {
    view = _View.values[(view.index + 1) % _View.values.length];
    _compose();
  }

  void _compose() {
    final night = view == _View.night;
    final lineup = view == _View.cars || view == _View.trucks;
    final fleet = _query.containsKey('fleet');
    final inside = view == _View.inside;
    final dark = night ? 1.0 : 0.0;
    scene.environmentSettings = EnvironmentSettings(
      environment: sky,
      environmentIntensity: night ? .175 : .94,
      skybox: Skybox(EnvironmentSkySource(), intensity: night ? .48 : 1),
      toneMapping: ToneMappingMode.aces,
      exposure: 1,
      colorGradingEnabled: true,
      saturation: 1.04,
      contrast: 1.03,
      bloomEnabled: true,
      bloomIntensity: night
          ? .048
          : lineup
          ? .024
          : .052,
      ambientOcclusionEnabled: true,
      ambientOcclusionRadius: .87,
      ambientOcclusionIntensity: 1.34,
      fogEnabled: true,
      fogDensity: .0018,
      fogColor: night
          ? vm.Vector3(.015, .019, .029)
          : vm.Vector3(.55, .66, .79),
    );
    scene.environmentTransform = vm.Matrix3.rotationY(1.95);
    scene.directionalLight = DirectionalLight(
      direction: vm.Vector3(.56, -.74, -.38)..normalize(),
      color: night ? vm.Vector3(.49, .62, 1) : vm.Vector3(1, .93, .82),
      intensity: night ? .39 : 3.35,
      castsShadow: true,
      shadowMaxDistance: 60,
      shadowCascadeCount: 3,
      shadowMapResolution: 2048,
      shadowSoftness: .055,
      contactShadows: true,
      contactShadowDistance: .22,
      shadowAmbientStrength: .38,
    );

    final travel = view == _View.front ? .022 : 0.0;
    final steer = inside
        ? .075
        : view == _View.front
        ? -.73
        : 0.0;
    final state = CarState()
      ..position = V3(0, .48 - travel, 0)
      ..steer = steer
      ..gear = view == _View.rear ? -1 : 3
      ..speed = inside ? 22 : 0
      ..rpm = inside ? 3200 : 825
      ..brake = view == _View.rear ? 1 : 0;
    for (var i = 0; i < 4; ++i) {
      state.wheels[i]
        ..grounded = true
        ..compression = travel
        ..steerAngle = i < 2 ? steer * .56 : 0
        ..spin = .68;
    }
    player.node.visible = !lineup && !fleet;
    player.setPaint(
      int.tryParse(_query['paint'] ?? '') ??
          switch (view) {
            _View.rear => 1,
            _View.night => 2,
            _ => 0,
          },
    );
    player.update(state, V3.zero, night: dark, inside: inside);
    cars.clear();
    final lengths = TrafficView.lengths;
    void add(
      int type,
      int color,
      double x,
      double z,
      double heading, {
      bool brake = false,
    }) {
      cars.add(
        TrafficCar(cars.length, type, color, lengths[type])
          ..position = V3(x, 0, z)
          ..heading = heading
          ..braking = brake,
      );
    }

    if (fleet) {
      for (var i = 0; i < 48; ++i) {
        add(i % 6, i, (i % 6 - 2.5) * 3.3, -9.0 - (i ~/ 6) * 8, 0);
      }
    } else if (lineup) {
      final truck = view == _View.trucks;
      for (var i = 0; i < 3; ++i) {
        add(
          i + (truck ? 3 : 0),
          (truck ? [2, 0, 1] : [15, 5, 8])[i],
          (i - 1) * (truck ? 5.38 : 4.36),
          (i - 1) * .12,
          truck ? .66 : .71,
        );
      }
    } else if (inside || night) {
      add(2, 1, 0, night ? -28 : -19, 0, brake: night);
      add(0, 2, -3.6, night ? -42 : -32, math.pi);
      add(5, 0, 0, -59, 0);
    }
    traffic.update(cars, V3.zero, dark);
    final eye = player.driverEye.globalTransform.getTranslation();
    final (from, to, fov) = switch (view) {
      _View.front => (
        vm.Vector3(-4.1, 1.5, -4.6),
        vm.Vector3(0, .55, -.19),
        30.0,
      ),
      _View.rear => (
        vm.Vector3(3.56, 1.23, 4.68),
        vm.Vector3(0, .59, .12),
        30.0,
      ),
      _View.inside => (eye, eye + vm.Vector3(0, -.197, -1), 67.0),
      _View.night => (
        vm.Vector3(-2.57, 2.92, 5.16),
        vm.Vector3(-.44, .46, -1.98),
        43.0,
      ),
      _View.cars => (
        vm.Vector3(-.32, 2.13, -15.2),
        vm.Vector3(.35, .73, 0),
        30.0,
      ),
      _View.trucks => (
        vm.Vector3(.2, 3.51, 18.5),
        vm.Vector3(-.35, 1.32, 0),
        32.0,
      ),
    };
    camera = PerspectiveCamera(
      position: fleet ? vm.Vector3(0, 23, 14) : from,
      target: fleet ? vm.Vector3(0, 0, -24) : to,
      fovNear: inside ? .025 : .09,
      fovFar: 1600,
      fovRadiansY: (fleet ? 48 : fov) * math.pi / 180,
    );
    globalContext['spikeInfo'] =
        'player=${player.triangles} meshes=${player.meshCount} traffic=${traffic.triangles} cars=${cars.length} draws=${traffic.draws}'
            .toJS;
  }

  Future<void> _road() async {
    final asphalt =
        PhysicallyBasedMaterial(
            baseColorTexture: await Texture2D.fromAsset(
              'assets/world/ground/asphalt_col.jpg',
            ),
            normalTexture: await Texture2D.fromAsset(
              'assets/world/ground/asphalt_nor.jpg',
              content: TextureContent.data,
            ),
          )
          ..roughnessFactor = .88
          ..metallicFactor = 0;
    void strip(double x, double width, double y, Material m) {
      final a = x - width / 2, b = x + width / 2;
      final g = MeshGeometry.fromArrays(
        positions: Float32List.fromList([
          a,
          y,
          900,
          b,
          y,
          900,
          b,
          y,
          -900,
          a,
          y,
          -900,
        ]),
        normals: Float32List.fromList([0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0]),
        texCoords: Float32List.fromList([
          a / 3,
          300,
          b / 3,
          300,
          b / 3,
          -300,
          a / 3,
          -300,
        ]),
        tangents: Float32List.fromList([
          for (var i = 0; i < 4; i++) ...[1, 0, 0, -1],
        ]),
        indices: [0, 1, 2, 0, 2, 3],
      );
      scene.add(
        Node(mesh: Mesh(g, m))..shadowCastingMode = ShadowCastingMode.off,
      );
    }

    strip(0, 1600, 0, asphalt);
    for (final x in [-1.94, -1.66, 1.8, -5.4]) {
      strip(
        x,
        .096,
        .002,
        PhysicallyBasedMaterial()
          ..roughnessFactor = .79
          ..metallicFactor = 0
          ..baseColorFactor = x.abs() < 2 && x < 0
              ? vm.Vector4(.63, .374, .043, 1)
              : vm.Vector4(.6, .592, .55, 1),
      );
    }
  }

  void tick(Duration elapsed, double dt) {
    globalContext['spikeFrames'] = (++frames).toJS;
  }
}
