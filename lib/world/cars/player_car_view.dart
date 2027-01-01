import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import '../../sim/autopilot.dart';
import '../../sim/car/car.dart';
import '../../sim/car/damage.dart';
import 'contact.dart';
import 'driver_figure.dart';
import 'plate.dart';
import 'tyre_fit.dart';

part 'dents.dart';
part 'instruments.dart';
part 'smoke.dart';

final _coat = FmatMaterial.define(
  PhysicallyBasedMaterial.source,
  features: const {
    PhysicallyBasedFeature.clearcoat,
    PhysicallyBasedFeature.normalMap,
  },
);

PhysicallyBasedMaterial _finish(
  double r,
  double g,
  double b,
  double rough, [
  double metal = 0,
]) => PhysicallyBasedMaterial()
  ..baseColorFactor = vm.Vector4(r, g, b, 1)
  ..roughnessFactor = rough
  ..metallicFactor = metal;

/// CarConcept has a central driving position. Both the camera anchor and
/// the lamp cones belong to the sprung body, in the same frame as the axles.
class PlayerCarView {
  PlayerCarView._(this.driver, this._plates);

  final DriverFigure driver;
  final NumberPlates _plates;

  final node = Node(name: 'CarConcept');
  final driverEye = Node(name: 'Driver eye')
    ..position = vm.Vector3(0, .964, -.26);
  final _body = Node(name: 'Chassis')
    ..position = vm.Vector3(0, -Car.comHeight, 0);
  final _column = Node(name: 'Steering column');
  final _hubs = <Node>[], _wheels = <Node>[];
  final _instruments = _Instruments();
  final _lamps = <SpotLight>[], _lampNodes = <Node>[];
  List<Node> get lampNodes => _lampNodes;
  late final _dents = _Dents(_plates.node);
  bool get reshaping => _dents.busy;
  final _smoke = _Smoke();
  final _contact = carContact();
  // A local, specular-only cube. Don't let its box replace the two
  // atmospheric panoramas on the rest of the world.
  late final _probe = ReflectionProbeComponent(
    weight: 0,
    extents: vm.Vector3(9, 4, 9),
    // Only High uses it, see [localReflections]: trunks and gaps of sky have
    // to be told apart in the lacquer.
    faceResolution: 128,
    near: .25,
    far: 45,
    affectDiffuse: false,
    excludeNodes: {node},
    refreshMode: ReflectionProbeRefreshMode.onDemand,
  );
  bool localReflections = true;

  /// At High the colour lies in a deep, flaked coat under thin clear lacquer:
  /// the sun spreads red through it, and only the lacquer glints.
  bool _deep = false;
  set deep(bool value) {
    if (value == _deep) return;
    _deep = value;
    _paint
      ..metallicFactor = value ? .58 : .32
      ..roughnessFactor = value ? .36 : .215
      ..clearcoatRoughness = value ? .030 : .068
      ..normalScale = value ? .16 : .075;
  }

  final _glass = _finish(.012, .034, .04, .065, .24)
    ..alphaMode = AlphaMode.blend
    ..ior = 1.72
    ..doubleSided = true;
  final _paint = PhysicallyBasedMaterial(definition: _coat)
    ..metallicFactor = .32
    ..roughnessFactor = .215
    ..ior = 1.82
    ..clearcoat = 1
    ..clearcoatRoughness = .068
    ..doubleSided = true;
  final _reverse = _finish(.26, .25, .23, .18, .55);
  final _stop = _finish(.42, .002, .001, .21, .28);
  final _head = _finish(.5, .54, .56, .14, .72);

  late final double _radius, _track, _rake;
  late final vm.Vector3 _pivot;
  int _triangles = 0, _meshes = 0;
  int get triangles =>
      _triangles +
      driver.triangles +
      (_contact.visible ? contactTriangles : 0) +
      (_instruments.node.visible ? _instruments.bars.instanceCount * 2 : 0);
  int get meshCount =>
      _meshes +
      driver.meshCount +
      (_contact.visible ? 1 : 0) +
      (_instruments.node.visible ? 1 : 0);

  static Future<PlayerCarView> load({bool light = false}) async {
    final data = await rootBundle.load(
      light
          ? 'assets/world/cars/concept_light.bin'
          : 'assets/world/cars/concept.bin',
    );
    final maps = await Future.wait([
      for (final name in ['tread', 'upholstery', 'flake'])
        Texture2D.fromAsset(
          'assets/world/cars/$name.png',
          content: TextureContent.data,
        ),
    ]);
    final (plates, driver) = await (
      NumberPlates.load(),
      DriverFigure.load(),
    ).wait;
    final view = PlayerCarView._(driver, plates)
      .._assemble(data, maps[0], maps[1], maps[2]);
    view._body.add(plates.node);
    return view;
  }

