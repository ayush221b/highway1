import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/gpu.dart' as gpu;
import 'package:flutter_scene/scene.dart';
import 'package:scene_core/gpu.dart' show resolveShaderBundleKey;
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';

/// What a forest does to light, laid over the finished picture at High: it is
/// dark where things touch and where branches crowd, and mist between the
/// trunks catches the sun that gets through. [Atmosphere] sets it every frame.
class ForestAir extends CustomRenderPass {
  ForestAir._(gpu.ShaderLibrary shaders)
    : _march = shaders['ForestMarch']!,
      _smooth = shaders['ForestSmooth']!,
      _lay = shaders['ForestAir']!;

  static Future<ForestAir> load() async => ForestAir._(
    (await gpu.loadShaderLibraryAsync(await resolveShaderBundleKey('forest')))!,
  );

  final gpu.Shader _march, _smooth, _lay;
  static final _nearest = gpu.SamplerOptions(
    minFilter: gpu.MinMagFilter.nearest,
    magFilter: gpu.MinMagFilter.nearest,
    widthAddressMode: gpu.SamplerAddressMode.clampToEdge,
    heightAddressMode: gpu.SamplerAddressMode.clampToEdge,
  );

  /// 0 leaves the picture as it is.
  double strength = 0;

  /// Mist per metre at its floor, the share of it that reaches up into the
  /// crowns, how it thins out per metre above the floor, and how far to look.
  double density = .0027, aloft = .22, thinning = .055, reach = 300;

  /// Metres searched for things that touch, and for crowding branches.
  double small = .55, large = 3.2;

  /// How dark a corner gets, and the light that is left in it.
  double shade = 1;
  final left = vm.Vector3(.16, .13, .09);

  /// Haze already in the picture, per metre, and the light in the mist.
  double haze = 0;
  final sky = vm.Vector3.zero(), sun = vm.Vector3.zero();

  /// The share of sunlight the mist throws to every side alike.
  double around = .5;
  final toSun = vm.Vector3(0, 1, 0);

  double _floor = 0, _driftX = 0, _driftZ = 0;

  /// Keeps the banks of mist where they are when the origin moves.
  void place(V3 eye, V3 origin, double time, double floor) {
    _floor = floor - origin.y;
    _driftX = (origin.x * .047 + time * .05) % (2 * math.pi);
    _driftZ = (origin.z * .071 + time * .035) % (2 * math.pi);
  }

  @override
  String get name => 'forest air';
  @override
  RenderStage get stage => RenderStage.afterScene;
  @override
  Set<RenderInput> get inputs => const {
    RenderInput.depth,
    RenderInput.shadowMap,
  };

  ByteData _block(List<double> values) =>
      ByteData.sublistView(Float32List.fromList(values));

  @override
  void execute(RenderPassContext context) {
    final depth = context.sceneDepthLinear, map = context.shadowMap;
    final cascades = context.shadowInfo;
    if (depth == null) return;
    final camera = context.cameraInfo;
    // Shade and mist are soft: on a sharp screen fewer pixels will do.
    final sharp = context.dimensions.width * context.dimensions.height > 2.4e6;
    final scale = sharp ? .4 : .5;
    final raw = context.createTransientTarget('raw', scale: scale);
    final small = context.createTransientTarget('small', scale: scale);
    final w = raw.width.toDouble(), h = raw.height.toDouble();
    context.applyShader(
      _march,
      target: raw,
      textures: {'input_depth': depth, 'input_shadow': map ?? depth},
      samplers: {'input_depth': _nearest, 'input_shadow': _nearest},
      uniforms: {
        'PostCameraInfo': camera,
        'PostShadowInfo': cascades ?? ByteData(4 * 80),
        'ForestInfo': _block([
          1 / depth.width, 1 / depth.height, this.small, large, //
          density * strength, _floor, thinning, reach,
          _driftX, _driftZ, aloft, map == null ? 0 : 1,
        ]),
      },
    );
    context.applyShader(
      _smooth,
      target: small,
      textures: {'picture': raw},
      samplers: {'picture': _nearest},
      uniforms: {
        'SmoothInfo': _block([1 / w, 1 / h, 0, 0]),
      },
    );
    double row(int i) => camera.getFloat32(i * 4, Endian.host);
    double along(int i) =>
        toSun.x * row(i) + toSun.y * row(i + 1) + toSun.z * row(i + 2);
    context.applyShader(
      _lay,
      textures: {'input_depth': depth, 'air': small},
      samplers: {'input_depth': _nearest, 'air': _nearest},
      uniforms: {
        'AirInfo': _block([
          w, h, 1 / w, 1 / h, //
          left.x, left.y, left.z, shade * strength,
          sky.x, sky.y, sky.z, haze,
          sun.x, sun.y, sun.z, around,
          along(4), along(8), along(12), row(0),
          0, 0, 0, row(1),
        ]),
      },
    );
  }
}
