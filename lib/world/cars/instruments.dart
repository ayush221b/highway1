part of 'player_car_view.dart';

/// One instanced draw on the original instrument binnacle. Orient the strokes
/// with the glass face. Values stay constant when the simulation is paused.
class _Instruments {
  final bars = InstancedMesh(
    geometry: MeshGeometry.fromArrays(
      positions: Float32List.fromList([
        -.5,
        -.5,
        0,
        .5,
        -.5,
        0,
        .5,
        .5,
        0,
        -.5,
        .5,
        0,
      ]),
      indices: [0, 1, 2, 0, 2, 3],
    ),
    material: UnlitMaterial(),
  );
  late final node = Node(name: 'Instruments')
    ..position = vm.Vector3(.0056, .725, -1.088)
    ..shadowCastingMode = ShadowCastingMode.off
    ..addComponent(InstancedMeshComponent(bars));

  final _white = vm.Vector4(.94, 1.18, 1.25, 1),
      _red = vm.Vector4(1.8, .075, .02, 1),
      _dim = vm.Vector4(.037, .055, .062, 1),
      _amber = vm.Vector4(1.32, .58, .104, 1);
  int _mph = -1, _rev = -1;

  void _line(double x, double y, double w, double h, vm.Vector4 color) {
    bars.addInstance(
      vm.Matrix4.translationValues(x, y, y * .23)
        ..rotateX(.226)
        ..scaleByDouble(w, h, 1, 1),
      color: color,
    );
  }

  void update(CarState state, bool inside) {
    node.visible = inside;
    if (!inside) return;
    final mph = (state.speed.abs() * 2.236936).round().clamp(0, 999);
    final rev = (state.rpm / 250).round().clamp(0, 32);
    if (_mph == mph && _rev == rev) return;
    _mph = mph;
    _rev = rev;
    bars.clearInstances();
    const digits = [0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f];
    final value = mph.toString();
    for (var i = 0; i < value.length; i++) {
      final code = digits[int.parse(value[i])];
      final x = (i - (value.length - 1) * .5) * .034;
      for (var b = 0; b < 7; b++) {
        if (code & (1 << b) == 0) continue;
        final column = [0, 1, 1, 0, -1, -1, 0][b];
        final y = [2, 1, -1, -2, -1, 1, 0][b] * .011;
        _line(
          x + column * .011,
          y,
          column == 0 ? .018 : .0037,
          column == 0 ? .0037 : .018,
          _white,
        );
      }
    }
    // Small MPH legend below the readout.
    const letters = [0x5fed, 0x7be4, 0x5bed];
    for (var i = 0; i < 3; i++) {
      for (var k = 0; k < 15; k++) {
        if ((letters[i] & (1 << (14 - k))) == 0) continue;
        _line(
          (i - 1) * .009 + (k % 3 - 1) * .002,
          -.035 - (k ~/ 3) * .002,
          .002,
          .002,
          _white,
        );
      }
    }
    for (var i = 0; i < 32; i++) {
      final lit = i < rev;
      _line(
        (i - 15.5) * .0068,
        .034,
        .005,
        i % 4 == 0 ? .012 : .008,
        lit ? (i > 25 ? _red : _amber) : _dim,
      );
    }
  }
}