  void _assemble(
    ByteData data,
    Texture2D tread,
    Texture2D upholstery,
    Texture2D flake,
  ) {
    _paint
      ..normalTexture = flake
      ..normalScale = .075;
    final materials = {
      'paint': _paint,
      'graphite': _finish(.045, .051, .059, .19, .49)..doubleSided = true,
      'glass': _glass,
      'trim': _finish(.009, .011, .014, .47)..doubleSided = true,
      'steel': _finish(.105, .118, .13, .37, .8),
      'mirror': _finish(.72, .76, .8, .055, .98),
      'display': _finish(.004, .007, .008, .39),
      'leather': _finish(.016, .018, .021, .57)
        ..normalTexture = upholstery
        ..normalScale = .36,
      'saddle': _finish(.092, .023, .009, .57)
        ..normalTexture = upholstery
        ..normalScale = .33
        ..doubleSided = true,
      'reverse': _reverse,
      'stop': _stop,
      'head': _head,
      'caliper': _finish(.48, .026, .008, .33, .28),
      'disc': _finish(.19, .19, .19, .42, .72)..doubleSided = true,
      'rubber': _finish(.022, .023, .024, .51),
      'tread': _finish(.016, .017, .018, .77)..normalTexture = tread,
      'rim': _finish(.112, .12, .125, .24, .82),
      'alloy': _finish(.53, .56, .59, .19, .92),
    };
    setPaint(0);
    // tool/cars/prepare.mjs writes an aligned JSON directory, then the
    // attribute streams and indices in directory order, all little-endian.
    final size = data.getUint32(0, Endian.little);
    final bytes = Uint8List.sublistView(data);
    final header = jsonDecode(utf8.decoder.convert(bytes, 4, 4 + size)) as Map;
    _radius = header['radius'];
    _track = header['track'];
    _rake = header['rake'];
    _pivot = vm.Vector3.array(List<double>.from(header['steering']));
    var offset = size + 4;
    Float32List floats(int n) {
      final start = offset;
      offset += n * 4;
      return Float32List.sublistView(data, start, offset);
    }

    node.add(_body);
    _body.add(
      Node(name: 'Road reflections')
        ..position = vm.Vector3(0, 1.05, 0)
        ..addComponent(_probe),
    );
    // The concept shell is open underneath. Close the shadow silhouette
    // behind the sills so the road doesn't light up through the cabin.
    _body.add(
      Node(
          name: 'Floor pan',
          mesh: Mesh(
            CuboidGeometry(vm.Vector3(1.64, .28, 4.08)),
            UnlitMaterial(),
          ),
        )
        ..position = vm.Vector3(0, .36, 0)
        ..shadowCastingMode = ShadowCastingMode.shadowsOnly,
    );
    _body.add(
      _contact..localTransform = footprintSize(_track, Car.wheelbase / 2),
    );
    _body
      ..add(_smoke.node)
      ..add(_column)
      ..add(driverEye)
      ..add(driver.node)
      ..add(_instruments.node);
    for (final name in ['FL', 'FR', 'RL', 'RR']) {
      final hub = Node(name: name), wheel = Node(name: '$name rim');
      _body.add(hub);
      hub.add(wheel);
      _hubs.add(hub);
      _wheels.add(wheel);
    }
    for (final part in header['parts']) {
      final name = part['name'] as String;
      final slot = name.split('/').last;
      final n = part['vertices'] as int, count = part['indices'] as int;
      final textured = part['textured'] as bool;
      final positions = floats(3 * n), normals = floats(3 * n);
      final uv = textured ? floats(2 * n) : null;
      final tangents = textured ? floats(4 * n) : null;
      final indices = Uint32List.sublistView(data, offset, offset + count * 4);
      // The blank plate gives way to a real one.
      if (name == 'body/plate') {
        offset += count * 4;
        continue;
      }
      final material = materials[slot]!;
      final Mesh mesh;
      if (name.startsWith('body/') &&
          const {
            'paint',
            'graphite',
            'trim',
            'glass',
            'steel',
            'head',
            'stop',
            'reverse',
            'mirror',
          }.contains(slot)) {
        final mark = slot == 'paint' || slot == 'glass'
            ? _Mark(slot == 'glass')
            : null;
        if (mark != null) _body.add(mark.node);
        final panel = _Panel(positions, normals, indices, mark: mark);
        if (slot == 'paint') {
          _dents.parts.insert(0, panel);
        } else {
          _dents.parts.add(panel);
        }
        mesh = switch (slot) {
          'head' || 'stop' || 'reverse' => _dents.lamp(slot, panel, material),
          _ => Mesh(
            panel.geometry(indices, uv: uv, tangents: tangents),
            material,
          ),
        };
      } else {
        mesh = Mesh(
          MeshGeometry.fromArrays(
            positions: positions,
            normals: normals,
            texCoords: uv,
            tangents: tangents,
            indices: indices,
            retainCpuData: false,
          ),
          material,
        );
      }
      offset += count * 4;
      final parents = switch (name.split('/').first) {
        'body' => [_body],
        'wheel' => _wheels,
        'brake' => _hubs,
        'steering' => [_column],
        _ => throw FormatException(name),
      };
      for (final parent in parents) {
        parent.add(
          Node(name: name, mesh: mesh)
            // The shell and tyres already enclose the cabin and brakes.
            ..shadowCastingMode = switch (slot) {
              'paint' ||
              'graphite' ||
              'rubber' ||
              'tread' => ShadowCastingMode.on,
              _ => ShadowCastingMode.off,
            },
        );
        _meshes += mesh.primitives.length;
        _triangles += count ~/ 3;
      }
    }
    for (final side in [-1.0, 1.0]) {
      final lamp = SpotLight(
        color: vm.Vector3(1, .947, .86),
        range: 130,
        radius: .08,
        falloffExponent: 1.03,
        direction: vm.Vector3(side * .11, -.048, -1),
        innerConeAngle: .085,
        outerConeAngle: .55,
      );
      _lamps.add(lamp);
      _lampNodes.add(
        Node(name: 'Dipped beam')
          // Higher than the real lamps, so the road ahead is not lit at too
          // flat an angle to see.
          ..position = vm.Vector3(.615 * side, 1.75, -2.0)
          ..addComponent(SpotLightComponent(lamp)),
      );
      _body.add(_lampNodes.last);
    }
    update(CarState(), V3.zero, night: 0, inside: false);
  }

