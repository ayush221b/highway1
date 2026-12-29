part of 'player_car_view.dart';

/// Soft, overlapping plumes from the radiator. Airflow carries them back
/// over the bonnet. Only the facing direction changes in photo mode.
class _Smoke {
  final _puffs = InstancedMesh(
    geometry: MeshGeometry.fromArrays(
      positions: Float32List.fromList([-1, -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0]),
      texCoords: Float32List.fromList([0, 0, 1, 0, 1, 1, 0, 1]),
      indices: [0, 1, 2, 0, 2, 3],
    ),
    material: UnlitMaterial(colorTexture: _vapour())
      ..doubleSided = true
      ..alphaMode = AlphaMode.blend,
  );
  late final node = Node(name: 'Radiator smoke')
    ..visible = false
    ..shadowCastingMode = ShadowCastingMode.off
    ..addComponent(InstancedMeshComponent(_puffs));
  double _time = 0;

  static Texture2D _vapour() {
    const size = 96;
    final pixels = Uint8List(size * size * 4);
    for (var i = 0; i < size * size; i++) {
      final x = (i % size - 47.5) / 48, y = (i ~/ size - 47.5) / 48;
      final alpha = math.max(0.0, 1 - x * x - y * y);
      final cloud =
          .68 +
          .13 * math.sin(11 * x + 6 * y) +
          .12 * math.cos(17 * y - 5 * x) +
          .07 * math.sin(23 * x - 18 * y);
      pixels[i * 4] = pixels[i * 4 + 1] = pixels[i * 4 + 2] = 255;
      pixels[i * 4 + 3] = (255 * alpha * alpha * cloud).round();
    }
    return Texture2D.fromPixels(
      pixels,
      size,
      size,
      sampling: TextureSampling.data,
    );
  }

  void update(
    double front,
    double dt,
    CarState car,
    V3 eye,
    double night,
    bool inside,
  ) {
    node.visible = front >= .6;
    if (!node.visible) return;
    final amount = (front - .6) / .4;

    final toEye = eye - car.position;
    double local(V3 axis) => toEye.dot(Autopilot.rotate(car, axis));
    final x = local(const V3(1, 0, 0)),
        y = local(const V3(0, 1, 0)),
        z = local(const V3(0, 0, 1));
    final wind = car.speed.clamp(-5.0, 35.0);
    _time = (_time + dt * (.53 + wind.abs() * .041)) % 1;
    final count = 10 + (amount * 16).round();
    _puffs.clearInstances();
    for (var i = 0; i < count; i++) {
      final t = (_time + i * .618034) % 1;
      final phase = i * 2.4 + t * 6;
      final r = (.165 + t * .58) * (.72 + .42 * amount);
      final px = math.cos(phase) * (.12 + .31 * t) + t * t * .45;
      final py = .73 + t * (1.88 - wind.abs() * .028);
      final pz = -1.72 + wind * .135 * t + .14 * math.sin(phase);
      final dx = x - px, dz = z - pz, dy = y + Car.comHeight - py;
      final color =
          (.68 - .50 * amount + .12 * math.sin(phase)) * (1 - .8 * night);
      final opacity =
          (.13 + .27 * amount) *
          math.sin((.085 + .915 * t) * math.pi) *
          (inside ? .3 : 1);
      _puffs.addInstance(
        vm.Matrix4.translationValues(px, py, pz)
          ..rotateY(math.atan2(dx, dz))
          ..rotateX(-math.atan2(dy, math.sqrt(dx * dx + dz * dz)))
          ..rotateZ(phase)
          ..scaleByDouble(r, r, 1, 1),
        color: vm.Vector4(color, color, color * 1.04, opacity),
      );
    }
  }
}
