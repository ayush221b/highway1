import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import 'contact.dart';

part 'traffic_mesh.dart';

class _Batch {
  _Batch(_Mesh mesh, Material finish)
    : triangles = mesh.triangles,
      instances = InstancedMesh(
        geometry: mesh.build(),
        material: finish,
        cullInstances: true,
      );
  final InstancedMesh instances;
  final int triangles;
  int used = 0;

  void put(vm.Matrix4 matrix, [vm.Vector4? paint]) {
    if (used == instances.instanceCount) {
      instances.addInstance(matrix, color: paint);
    } else {
      instances.setInstanceTransform(used, matrix);
      if (paint != null) instances.setInstanceColor(used, paint);
    }
    ++used;
  }

  void finish() {
    while (instances.instanceCount > used) {
      instances.removeInstanceAt(instances.instanceCount - 1);
    }
    used = 0;
  }
}

/// One instanced body draw per populated type, plus shared wheels and shade.
/// TrafficCar.position is the road point below the centre of the car.
class TrafficView {
  TrafficView._(this._finish) {
    node.add(
      Node(name: 'Traffic shade')
        ..shadowCastingMode = ShadowCastingMode.off
        ..addComponent(InstancedMeshComponent(_contacts)),
    );
    _wheels = _Batch(_wheelMesh(), _finish);
    for (final type in _Body.values) {
      _bodies.add(_Batch(_Coachwork(type), _finish));
    }
    for (final b in [..._bodies, _wheels]) {
      node.add(Node()..addComponent(InstancedMeshComponent(b.instances)));
    }
  }

  static Future<TrafficView> load() async =>
      TrafficView._(await loadFmatMaterial('assets/materials/traffic.fmat'));

  final node = Node(name: 'Traffic');
  final FmatMaterial _finish;
  final _contacts = trafficContacts();
  final _footprints = [
    for (final type in _Body.values)
      footprintSize(type.width * .5 - type.radius * .345, type.wheelbase * .5),
  ];
  final _bodies = <_Batch>[];
  late final _Batch _wheels;
  final _rolling = <int, (V3, double)>{};
  final _present = <int>{};

  static List<double> get lengths => [
    for (final type in _Body.values) type.length,
  ];
  List<int> get triangles => [
    for (final b in _bodies)
      b.triangles + 4 * _wheels.triangles + contactTriangles,
  ];
  int get draws =>
      _bodies.where((b) => b.instances.instanceCount > 0).length +
      (_wheels.instances.instanceCount > 0 ? 2 : 0);

  // Colour is a stable seed across natural California real-world car paints:
  // pearl/white, black, dark charcoal, silver, slate, navy, coastal blue,
  // sage/forest green, burgundy, crimson, desert tan, warm bronze, slate blue.
  static vm.Vector4 _color(TrafficCar car) {
    final (r, g, b) = switch ((car.color * 37 + 11) % 100) {
      < 22 => (.74, .73, .69), // pearl white
      < 32 => (.66, .64, .58), // warm ivory white
      < 46 => (.014, .016, .019), // jet black
      < 57 => (.075, .084, .095), // dark graphite grey
      < 69 => (.36, .39, .415), // metallic silver
      < 76 => (.18, .20, .23), // slate grey
      < 82 => (.015, .054, .145), // deep navy blue
      < 86 => (.055, .145, .245), // coastal steel blue
      < 90 => (.042, .112, .076), // pine / forest green
      < 93 => (.32, .25, .16), // champagne / sand tan
      < 96 => (.24, .025, .028), // burgundy maroon
      < 98 => (.404, .019, .012), // California red
      _ => (.28, .12, .042), // copper / rust bronze
    };
    return vm.Vector4(r, g, b, car.braking ? 1 : 0);
  }

  // Use signed travel, not a wall clock. Pauses, reversing and origin changes
  // then agree with simulation, even if a frame is repeated or skipped.
  double _spin(TrafficCar car, double radius) {
    final old = _rolling[car.id];
    var angle = 0.0;
    if (old != null) {
      final delta = car.position - old.$1;
      final travel =
          delta.x * math.sin(car.heading) - delta.z * math.cos(car.heading);
      angle = (old.$2 - travel / radius) % (2 * math.pi);
    }
    _rolling[car.id] = (car.position, angle);
    _present.add(car.id);
    return angle;
  }

  void update(List<TrafficCar> cars, V3 origin, double night) {
    _finish.parameters.setFloat('night', night.clamp(0.0, 1.0));
    _present.clear();
    _contacts.clearInstances();
    for (final car in cars) {
      final index = car.model % _bodies.length;
      final type = _Body.values[index];
      final p = car.position - origin;
      final size = car.length > 0 ? car.length / type.length : 1.0;
      final transform = vm.Matrix4.translationValues(p.x, p.y, p.z)
        ..rotateY(-car.heading)
        ..rotateX(car.pitch)
        ..rotateZ(-car.roll)
        ..scaleByDouble(size, size, size, 1);
      _bodies[index].put(transform, _color(car));
      _contacts.addInstance(transform * _footprints[index]);
      final spin = _spin(car, type.radius * size);
      for (var k = 0; k < 4; ++k) {
        final side = k.isEven ? -1.0 : 1.0;
        final matrix = transform.clone()
          ..translateByDouble(
            side * (type.width * .5 - type.radius * .345),
            type.radius,
            (k < 2 ? -.5 : .5) * type.wheelbase,
            1,
          )
          ..rotateY(k < 2 ? -car.steer : 0)
          ..rotateX(spin)
          ..rotateY(side < 0 ? math.pi : 0)
          ..scaleByDouble(type.radius, type.radius, type.radius, 1);
        _wheels.put(matrix);
      }
    }
    for (final batch in _bodies) {
      batch.finish();
    }
    _wheels.finish();
    _rolling.removeWhere((id, _) => !_present.contains(id));
  }
}