  DrivableSurface? surface;

  /// The bottom of each tyre, in the world.
  Iterable<V3> tyres(CarState c) sync* {
    for (var i = 0; i < 4; ++i) {
      final hub = tyreHub(c, i, _track, _radius, surface);
      yield c.position + Autopilot.rotate(c, hub) + V3(0, -_radius, 0);
    }
  }

  /// Carmine, deep blue, pearl, graphite, and British racing green, linear RGB.
  void setPaint(int i) {
    const swatches = [
      (.46, .009, .005),
      (.016, .087, .215),
      (.72, .718, .68),
      (.057, .068, .079),
      (.011, .093, .06),
    ];
    final (r, g, b) = swatches[i % swatches.length];
    _paint.baseColorFactor = vm.Vector4(r, g, b, 1);
  }

  var _face = 0;
  bool? _inside;
  void _reflections(bool inside) {
    if (_inside != inside) {
      _inside = inside;
      _glass.baseColorFactor = vm.Vector4(.012, .034, .04, inside ? .09 : .27);
    }
    // Spread six faces over twelve frames and reuse the finished cube.
    // The cockpit just needs a clear view through the windscreen.
    final active = localReflections && !inside;
    // Reuse the last cube while uploading a changed panel.
    _probe.refreshMode = active && !reshaping && (_face++).isEven
        ? ReflectionProbeRefreshMode.everyFrame
        : ReflectionProbeRefreshMode.onDemand;
    _paint.environment = _glass.environment = active
        ? _probe.environment
        : null;
  }

  void update(
    CarState state,
    V3 origin, {
    required double night,
    required bool inside,
    double? headlamps,
    CarDamage? damage,
    double dt = 0,
    V3 eye = V3.zero,
  }) {
    _dents.update(damage);
    _smoke.update(damage?.front ?? 0, dt, state, eye, night, inside);
    driver
      ..night = night.clamp(0, 1)
      ..update(dt, state, inside: inside);
    _instruments.update(state, inside);
    _contact.visible = state.wheels.any((wheel) => wheel.grounded);
    _reflections(inside);
    final p = state.position - origin;
    node.localTransform = vm.Matrix4.compose(
      vm.Vector3(p.x, p.y, p.z),
      vm.Quaternion(state.qx, state.qy, state.qz, state.qw),
      vm.Vector3.all(1),
    );
    for (var i = 0; i < 4; ++i) {
      final w = state.wheels[i];
      // Positive steer goes right. Pads follow steer and travel but never spin.
      final hub = tyreHub(state, i, _track, _radius, surface);
      _hubs[i].localTransform =
          vm.Matrix4.translationValues(hub.x, hub.y + Car.comHeight, hub.z)
            ..rotateY(-w.steerAngle)
            ..rotateY(i.isEven ? 0 : math.pi);
      _wheels[i].localTransform = vm.Matrix4.rotationX(
        i.isEven ? -w.spin : w.spin,
      );
    }
    _column.localTransform = vm.Matrix4.translation(_pivot)
      ..rotateX(-_rake)
      ..rotateZ(DriverFigure.wheelAngle(state))
      ..rotateX(_rake);
    final dark = (headlamps ?? night).clamp(0.0, 1.0);
    for (var i = 0; i < _lamps.length; i++) {
      _lamps[i].intensity = _dents.out[i] ? 0 : 122 * dark * dark;
      // Every pixel asks after every lamp in the scene, lit or not.
      _lampNodes[i].visible = _lamps[i].intensity > 0;
    }
    final red = .42 + .27 * dark + 3.1 * state.brake.clamp(0.0, 1.0);
    _stop.emissiveFactor = vm.Vector4(red, red * .009, red * .002, 1);
    _plates.night = dark;
    _reverse.emissiveFactor = state.gear < 0
        ? vm.Vector4(3.8, 3.6, 3.2, 1)
        : vm.Vector4.zero();
    final beam = dark * 6.8;
    _head.emissiveFactor = vm.Vector4(beam, beam * .97, beam * .91, 1);
  }
}
